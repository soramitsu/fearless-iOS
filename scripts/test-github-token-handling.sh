#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
TOKEN_SENTINEL="SUPER_SECRET_GITHUB_TOKEN_SENTINEL"

fail() {
  echo "[github-token-handling-test][error] $*" >&2
  exit 1
}

# Every git call below sees only the fixture's global config: no system config,
# no keychain, no terminal prompt.
reset_home() {
  rm -rf "$TMP_DIR/home" "$TMP_DIR/xdg"
  mkdir -p "$TMP_DIR/home"
}
export HOME="$TMP_DIR/home" XDG_CONFIG_HOME="$TMP_DIR/xdg" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
unset GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS

assert_token_absent() {
  if grep -rqF "$TOKEN_SENTINEL" "$@" 2>/dev/null; then
    fail "$1 exposed the GitHub token"
  fi
}

# No CI script or workflow writes a GitHub token into the global git config.
for checked in "$ROOT_DIR/scripts/ci/bootstrap.sh" "$ROOT_DIR/scripts/ci/fix-git-url-rewrite.sh" \
  "$ROOT_DIR"/.github/workflows/*.yml; do
  if grep -En 'git config --global[^#]*\$\{?(GH_TOKEN_SRC|GH_PAT_READ|GH_READ_TOKEN|TOKEN)' "$checked"; then
    fail "${checked#"$ROOT_DIR"/} writes a GitHub token into the global git config"
  fi
done

# The rewrite cleanup removes token-bearing rewrites without printing them.
reset_home
git config --global url."https://$TOKEN_SENTINEL@github.com/".insteadOf "https://github.com/"
git config --global url."https://$TOKEN_SENTINEL:x-oauth-basic@github.com/soramitsu/".insteadOf "https://github.com/soramitsu/"
git config --global url.'${GH_PAT_READ:+https://${GH_PAT_READ}@github.com/}'.insteadOf "https://github.com/broken/"
git config --global url."https://mirror.example/".insteadOf "https://example.org/"
bash "$ROOT_DIR/scripts/ci/fix-git-url-rewrite.sh" >"$TMP_DIR/cleanup.log" 2>&1 || fail "the rewrite cleanup failed"
assert_token_absent "$TMP_DIR/cleanup.log" "$HOME"
remaining="$(git config --global --get-regexp '^url\.' || true)"
[[ "$remaining" == 'url.https://mirror.example/.insteadof https://example.org/' ]] ||
  fail "the rewrite cleanup kept a broken or credential-bearing rewrite, or removed an unrelated one"

echo "[github-token-handling-test] all fixtures passed"
