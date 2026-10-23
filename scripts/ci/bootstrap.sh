#!/usr/bin/env bash
set -euo pipefail

# CI bootstrap for Fearless iOS: Pods, SPM, LFS, and package-contract preparation

echo "[bootstrap] Starting CI bootstrap"

# Ensure UTF-8 locale for Ruby/CocoaPods
export LANG=${LANG:-en_US.UTF-8}
export LC_ALL=${LC_ALL:-en_US.UTF-8}
WORKSPACE_DIR=${WORKSPACE:-$(pwd)}
pushd "$WORKSPACE_DIR" >/dev/null

# 1) Install only the reviewed, frozen Ruby and CocoaPods graph.
if [[ -f Podfile ]]; then
  bash scripts/ruby-bundle.sh install
  bash scripts/ruby-bundle.sh exec ruby scripts/test-ruby-toolchain.rb
  bash scripts/ruby-bundle.sh exec pod install --deployment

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
