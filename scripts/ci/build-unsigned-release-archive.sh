#!/usr/bin/env bash
set -euo pipefail

# Archives the Release app without signing it and packs the archive for the
# release-signing job. This runs the dependency code (CocoaPods and SwiftPM
# build phases), so it runs only where no signing material exists; the
# release-signing job signs the result with Apple's tools alone.

PREFIX="[unsigned-release-archive]"
ROOT_DIR="${IOS_RELEASE_ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
WORKSPACE="$ROOT_DIR/fearless.xcworkspace"
SCHEME="fearless"
SOURCE_PACKAGES_DIR="$ROOT_DIR/SourcePackages"
XCODEBUILD_BIN="${IOS_RELEASE_XCODEBUILD_BIN:-$(xcrun --find xcodebuild 2>/dev/null || true)}"
EXPECTED_BUNDLE_ID="jp.co.soramitsu.fearlesswallet"
TARBALL_NAME="unsigned-release-archive.tar.gz"

fail() {
  echo "$PREFIX ERROR: $*" >&2
  exit 1
}

output_dir=""
while (($#)); do
  case "$1" in
    --output-dir)
      (($# >= 2)) || fail "--output-dir requires a value."
      output_dir="$2"
      shift 2
      ;;
    *) fail "Unknown argument: $1" ;;
  esac
done

[[ "$output_dir" == /* ]] || fail "--output-dir must be an absolute path."
[[ ! -e "$output_dir" && ! -L "$output_dir" ]] || fail "--output-dir must not exist yet."
[[ -n "$XCODEBUILD_BIN" && -x "$XCODEBUILD_BIN" ]] || fail "xcodebuild is unavailable."
[[ -d "$WORKSPACE" ]] || fail "The iOS workspace is unavailable."
[[ -d "$SOURCE_PACKAGES_DIR/checkouts" ]] || fail \
  "Resolved Swift packages are unavailable; resolve them into the repository SourcePackages directory first."

source_commit="$(git -C "$ROOT_DIR" rev-parse --verify HEAD 2>/dev/null || true)"
[[ "$source_commit" =~ ^[0-9a-f]{40}$ ]] || fail "The source commit could not be determined."
if [[ "${GITHUB_ACTIONS:-false}" == "true" ]]; then
  [[ "$source_commit" == "${GITHUB_SHA:-}" ]] || fail \
    "The checkout is not the commit this workflow run is for."
fi

work_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/fearless-unsigned-archive.XXXXXX")"
cleanup() {
  rm -rf "$work_dir"
}
trap cleanup EXIT INT TERM
archive_path="$work_dir/fearless.xcarchive"
build_log="$work_dir/xcodebuild.log"

# CODE_SIGNING_ALLOWED=NO applies to every target in the workspace, so neither
# the app nor any Pod, package or resource bundle is signed or provisioned
# here. FEARLESS_GIT_COMMIT records the commit, which the signing job checks.
if ! SOURCE_PACKAGES_DIR="$SOURCE_PACKAGES_DIR" \
  ALLOW_DERIVEDDATA_FALLBACK=0 \
  STRICT_REQUIRED_PATCHES=1 \
  "$XCODEBUILD_BIN" \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -clonedSourcePackagesDirPath "$SOURCE_PACKAGES_DIR" \
    -disableAutomaticPackageResolution \
    -archivePath "$archive_path" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    "FEARLESS_GIT_COMMIT=$source_commit" \
    archive >"$build_log" 2>&1; then
  echo "$PREFIX ERROR: the unsigned Release archive failed:" >&2
  grep -E '(^|[[:space:]])(error:|ERROR:)|\*\* ARCHIVE FAILED \*\*' "$build_log" | tail -n 40 >&2 || true
  exit 1
fi

applications_dir="$archive_path/Products/Applications"
[[ -d "$applications_dir" ]] || fail "The Release archive contains no Applications directory."
app_count="$(find "$applications_dir" -mindepth 1 -maxdepth 1 -name '*.app' | awk 'END { print NR }')"
[[ "$app_count" == "1" && -d "$applications_dir/fearless.app" ]] || fail \
  "The Release archive must contain exactly the fearless application."
app_path="$applications_dir/fearless.app"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app_path/Info.plist" 2>/dev/null || true)" == "$EXPECTED_BUNDLE_ID" ]] || fail \
  "The archived application bundle identifier does not match the production contract."
[[ ! -e "$app_path/_CodeSignature" && ! -e "$app_path/embedded.mobileprovision" ]] || fail \
  "The Release archive was signed or provisioned; this job must not hold signing material."

mkdir -p "$output_dir"
tarball="$output_dir/$TARBALL_NAME"
# No extended attributes, ACLs, flags or AppleDouble entries: the signing job
# unpacks file contents and modes only.
COPYFILE_DISABLE=1 /usr/bin/tar -c -z --no-mac-metadata --no-xattrs --no-acls --no-fflags \
  -f "$tarball" -C "$work_dir" fearless.xcarchive || fail "The Release archive could not be packed."
digest="$(/usr/bin/shasum -a 256 "$tarball" | awk '{ print $1 }')"
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || fail "The packed archive digest could not be computed."
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'sha256=%s\n' "$digest" >>"$GITHUB_OUTPUT"
fi

echo "$PREFIX PASSED: unsigned Release archive of $source_commit packed as $TARBALL_NAME (sha256 $digest)."
