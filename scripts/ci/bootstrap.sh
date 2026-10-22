#!/usr/bin/env bash
set -euo pipefail

# CI bootstrap for Fearless iOS: Pods, SPM, LFS, and package-contract preparation

echo "[bootstrap] Starting CI bootstrap"

# Ensure UTF-8 locale for Ruby/CocoaPods
export LANG=${LANG:-en_US.UTF-8}
export LC_ALL=${LC_ALL:-en_US.UTF-8}
if [[ " ${RUBYOPT:-} " != *" -rlogger "* ]]; then
  export RUBYOPT="${RUBYOPT:+$RUBYOPT }-rlogger"
fi

WORKSPACE_DIR=${WORKSPACE:-$(pwd)}
pushd "$WORKSPACE_DIR" >/dev/null
RESTORE_CI_PODFILE_ON_EXIT_WAS_SET="${RESTORE_CI_PODFILE_ON_EXIT+x}"
RESTORE_CI_PODFILE_ON_EXIT="${RESTORE_CI_PODFILE_ON_EXIT:-1}"

restore_ci_podfile() {
  if [[ "$RESTORE_CI_PODFILE_ON_EXIT" == "1" ]]; then
    if [[ -f "$WORKSPACE_DIR/Podfile.ci.bak" ]]; then
      mv -f "$WORKSPACE_DIR/Podfile.ci.bak" "$WORKSPACE_DIR/Podfile"
    fi
    if [[ -f "$WORKSPACE_DIR/Podfile.lock.ci.bak" ]]; then
      mv -f "$WORKSPACE_DIR/Podfile.lock.ci.bak" "$WORKSPACE_DIR/Podfile.lock"
    fi
    if [[ -f "$WORKSPACE_DIR/Pods/Manifest.lock.ci.bak" ]]; then
      mv -f "$WORKSPACE_DIR/Pods/Manifest.lock.ci.bak" "$WORKSPACE_DIR/Pods/Manifest.lock"
    fi
  else
    rm -f "$WORKSPACE_DIR/Podfile.ci.bak"
    rm -f "$WORKSPACE_DIR/Podfile.lock.ci.bak"
    rm -f "$WORKSPACE_DIR/Pods/Manifest.lock.ci.bak"
  fi
  rm -f "$WORKSPACE_DIR/Podfile.ci.tmp"
  rm -f "$WORKSPACE_DIR/Podfile.lock.ci.tmp"
  rm -f "$WORKSPACE_DIR/Pods/Manifest.lock.ci.tmp"
}
trap restore_ci_podfile EXIT

