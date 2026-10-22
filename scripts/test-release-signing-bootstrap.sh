#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BOOTSTRAP="$ROOT_DIR/scripts/ci/run-release-signing-ci.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
BIN_DIR="$TMP_DIR/bin"
OUTPUT_DIR="$TMP_DIR/output"
SECURITY_LOG="$TMP_DIR/security.log"
TOOL_LOG="$TMP_DIR/tools.log"
IMPORT_ARGS="$TMP_DIR/import-args"
UNSIGNED_ARCHIVE="$TMP_DIR/download/unsigned-release-archive.tar.gz"
SECRET_SENTINEL="SUPER_SECRET_BOOTSTRAP_SENTINEL"
OVERRIDE_NAMES=(
  IOS_RELEASE_ROOT_DIR IOS_RELEASE_GATE_BIN IOS_RELEASE_SECURITY_BIN IOS_RELEASE_PLUTIL_BIN
  IOS_RELEASE_BASE64_BIN IOS_RELEASE_OPENSSL_BIN IOS_RELEASE_CODESIGN_BIN
  IOS_RELEASE_SIGNING_KEYCHAIN IOS_RELEASE_PROVISIONING_PROFILE IOS_RELEASE_UNSIGNED_ARCHIVE
  IOS_RELEASE_EXPECTED_GIT_COMMIT
)

fail() {
  echo "[release-signing-bootstrap-test][error] $*" >&2
  exit 1
}

mkdir -p "$BIN_DIR" "$OUTPUT_DIR" "$(dirname "$UNSIGNED_ARCHIVE")"
printf 'fixture unsigned archive\n' >"$UNSIGNED_ARCHIVE"
unsigned_archive_sha256="$(shasum -a 256 "$UNSIGNED_ARCHIVE" | awk '{ print $1 }')"

