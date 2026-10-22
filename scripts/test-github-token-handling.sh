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
unset GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GH_PAT_READ GH_READ_TOKEN FEARLESS_GITHUB_READ_TOKEN

assert_token_absent() {
  if grep -rqF "$TOKEN_SENTINEL" "$@" 2>/dev/null; then
    fail "$1 exposed the GitHub token"
  fi
}

credential_for() {
  printf 'protocol=https\nhost=%s\npath=soramitsu/fearless-keys.git\n\n' "$1" | git credential fill 2>/dev/null || true
}

# The CI token reaches git only through the scoped helper, only for github.com,
# and replaces a stale credential the keychain or global config would offer.
reset_home
git config --global credential.helper \
  '!f() { test "$1" = get || exit 0; echo username=stale-user; echo password=stale-password; }; f'
global_config_before="$(cat "$HOME/.gitconfig")"
scoped_output="$(
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.example GIT_CONFIG_VALUE_0=kept
  # shellcheck source=ci/scope-github-read-token.sh
  source "$ROOT_DIR/scripts/ci/scope-github-read-token.sh"
  scope_github_read_token "$TOKEN_SENTINEL" >"$TMP_DIR/scope.log" 2>&1
  printf 'kept=%s\n' "$(git config core.example)"
  printf 'github=%s\n' "$(credential_for github.com | tr '\n' ' ')"
  printf 'other=%s\n' "$(credential_for example.com | tr '\n' ' ')"
)"
grep -Fxq 'kept=kept' <<<"$scoped_output" || fail "scoping dropped existing GIT_CONFIG_* entries"
grep -Fq "github=protocol=https host=github.com username=x-access-token password=$TOKEN_SENTINEL" <<<"$scoped_output" ||
  fail "git did not receive the scoped token for github.com"
grep -Fq 'other=protocol=https host=example.com username=stale-user password=stale-password' <<<"$scoped_output" ||
  fail "the scoped token changed credentials for another host"
[[ ! -s "$TMP_DIR/scope.log" ]] || fail "scoping the token printed output"
[[ "$(cat "$HOME/.gitconfig")" == "$global_config_before" ]] || fail "scoping the token changed the global git config"
assert_token_absent "$HOME"
if (
  source "$ROOT_DIR/scripts/ci/scope-github-read-token.sh"
  scope_github_read_token ""
); then
  fail "an empty token was scoped"
fi

bootstrap="$ROOT_DIR/scripts/ci/bootstrap.sh"
grep -Fq 'scope-github-read-token.sh"' "$bootstrap" || fail "bootstrap does not load the token scoping helper"
grep -Fq 'scope_github_read_token "$GH_TOKEN_SRC"' "$bootstrap" || fail "bootstrap does not scope the CI token"
for checked in "$bootstrap" "$ROOT_DIR/scripts/secrets/setup-private-pods.sh" "$ROOT_DIR/scripts/ci/fix-git-url-rewrite.sh" \
  "$ROOT_DIR"/.github/workflows/*.yml; do
  if grep -En 'git config --global[^#]*\$\{?(GH_TOKEN_SRC|GH_PAT_READ|GH_READ_TOKEN|TOKEN)' "$checked"; then
    fail "${checked#"$ROOT_DIR"/} writes a GitHub token into the global git config"
  fi
done

# The developer helper stores the token with the credential helper, never in
# git config, and never shows it.
reset_home
mkdir -p "$TMP_DIR/fixture/scripts/secrets"
cp "$ROOT_DIR/scripts/secrets/setup-private-pods.sh" "$TMP_DIR/fixture/scripts/secrets/"
setup="$TMP_DIR/fixture/scripts/secrets/setup-private-pods.sh"
if GH_PAT_READ="$TOKEN_SENTINEL" bash "$setup" >"$TMP_DIR/setup.log" 2>&1 </dev/null; then
  fail "the private-pod helper ran without a credential helper to keep the token"
fi
assert_token_absent "$TMP_DIR/setup.log" "$HOME"
git config --global credential.helper "!f() { test \"\$1\" = store && cat >\"$TMP_DIR/stored\"; exit 0; }; f"
GH_PAT_READ="$TOKEN_SENTINEL" bash "$setup" >"$TMP_DIR/setup.log" 2>&1 </dev/null ||
  fail "the private-pod helper failed: $(tail -n 3 "$TMP_DIR/setup.log")"
grep -Fxq "password=$TOKEN_SENTINEL" "$TMP_DIR/stored" || fail "the private-pod helper did not store the token"
grep -Fxq 'host=github.com' "$TMP_DIR/stored" || fail "the private-pod helper stored the token for the wrong host"
assert_token_absent "$TMP_DIR/setup.log" "$HOME"
grep -Fxq 'export INCLUDE_FEARLESS_KEYS=1' "$TMP_DIR/fixture/.env.private" || fail "the private-pod helper did not write .env.private"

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