# 1) CocoaPods install (with fallbacks)
if [[ -f Podfile ]]; then
  IS_JENKINS_PR=0
  if [[ -n "${CHANGE_ID:-}" ]]; then IS_JENKINS_PR=1; fi

  # Determine token availability from either Jenkins or GitHub Actions
  GH_TOKEN_SRC=""
  if [[ -n "${GH_PAT_READ:-}" ]]; then GH_TOKEN_SRC="$GH_PAT_READ"; fi
  if [[ -z "$GH_TOKEN_SRC" && -n "${GH_READ_TOKEN:-}" ]]; then GH_TOKEN_SRC="$GH_READ_TOKEN"; fi

  # Handle private pods (FearlessKeys) across CI providers
  SHOULD_DISABLE_KEYS=0
  if [[ -z "${INCLUDE_FEARLESS_KEYS:-}" ]]; then
    # Jenkins PRs without explicit opt-in
    if [[ "$IS_JENKINS_PR" == "1" && -z "$GH_TOKEN_SRC" ]]; then SHOULD_DISABLE_KEYS=1; fi
    # GitHub Actions PRs (secrets absent on forks)
    if [[ -n "${GITHUB_ACTIONS:-}" && -z "$GH_TOKEN_SRC" ]]; then SHOULD_DISABLE_KEYS=1; fi
  fi

  if [[ "$SHOULD_DISABLE_KEYS" == "1" ]]; then
    if /usr/bin/grep -q "^[[:space:]]*pod 'FearlessKeys'" Podfile; then
      cp Podfile Podfile.ci.bak
      if [[ -f Podfile.lock ]]; then cp Podfile.lock Podfile.lock.ci.bak; fi
      if [[ -f Pods/Manifest.lock ]]; then cp Pods/Manifest.lock Pods/Manifest.lock.ci.bak; fi
      awk 'BEGIN{done=0} { if(done==0 && $0 ~ /^[[:space:]]*pod '\''FearlessKeys'\''/){ print "# CI: disabled private pod for PR build -> "$0; done=1 } else { print } }' Podfile > Podfile.ci.tmp && mv Podfile.ci.tmp Podfile
      echo "[bootstrap] Disabled FearlessKeys pod (no token available in CI)"
      if [[ -z "$RESTORE_CI_PODFILE_ON_EXIT_WAS_SET" && ( -n "${GITHUB_ACTIONS:-}" || "$IS_JENKINS_PR" == "1" ) ]]; then
        RESTORE_CI_PODFILE_ON_EXIT=0
        echo "[bootstrap] Keeping generated CI Podfile.lock/Pods Manifest.lock for this CI job"
      fi
    fi
  else
    # Trusted branch or token provided: enable tokens for private repos
    if [[ -n "$GH_TOKEN_SRC" ]]; then
      git config --global url."https://${GH_TOKEN_SRC}@github.com/".insteadOf "https://github.com/" || true
      echo "[bootstrap] Configured GitHub token for private pods"
    fi
    export INCLUDE_FEARLESS_KEYS=1
  fi

  if command -v pod >/dev/null 2>&1; then
    pod install --repo-update
  elif command -v bundle >/dev/null 2>&1 && [[ -f Gemfile ]]; then
    bundle install --path vendor/bundle
    bundle exec pod install --repo-update
  elif command -v gem >/dev/null 2>&1; then
    echo "[bootstrap] CocoaPods missing; installing user-local via RubyGems"
    gem install --user-install cocoapods -N
    GEM_BIN_DIR=$(ruby -e 'require "rubygems"; print Gem.user_dir + "/bin"')
    export PATH="$GEM_BIN_DIR:$PATH"
    hash -r || true
    if [[ -x "$GEM_BIN_DIR/pod" ]]; then
      "$GEM_BIN_DIR/pod" install --repo-update
    else
      echo "[bootstrap] ERROR: CocoaPods still unavailable after gem install" >&2
      exit 1
    fi
  else
    echo "[bootstrap] ERROR: CocoaPods not available on this agent" >&2
    exit 1
  fi

  # Restore original Podfile if modified
  restore_ci_podfile

  # Verify Pods installed
  if [[ ! -f "Pods/Target Support Files/Pods-fearlessAll-fearless/Pods-fearlessAll-fearless.debug.xcconfig" ]]; then
    echo "[bootstrap] ERROR: Missing Pods Target Support Files after pod install" >&2
    exit 1
  fi
else
  echo "[bootstrap] No Podfile found; skipping pod install"
fi

# pod install may rewrite the workspace and drop committed SwiftPM metadata.
if [[ -x scripts/deps/restore-swiftpm-contract-files.sh ]]; then
  scripts/deps/restore-swiftpm-contract-files.sh "$WORKSPACE_DIR" "[bootstrap]"
fi

# 2) Resolve SPM into a deterministic location (clean + mirrors + enforce SSF pin)
SP_DIR="${SP_DIR:-$WORKSPACE_DIR/SourcePackages}"
# Clean previous SPM state to avoid sticky duplicates
rm -rf "$SP_DIR" || true
rm -rf "$WORKSPACE_DIR/DerivedData"/*/SourcePackages || true
# Note: SPM mirrors not set here; project pins Web3 to a single source to avoid duplication
mkdir -p "$SP_DIR"
if [[ -f fearless.xcworkspace/contents.xcworkspacedata ]]; then
  # Enforce the known-good shared-features-spm revision before resolving
  if [[ -f scripts/deps/enforce-ssf-pin.sh ]]; then
    bash scripts/deps/enforce-ssf-pin.sh
  fi
  if [[ -x scripts/deps/check-dependency-contracts.sh ]]; then
    scripts/deps/check-dependency-contracts.sh
  fi
  xcodebuild -resolvePackageDependencies -workspace fearless.xcworkspace -scheme fearless -clonedSourcePackagesDirPath "$SP_DIR"
else
  echo "[bootstrap] WARNING: Workspace not found; skipping SPM resolve"
fi

# Verify the exact resolved source; never repair dependency contents during a build.
SOURCE_PACKAGES_DIR="$SP_DIR" python3 scripts/deps/verify-shared-features-source.py "$WORKSPACE_DIR"

popd >/dev/null
echo "[bootstrap] Completed CI bootstrap"