cat >"$BIN_DIR/security" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$1" >>"$FAKE_SECURITY_LOG"
case "${1:-}" in
  list-keychains)
    if [[ "$*" == *" -s "* ]]; then
      exit 0
    fi
    printf '    "%s"\n' "$FAKE_ORIGINAL_KEYCHAIN"
    ;;
  create-keychain)
    touch "${@: -1}"
    ;;
  set-keychain-settings|unlock-keychain|set-key-partition-list)
    ;;
  import)
    if [[ "${FAKE_IMPORT_FAIL:-0}" == "1" ]]; then exit 71; fi
    # Record the import flags without the certificate password.
    arguments=("$@")
    for ((index = 0; index < ${#arguments[@]}; index++)); do
      if [[ "${arguments[index]}" == "-P" ]]; then
        arguments[index + 1]="[password]"
      fi
    done
    printf '%s\n' "${arguments[*]}" >"$FAKE_IMPORT_ARGS"
    ;;
  delete-keychain)
    rm -f -- "${@: -1}"
    [[ "${FAKE_DELETE_FAIL:-0}" != "1" ]]
    ;;
  *) exit 64 ;;
esac
SCRIPT

for tool in base64 openssl; do
  cat >"$BIN_DIR/$tool" <<SCRIPT
#!/usr/bin/env bash
printf '%s\n' "$tool" >>"\$FAKE_TOOL_LOG"
exec /usr/bin/$tool "\$@"
SCRIPT
done

cat >"$BIN_DIR/gate" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
[[ "$IOS_RELEASE_SIGNING_REQUIRED" == "1" ]]
# The gate gets the ephemeral keychain and the decoded profile from the
# bootstrap's private directory, and the archive with its recorded digest.
[[ "$IOS_RELEASE_SIGNING_KEYCHAIN" == "$FAKE_RUNNER_TEMP"/fearless-signing-bootstrap.*/release-signing.keychain-db ]] || exit 75
[[ -f "$IOS_RELEASE_SIGNING_KEYCHAIN" ]] || exit 75
[[ "$IOS_RELEASE_PROVISIONING_PROFILE" == "$(dirname "$IOS_RELEASE_SIGNING_KEYCHAIN")/release.mobileprovision" ]] || exit 76
[[ "$(cat "$IOS_RELEASE_PROVISIONING_PROFILE")" == "fearless-self-test-fixture:profile" ]] || exit 76
[[ "$(stat -f '%Lp' "$IOS_RELEASE_PROVISIONING_PROFILE")" == "600" ]] || exit 76
[[ "$IOS_RELEASE_UNSIGNED_ARCHIVE" == "$FAKE_UNSIGNED_ARCHIVE" ]] || exit 77
[[ "$IOS_RELEASE_UNSIGNED_ARCHIVE_SHA256" == "$FAKE_UNSIGNED_ARCHIVE_SHA256" ]] || exit 77
# The archive must never be signed while the decoded certificate is still on
# disk, or with the encoded secrets or the password in the gate's environment.
imported_certificate="$(awk '{ print $2 }' "$FAKE_IMPORT_ARGS")"
[[ -n "$imported_certificate" && ! -e "$imported_certificate" ]] || exit 73
[[ -z "${IOS_RELEASE_CERTIFICATE_P12_BASE64+x}" && -z "${IOS_RELEASE_CERTIFICATE_PASSWORD+x}" &&
  -z "${IOS_RELEASE_PROVISIONING_PROFILE_BASE64+x}" ]] || exit 78
if [[ "${FAKE_GATE_FAIL:-0}" == "1" ]]; then exit 72; fi
echo "[fake-release-signing-gate] PASSED"
SCRIPT
chmod +x "$BIN_DIR/security" "$BIN_DIR/base64" "$BIN_DIR/openssl" "$BIN_DIR/gate"

# The bootstrap's self-test switch accepts only material with this prefix.
certificate_base64="$(printf 'fearless-self-test-fixture:certificate' | base64 | tr -d '\n')"
profile_base64="$(printf 'fearless-self-test-fixture:profile' | base64 | tr -d '\n')"
# Looks like a real PKCS#12 certificate: DER, so its base64 starts with "MII".
real_looking_certificate_base64="$(printf '\060\202\013\266\002\001\003' | base64 | tr -d '\n')"

reset_run() {
  rm -rf "$OUTPUT_DIR" "$IMPORT_ARGS" "${TMP_DIR:?}/home"
  mkdir -p "$OUTPUT_DIR"
  : >"$SECURITY_LOG"
  : >"$TOOL_LOG"
}

run_bootstrap() {
  reset_run
  GITHUB_ACTIONS="${TEST_GITHUB_ACTIONS:-false}" \
  IOS_RELEASE_BOOTSTRAP_SELF_TEST="${TEST_SELF_TEST-1}" \
  GITHUB_EVENT_NAME="${TEST_GITHUB_EVENT_NAME:-push}" \
  GITHUB_REF="${TEST_GITHUB_REF:-refs/heads/develop}" \
  IOS_RELEASE_SIGNING_REQUIRED="${TEST_SIGNING_REQUIRED:-1}" \
  IOS_RELEASE_CERTIFICATE_P12_BASE64="${TEST_CERTIFICATE_BASE64-$certificate_base64}" \
  IOS_RELEASE_CERTIFICATE_PASSWORD="${TEST_CERTIFICATE_PASSWORD-$SECRET_SENTINEL}" \
  IOS_RELEASE_PROVISIONING_PROFILE_BASE64="${TEST_PROFILE_BASE64-$profile_base64}" \
  IOS_RELEASE_UNSIGNED_ARCHIVE="${TEST_UNSIGNED_ARCHIVE-$UNSIGNED_ARCHIVE}" \
  IOS_RELEASE_UNSIGNED_ARCHIVE_SHA256="${TEST_UNSIGNED_ARCHIVE_SHA256-$unsigned_archive_sha256}" \
  IOS_RELEASE_ROOT_DIR="$TMP_DIR" \
  IOS_RELEASE_GATE_BIN="$BIN_DIR/gate" \
  IOS_RELEASE_SECURITY_BIN="$BIN_DIR/security" \
  IOS_RELEASE_PLUTIL_BIN="/usr/bin/plutil" \
  IOS_RELEASE_BASE64_BIN="$BIN_DIR/base64" \
  IOS_RELEASE_OPENSSL_BIN="$BIN_DIR/openssl" \
  FAKE_SECURITY_LOG="$SECURITY_LOG" \
  FAKE_TOOL_LOG="$TOOL_LOG" \
  FAKE_IMPORT_ARGS="$IMPORT_ARGS" \
  FAKE_ORIGINAL_KEYCHAIN="$TMP_DIR/original.keychain-db" \
  FAKE_RUNNER_TEMP="$TMP_DIR" \
  FAKE_UNSIGNED_ARCHIVE="$UNSIGNED_ARCHIVE" \
  FAKE_UNSIGNED_ARCHIVE_SHA256="$unsigned_archive_sha256" \
  FAKE_IMPORT_FAIL="${TEST_IMPORT_FAIL:-0}" \
  FAKE_DELETE_FAIL="${TEST_DELETE_FAIL:-0}" \
  FAKE_GATE_FAIL="${TEST_GATE_FAIL:-0}" \
  HOME="$TMP_DIR/home" \
  RUNNER_TEMP="$TMP_DIR" \
    "$BOOTSTRAP" >"$OUTPUT_DIR/stdout" 2>"$OUTPUT_DIR/stderr"
}

assert_no_secret_leak() {
  if grep -Fq "$SECRET_SENTINEL" "$OUTPUT_DIR/stdout" "$OUTPUT_DIR/stderr"; then
    fail "$1 leaked signing material"
  fi
}

assert_no_tool_ran() {
  if [[ -s "$SECURITY_LOG" || -s "$TOOL_LOG" ]]; then
    fail "$1 ran a signing tool before refusing"
  fi
}

assert_no_ephemeral_state() {
  if [[ -e "$TMP_DIR/home" ]]; then
    fail "$1 installed a provisioning profile or wrote outside its temporary directory"
  fi
  if find "$TMP_DIR" -maxdepth 1 -name 'fearless-signing-bootstrap.*' -print -quit | grep -q .; then
    fail "$1 left its temporary signing directory"
  fi
}

expect_failure() {
  local label="$1"
  if run_bootstrap; then
    fail "$label was accepted"
  fi
  assert_no_secret_leak "$label"
  assert_no_ephemeral_state "$label"
}

run_bootstrap || {
  sed -n '1,80p' "$OUTPUT_DIR/stderr" >&2
  fail "valid trusted-push bootstrap was rejected"
}
grep -Fq 'PASSED' "$OUTPUT_DIR/stdout" || fail "valid bootstrap did not report success"
assert_no_secret_leak "valid bootstrap"
assert_no_ephemeral_state "valid bootstrap"
grep -Fxq 'delete-keychain' "$SECURITY_LOG" || fail "valid bootstrap did not delete its ephemeral keychain"
import_arguments="$(cat "$IMPORT_ARGS")"
[[ "$import_arguments" == *" -k $TMP_DIR/fearless-signing-bootstrap."*"/release-signing.keychain-db "* ]] ||
  fail "certificate was not imported into the dedicated temporary keychain"
[[ "$import_arguments" == *" -x -T /usr/bin/codesign" ]] ||
  fail "certificate was not imported non-extractable for codesign only"
[[ "$import_arguments" != *"/usr/bin/security"* ]] ||
  fail "the security tool was allowed to use the imported key"

TEST_GITHUB_EVENT_NAME=pull_request expect_failure "pull-request signing bootstrap"
TEST_GITHUB_REF=refs/heads/feature/untrusted expect_failure "untrusted-branch signing bootstrap"
TEST_SIGNING_REQUIRED=0 expect_failure "optional signing on trusted push"
TEST_CERTIFICATE_BASE64='' TEST_CERTIFICATE_PASSWORD='' TEST_PROFILE_BASE64='' \
  expect_failure "missing signing secrets"
TEST_CERTIFICATE_PASSWORD='' expect_failure "partially configured signing secrets"
TEST_CERTIFICATE_BASE64='not_base64!' expect_failure "malformed certificate base64"
TEST_IMPORT_FAIL=1 expect_failure "certificate import failure"
TEST_GATE_FAIL=1 expect_failure "signed archive gate failure"
TEST_DELETE_FAIL=1 expect_failure "ephemeral keychain cleanup failure"

TEST_UNSIGNED_ARCHIVE="$TMP_DIR/download/missing.tar.gz" expect_failure "missing unsigned Release archive"
assert_no_tool_ran "missing unsigned Release archive"
TEST_UNSIGNED_ARCHIVE_SHA256='not-a-digest' expect_failure "malformed unsigned archive digest"
assert_no_tool_ran "malformed unsigned archive digest"

TEST_SELF_TEST='' expect_failure "signing outside GitHub Actions without the self-test switch"
assert_no_tool_ran "signing outside GitHub Actions without the self-test switch"
TEST_CERTIFICATE_BASE64="$real_looking_certificate_base64" \
  expect_failure "self-test switch with real-looking signing material"
assert_no_tool_ran "self-test switch with real-looking signing material"

# Inside GitHub Actions every override points at a missing program or file
# here, the self-test switch is set, and the runner temporary directory, where
# the downloaded archive must be, is missing. The run must get past the tool
# check on the system tools and stop only at the missing archive, without
# consulting any override or touching a keychain.
reset_run
github_actions_run=(
  GITHUB_ACTIONS=true
  IOS_RELEASE_BOOTSTRAP_SELF_TEST=1
  GITHUB_EVENT_NAME=push
  GITHUB_REF=refs/heads/develop
  IOS_RELEASE_SIGNING_REQUIRED=1
  "IOS_RELEASE_CERTIFICATE_P12_BASE64=$certificate_base64"
  "IOS_RELEASE_CERTIFICATE_PASSWORD=$SECRET_SENTINEL"
  "IOS_RELEASE_PROVISIONING_PROFILE_BASE64=$profile_base64"
  "IOS_RELEASE_UNSIGNED_ARCHIVE_SHA256=$unsigned_archive_sha256"
  "HOME=$TMP_DIR/home"
  "RUNNER_TEMP=$TMP_DIR/missing-runner-temp"
)
for override_name in "${OVERRIDE_NAMES[@]}"; do
  github_actions_run+=("$override_name=$TMP_DIR/missing/$override_name")
done
if (export "${github_actions_run[@]}" && "$BOOTSTRAP") >"$OUTPUT_DIR/stdout" 2>"$OUTPUT_DIR/stderr"; then
  fail "GitHub Actions run without a downloaded archive was accepted"
fi
assert_no_secret_leak "GitHub Actions run with tool overrides"
for override_name in "${OVERRIDE_NAMES[@]}"; do
  grep -Fq "ignoring $override_name inside GitHub Actions" "$OUTPUT_DIR/stderr" ||
    fail "GitHub Actions run did not report the ignored $override_name"
done
if grep -Fq 'command is unavailable' "$OUTPUT_DIR/stderr"; then
  fail "GitHub Actions run resolved a signing tool through an override"
fi
grep -Fq 'The unsigned Release archive was not downloaded.' "$OUTPUT_DIR/stderr" ||
  fail "GitHub Actions run did not look for the archive in the runner temporary directory"
[[ ! -e "$TMP_DIR/home" ]] || fail "GitHub Actions run wrote outside its temporary directory"

echo "[release-signing-bootstrap-test] all behavioral fixtures passed"
