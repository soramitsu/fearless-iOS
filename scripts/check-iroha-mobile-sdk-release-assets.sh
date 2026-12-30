#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  scripts/check-iroha-mobile-sdk-release-assets.sh --release-dir <dir> [--version <version>]
  scripts/check-iroha-mobile-sdk-release-assets.sh --download --tag <tag> [--repo <owner/repo>] [--unlinked]
  scripts/check-iroha-mobile-sdk-release-assets.sh --self-test

Validates the Apple Iroha mobile SDK release assets produced by ../iroha:
  - NoritoBridge-<version>.xcframework.zip
  - NoritoBridge-<version>.artifacts.json
  - SHA256SUMS-apple-<version>.txt or SHA256SUMS-all-<version>.txt
  - mobile-sdk-apple-<version>.artifacts.json or mobile-sdk-all-<version>.artifacts.json

The XCFramework zip must contain iOS device, iOS simulator, and macOS slices
with libNoritoBridge.a, headers, and module maps. The reviewed tag must also
match the pinned archive, slice digests, and tagged Swift loader identities.

--unlinked also accepts the one replacement archive recorded as unapproved, and
only while the config keeps the SDK unlinked. Any other archive still fails.
USAGE
}

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RELEASE_DIR=""
VERSION=""
DOWNLOAD=0
SELF_TEST=0
UNLINKED=()
REPO="${IROHA_MOBILE_SDK_RELEASE_REPO:-hyperledger/iroha}"
TAG="${IROHA_MOBILE_SDK_RELEASE_TAG:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --release-dir)
      shift
      RELEASE_DIR="${1:-}"
      ;;
    --release-dir=*)
      RELEASE_DIR="${1#*=}"
      ;;
    --version)
      shift
      VERSION="${1:-}"
      ;;
    --version=*)
      VERSION="${1#*=}"
      ;;
    --download)
      DOWNLOAD=1
      ;;
    --tag)
      shift
      TAG="${1:-}"
      ;;
    --tag=*)
      TAG="${1#*=}"
      ;;
    --repo)
      shift
      REPO="${1:-}"
      ;;
    --repo=*)
      REPO="${1#*=}"
      ;;
    --unlinked)
      UNLINKED=(--unlinked)
      ;;
    --self-test)
      SELF_TEST=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[iroha-sdk-assets] ERROR: unexpected argument: $1" >&2
      usage >&2
      exit 64
      ;;
  esac
  shift
done

fail() {
  echo "[iroha-sdk-assets] ERROR: $*" >&2
  exit 1
}

require_tool() {
  command -v "$1" >/dev/null 2>&1 || fail "$1 is required"
}

infer_version() {
  local dir="$1"
  local files=()
  local file base
  while IFS= read -r file; do
    files+=("$file")
  done < <(find "$dir" -maxdepth 1 -type f -name 'NoritoBridge-*.xcframework.zip' | sort)

  [[ ${#files[@]} -eq 1 ]] || fail "expected exactly one NoritoBridge-*.xcframework.zip in $dir, found ${#files[@]}"
  base="$(basename "${files[0]}")"
  base="${base#NoritoBridge-}"
  printf '%s' "${base%.xcframework.zip}"
}

download_release_assets() {
  [[ -n "$TAG" ]] || fail "--download requires --tag or IROHA_MOBILE_SDK_RELEASE_TAG"
  require_tool gh
  RELEASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/iroha-apple-sdk-assets.XXXXXX")"
  VERSION="$TAG"
  gh release download "$TAG" \
    --repo "$REPO" \
    --dir "$RELEASE_DIR" \
    --pattern "NoritoBridge-${TAG}.xcframework.zip" \
    --pattern "NoritoBridge-${TAG}.artifacts.json" \
    --pattern "SHA256SUMS-all-${TAG}.txt" \
    --pattern "mobile-sdk-all-${TAG}.artifacts.json" \
    --pattern "SHA256SUMS-apple-${TAG}.txt" \
    --pattern "mobile-sdk-apple-${TAG}.artifacts.json"
}

validate_release_dir() {
  require_tool python3

  [[ -n "$RELEASE_DIR" ]] || fail "--release-dir is required unless --download is used"
  [[ -d "$RELEASE_DIR" ]] || fail "release dir does not exist: $RELEASE_DIR"

  if [[ -z "$VERSION" ]]; then
    VERSION="$(infer_version "$RELEASE_DIR")"
  fi

  python3 -IB "$SCRIPT_DIR/verify-iroha-mobile-sdk-assets.py" "$RELEASE_DIR" "$VERSION" ${UNLINKED[@]+"${UNLINKED[@]}"}
}

run_self_test() {
  require_tool python3
  python3 -IB "$SCRIPT_DIR/test-iroha-mobile-sdk-release-assets.py"
}

if [[ "$SELF_TEST" == "1" ]]; then
  run_self_test
  exit 0
fi

if [[ "$DOWNLOAD" == "1" ]]; then
  download_release_assets
fi

validate_release_dir
