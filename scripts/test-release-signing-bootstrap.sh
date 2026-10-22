#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BOOTSTRAP="$ROOT_DIR/scripts/ci/run-release-signing-ci.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
BIN_DIR="$TMP_DIR/bin"
PROFILE_DIR="$TMP_DIR/profiles"
OUTPUT_DIR="$TMP_DIR/output"
SECURITY_LOG="$TMP_DIR/security.log"
TOOL_LOG="$TMP_DIR/tools.log"
IMPORT_ARGS="$TMP_DIR/import-args"
SECRET_SENTINEL="SUPER_SECRET_BOOTSTRAP_SENTINEL"
OVERRIDE_NAMES=(
  IOS_RELEASE_ROOT_DIR IOS_RELEASE_GATE_BIN IOS_RELEASE_SECURITY_BIN IOS_RELEASE_PLUTIL_BIN
  IOS_RELEASE_BASE64_BIN IOS_RELEASE_OPENSSL_BIN IOS_RELEASE_PROFILE_INSTALL_DIR
  IOS_RELEASE_XCODEBUILD_BIN IOS_RELEASE_CODESIGN_BIN IOS_RELEASE_WORKSPACE
  IOS_RELEASE_SCHEME IOS_RELEASE_SOURCE_PACKAGES_DIR
)

fail() {
  echo "[release-signing-bootstrap-test][error] $*" >&2
  exit 1
}

mkdir -p "$BIN_DIR" "$PROFILE_DIR" "$OUTPUT_DIR"

cat >"$TMP_DIR/profile.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>UUID</key><string>12345678-1234-1234-1234-123456789ABC</string>
<key>Name</key><string>Fearless App Store</string>
</dict></plist>
PLIST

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
  cms)
    cat "$FAKE_PROFILE_PLIST"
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
[[ "$IOS_RELEASE_EXPECTED_PROFILE_UUID" == "12345678-1234-1234-1234-123456789ABC" ]]
[[ "$IOS_RELEASE_PROVISIONING_PROFILE_SPECIFIER" == "Fearless App Store" ]]
[[ -f "$IOS_RELEASE_PROFILE_DIRS/$IOS_RELEASE_EXPECTED_PROFILE_UUID.mobileprovision" ]]
# The Release archive's Google sign-in settings must reach the gate unchanged.
[[ "${GOOGLE_CLIENT_ID:-}" == "123456789-fixture.apps.googleusercontent.com" ]] || exit 74
[[ "${GOOGLE_URL_SCHEME:-}" == "com.googleusercontent.apps.123456789-fixture" ]] || exit 74
# The archive must never run while the decoded certificate is still on disk.
imported_certificate="$(awk '{ print $2 }' "$FAKE_IMPORT_ARGS")"
[[ -n "$imported_certificate" && ! -e "$imported_certificate" ]] || exit 73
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
  rm -rf "$PROFILE_DIR" "$OUTPUT_DIR" "$IMPORT_ARGS"
  mkdir -p "$PROFILE_DIR" "$OUTPUT_DIR"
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
  GOOGLE_CLIENT_ID="123456789-fixture.apps.googleusercontent.com" \
  GOOGLE_URL_SCHEME="com.googleusercontent.apps.123456789-fixture" \
  IOS_RELEASE_ROOT_DIR="$TMP_DIR" \
  IOS_RELEASE_GATE_BIN="$BIN_DIR/gate" \
  IOS_RELEASE_SECURITY_BIN="$BIN_DIR/security" \
  IOS_RELEASE_PLUTIL_BIN="/usr/bin/plutil" \
  IOS_RELEASE_BASE64_BIN="$BIN_DIR/base64" \
  IOS_RELEASE_OPENSSL_BIN="$BIN_DIR/openssl" \
  IOS_RELEASE_PROFILE_INSTALL_DIR="$PROFILE_DIR" \
  FAKE_SECURITY_LOG="$SECURITY_LOG" \
  FAKE_TOOL_LOG="$TOOL_LOG" \
  FAKE_IMPORT_ARGS="$IMPORT_ARGS" \
  FAKE_ORIGINAL_KEYCHAIN="$TMP_DIR/original.keychain-db" \
  FAKE_PROFILE_PLIST="$TMP_DIR/profile.plist" \
  FAKE_IMPORT_FAIL="${TEST_IMPORT_FAIL:-0}" \
  FAKE_DELETE_FAIL="${TEST_DELETE_FAIL:-0}" \
  FAKE_GATE_FAIL="${TEST_GATE_FAIL:-0}" \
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
  if find "$PROFILE_DIR" -mindepth 1 -print -quit | grep -q .; then
    fail "$1 left an installed provisioning profile"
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

TEST_SELF_TEST='' expect_failure "signing outside GitHub Actions without the self-test switch"
assert_no_tool_ran "signing outside GitHub Actions without the self-test switch"
TEST_CERTIFICATE_BASE64="$real_looking_certificate_base64" \
  expect_failure "self-test switch with real-looking signing material"
assert_no_tool_ran "self-test switch with real-looking signing material"

# Inside GitHub Actions every override points at a missing program here, the
# self-test switch is set, and the runner temporary directory is missing. The
# run must get past the tool check on the system tools and stop only at the
# temporary directory, without consulting any override.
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
  "HOME=$TMP_DIR/home"
  "RUNNER_TEMP=$TMP_DIR/missing-runner-temp"
)
for override_name in "${OVERRIDE_NAMES[@]}"; do
  github_actions_run+=("$override_name=$TMP_DIR/missing/$override_name")
done
if (export "${github_actions_run[@]}" && "$BOOTSTRAP") >"$OUTPUT_DIR/stdout" 2>"$OUTPUT_DIR/stderr"; then
  fail "GitHub Actions run without a runner temporary directory was accepted"
fi
assert_no_secret_leak "GitHub Actions run with tool overrides"
for override_name in "${OVERRIDE_NAMES[@]}"; do
  grep -Fq "ignoring $override_name inside GitHub Actions" "$OUTPUT_DIR/stderr" ||
    fail "GitHub Actions run did not report the ignored $override_name"
done
if grep -Fq 'command is unavailable' "$OUTPUT_DIR/stderr"; then
  fail "GitHub Actions run resolved a signing tool through an override"
fi
[[ ! -e "$TMP_DIR/home" ]] || fail "GitHub Actions run wrote outside its temporary directory"

echo "[release-signing-bootstrap-test] all behavioral fixtures passed"
