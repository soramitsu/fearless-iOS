#!/usr/bin/env bash
set -euo pipefail

readonly REQUIRED_FASTLANE_VERSION="2.241.1"
readonly LOG_PREFIX="[fearless-fastlane]"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
readonly SCRIPT_DIR
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
readonly REPO_ROOT

fail() {
  printf '%s ERROR: %s\n' "$LOG_PREFIX" "$*" >&2
  exit 1
}

version_output="$(FASTLANE_SKIP_UPDATE_CHECK=1 bash "$SCRIPT_DIR/bundle.sh" fastlane exec fastlane --version 2>&1)" || {
  printf '%s\n' "$version_output" >&2
  fail "Fastlane could not start"
}
actual_version="$(printf '%s\n' "$version_output" | sed -nE 's/^fastlane ([0-9]+\.[0-9]+\.[0-9]+)$/\1/p' | tail -n 1)"
[[ "$actual_version" == "$REQUIRED_FASTLANE_VERSION" ]] ||
  fail "reviewed Fastlane ${REQUIRED_FASTLANE_VERSION} is required; found ${actual_version:-unknown}"

export FASTLANE_SKIP_UPDATE_CHECK=1
export FASTLANE_HIDE_CHANGELOG=1
export FASTLANE_SKIP_DOCS=1
export SKIP_SLOW_FASTLANE_WARNING=1
cd "$REPO_ROOT"
exec bash "$SCRIPT_DIR/bundle.sh" fastlane exec fastlane "$@"
