#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd -P)"
fixture="$(mktemp -d "${TMPDIR:-/tmp}/fearless-fastlane-version.XXXXXX")"
trap 'rm -rf "$fixture"' EXIT

cat > "$fixture/fastlane" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--version" ]]; then
  printf 'fastlane %s\n' "$FIXTURE_FASTLANE_VERSION"
  exit 0
fi
[[ "$FASTLANE_SKIP_UPDATE_CHECK" == 1 && "$FASTLANE_SKIP_DOCS" == 1 ]]
[[ "$PWD" == "$FIXTURE_REPO_ROOT" && "$*" == 'lanes' ]]
printf 'forwarded\n' > "$FIXTURE_MARKER"
STUB
chmod +x "$fixture/fastlane"
export FASTLANE_BIN="$fixture/fastlane" FIXTURE_MARKER="$fixture/invoked" FIXTURE_REPO_ROOT="$REPO_ROOT"

for version in 2.238.0 2.240.1 2.241.0 unknown; do
  if FIXTURE_FASTLANE_VERSION="$version" bash "$SCRIPT_DIR/fastlane.sh" lanes > "$fixture/log" 2>&1; then
    printf 'Unexpected acceptance of Fastlane %s\n' "$version" >&2
    exit 1
  fi
  [[ ! -e "$FIXTURE_MARKER" ]]
  rg -F 'reviewed Fastlane 2.241.1 is required' "$fixture/log" >/dev/null
done

FIXTURE_FASTLANE_VERSION=2.241.1 bash "$SCRIPT_DIR/fastlane.sh" lanes
[[ "$(cat "$FIXTURE_MARKER")" == forwarded ]]
printf '%s\n' '[fastlane-version-test] 4 rejected versions and exact-version delegation passed'
