#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GATE="$ROOT_DIR/scripts/ci/run-release-signing-gate.sh"
ARCHIVE_BUILD="$ROOT_DIR/scripts/ci/build-unsigned-release-archive.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
FIXTURE="$TMP_DIR/fixture"
BIN_DIR="$TMP_DIR/bin"
STATE="$TMP_DIR/state"
OUTPUT="$TMP_DIR/output"
GATE_TMP="$TMP_DIR/gate-tmp"
TREES="$TMP_DIR/trees"
MAKE_TREE="$TMP_DIR/make-archive-tree.sh"
KEYCHAIN="$TMP_DIR/release-signing.keychain-db"
SECRET_SENTINEL="SUPER_SECRET_SIGNING_SENTINEL"

fail() {
  echo "[release-signing-gate-test][error] $*" >&2
  exit 1
}

mkdir -p "$FIXTURE/fearless" "$FIXTURE/scripts/ci" "$FIXTURE/fearless.xcworkspace" \
  "$FIXTURE/SourcePackages/checkouts" "$BIN_DIR" "$STATE" "$GATE_TMP" "$TREES"
cp "$ROOT_DIR/fearless/WalletConnect.entitlements" "$FIXTURE/fearless/WalletConnect.entitlements"
cp "$FIXTURE/fearless/WalletConnect.entitlements" "$TMP_DIR/release.entitlements"
git -C "$FIXTURE" init -q
git -C "$FIXTURE" -c user.name=fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false \
  commit -q --allow-empty -m fixture
FIXTURE_COMMIT="$(git -C "$FIXTURE" rev-parse HEAD)"
: >"$KEYCHAIN"

# The fixture certificate the fake keychain holds and the profile lists.
printf 'fearless-fixture-certificate' >"$TMP_DIR/certificate.der"
IDENTITY_SHA1="$(shasum -a 1 "$TMP_DIR/certificate.der" | awk '{ print toupper($1) }')"
CERTIFICATE_BASE64="$(base64 <"$TMP_DIR/certificate.der" | tr -d '\n')"
OTHER_CERTIFICATE_BASE64="$(printf 'another-team-certificate' | base64 | tr -d '\n')"

# The gate delegates UUID-bound symbol generation to a separately tested
# script. This fixture proves the handoff occurs on the signed archive.
cat >"$FIXTURE/scripts/ci/materialize-embedded-framework-dsyms.sh" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
[[ "$#" == 1 && "$1" == /*.xcarchive ]]
[[ -d "$1/Products/Applications/fearless.app" ]]
grep -Fxq 'SIGN fearless.app' "$FAKE_STATE/sign.log"
[[ -n "${FAKE_DSYM_CALLED:-}" ]]
: >"$FAKE_DSYM_CALLED"
SCRIPT

cat >"$MAKE_TREE" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
archive="$1"
commit="$2"
app="$archive/Products/Applications/fearless.app"
mkdir -p "$app/Frameworks/Alpha.framework/Frameworks/Nested.framework" \
  "$app/Kingfisher_Kingfisher.bundle" "$app/en.lproj" "$archive/dSYMs/fearless.app.dSYM/Contents"
write_bundle_info() {
  cat >"$1/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleExecutable</key><string>$3</string>
$4
</dict></plist>
PLIST
}
write_bundle_info "$app" jp.co.soramitsu.fearlesswallet fearless \
  "<key>FearlessGitCommit</key><string>$commit</string>"
write_bundle_info "$app/Frameworks/Alpha.framework" org.cocoapods.Alpha Alpha ''
write_bundle_info "$app/Frameworks/Alpha.framework/Frameworks/Nested.framework" org.cocoapods.Nested Nested ''
write_bundle_info "$app/Kingfisher_Kingfisher.bundle" org.cocoapods.Kingfisher.resources '' ''
cat >"$archive/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>Name</key><string>fearless</string></dict></plist>
PLIST
printf 'fixture executable\n' >"$app/fearless"
printf 'fixture framework\n' >"$app/Frameworks/Alpha.framework/Alpha"
printf 'fixture framework\n' >"$app/Frameworks/Alpha.framework/Frameworks/Nested.framework/Nested"
printf 'fixture library\n' >"$app/Frameworks/libswift_Concurrency.dylib"
chmod 755 "$app/fearless" "$app/Frameworks/Alpha.framework/Alpha" \
  "$app/Frameworks/Alpha.framework/Frameworks/Nested.framework/Nested" \
  "$app/Frameworks/libswift_Concurrency.dylib"
printf '%s\n' '<?xml version="1.0"?><plist version="1.0"><dict></dict></plist>' >"$app/PrivacyInfo.xcprivacy"
printf '"title" = "Fearless";\n' >"$app/en.lproj/Localizable.strings"
printf 'fixture dSYM\n' >"$archive/dSYMs/fearless.app.dSYM/Contents/Info.plist"
SCRIPT
chmod +x "$MAKE_TREE" "$FIXTURE/scripts/ci/materialize-embedded-framework-dsyms.sh"

cat >"$TMP_DIR/profile.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>UUID</key><string>12345678-1234-1234-1234-123456789ABC</string>
<key>Name</key><string>Fearless App Store</string>
<key>TeamIdentifier</key><array><string>YLWWUD25VZ</string></array>
<key>CreationDate</key><date>2026-07-26T11:50:14Z</date>
<key>ExpirationDate</key><date>2099-07-26T11:29:42Z</date>
<key>DeveloperCertificates</key><array>
<data>$OTHER_CERTIFICATE_BASE64</data>
<data>$CERTIFICATE_BASE64</data>
</array>
<key>Entitlements</key><dict>
<key>application-identifier</key><string>YLWWUD25VZ.jp.co.soramitsu.fearlesswallet</string>
<key>com.apple.developer.team-identifier</key><string>YLWWUD25VZ</string>
<key>com.apple.developer.associated-domains</key><string>*</string>
<key>com.apple.developer.icloud-container-identifiers</key><array>
<string>iCloud.jp.co.soramitsu.fearlesswallet</string>
</array>
<key>com.apple.developer.icloud-services</key><string>*</string>
<key>com.apple.security.application-groups</key><array>
<string>group.jp.co.soramitsu.fearlesswallet</string>
</array>
<key>keychain-access-groups</key><array><string>YLWWUD25VZ.*</string><string>com.apple.token</string></array>
<key>get-task-allow</key><false/>
<key>beta-reports-active</key><true/>
</dict></dict></plist>
PLIST

# The fake profile is its own decoded payload, so "cms -D" prints the file.
cat >"$BIN_DIR/security" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  find-identity)
    [[ "$*" == "find-identity -v -p codesigning $FAKE_KEYCHAIN" ]] || exit 64
    if [[ "${FAKE_IDENTITY_COUNT:-1}" -ge 1 ]]; then
      echo "  1) $FAKE_IDENTITY_SHA1 \"Apple Distribution: $SECRET_SENTINEL (YLWWUD25VZ)\""
    fi
    if [[ "${FAKE_IDENTITY_COUNT:-1}" -ge 2 ]]; then
      echo "  2) BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB \"iPhone Distribution: $SECRET_SENTINEL (YLWWUD25VZ)\""
    fi
    echo "     ${FAKE_IDENTITY_COUNT:-1} valid identities found"
    ;;
  cms)
    [[ "${2:-}" == "-D" && "${3:-}" == "-i" && -f "${4:-}" ]] || exit 64
    cat "$4"
    ;;
  *) exit 64 ;;
esac
SCRIPT

# The fake codesign keeps a log of what it signed. Signing anything inside an
# already-signed bundle breaks that bundle's seal, as real codesign does.
cat >"$BIN_DIR/codesign" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
mode="" identity="" keychain="" entitlements="" shown="" requirement="" timestamp="" preserve=""
force=0 der=0 deep=0 strict=0 xml=0 target=""
while (($#)); do
  case "$1" in
    --force) force=1 ;;
    --sign) shift; identity="$1"; mode="sign" ;;
    --keychain) shift; keychain="$1" ;;
    --timestamp=none) timestamp="none" ;;
    --preserve-metadata=*) preserve="${1#--preserve-metadata=}" ;;
    --entitlements)
      shift
      if [[ "$mode" == "display" ]]; then shown="$1"; else entitlements="$1"; fi
      ;;
    --generate-entitlement-der) der=1 ;;
    --verify) mode="verify" ;;
    --deep) deep=1 ;;
    --strict) strict=1 ;;
    -R) shift; requirement="$1" ;;
    -d) mode="display" ;;
    --xml) xml=1 ;;
    -*) exit 64 ;;
    *) target="$1" ;;
  esac
  shift
done
log="$FAKE_STATE/sign.log"
touch "$log"
relative="${target##*/Products/Applications/}"
case "$mode" in
  sign)
    [[ "$force" == 1 && "$identity" == "$FAKE_IDENTITY_SHA1" && "$keychain" == "$FAKE_KEYCHAIN" && "$timestamp" == none ]] || exit 65
    if [[ "${FAKE_CODESIGN_SIGN_FAIL:-0}" == "1" ]]; then
      echo "error: Signing Identity: Apple Distribution: $SECRET_SENTINEL (YLWWUD25VZ)" >&2
      echo "$FAKE_IDENTITY_SHA1: errSecInternalComponent \"Apple Distribution: $SECRET_SENTINEL (YLWWUD25VZ)\"" >&2
      exit 1
    fi
    if [[ "$relative" == "fearless.app" ]]; then
      [[ -n "$entitlements" && "$der" == 1 && -z "$preserve" ]] || exit 66
      # The profile must be in place before the seal is computed.
      [[ -f "$target/embedded.mobileprovision" ]] || exit 67
      cp "$entitlements" "$FAKE_STATE/app-entitlements.plist"
    else
      [[ -z "$entitlements" && "$der" == 0 && "$preserve" == "identifier" ]] || exit 68
    fi
    while IFS= read -r signed; do
      [[ "$relative" == "${signed#SIGN }"/* ]] && printf 'BROKEN %s\n' "${signed#SIGN }" >>"$log"
    done < <(grep '^SIGN ' "$log" || true)
    printf 'SIGN %s\n' "$relative" >>"$log"
    ;;
  verify)
    grep -Fxq "SIGN $relative" "$log" || exit 1
    if [[ -n "$requirement" ]]; then
      [[ "$requirement" == "=anchor apple generic and certificate leaf = H\"$FAKE_IDENTITY_SHA1\"" ]] || exit 3
      [[ "${FAKE_REQUIREMENT_FAIL:-0}" != "1" ]] || exit 3
      ! grep -Fxq "BROKEN $relative" "$log" || exit 1
    else
      [[ "$deep" == 1 && "$strict" == 1 && "$relative" == "fearless.app" ]] || exit 64
      [[ "${FAKE_CODESIGN_VERIFY_FAIL:-0}" != "1" ]] || exit 1
      ! grep -q '^BROKEN ' "$log" || exit 1
    fi
    ;;
  display)
    [[ "$shown" == "-" && "$xml" == 1 ]] || exit 64
    cat "${FAKE_SIGNED_ENTITLEMENTS_PLIST:-$FAKE_STATE/app-entitlements.plist}"
    ;;
  *) exit 64 ;;
esac
SCRIPT

cat >"$BIN_DIR/xcodebuild" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
archive_path=""
seen=" "
while (($#)); do
  if [[ "$1" == "-archivePath" ]]; then
    shift
    archive_path="$1"
  else
    seen+="$1 "
  fi
  shift
done
[[ -n "$archive_path" ]]
for required in " -configuration Release " " -destination generic/platform=iOS " \
  " -disableAutomaticPackageResolution " " CODE_SIGNING_ALLOWED=NO " " CODE_SIGNING_REQUIRED=NO " \
  " FEARLESS_GIT_COMMIT=$FAKE_COMMIT " " archive "; do
  [[ "$seen" == *"$required"* ]] || { echo "missing xcodebuild argument:$required" >&2; exit 70; }
done
[[ "$SOURCE_PACKAGES_DIR" == */SourcePackages && "$STRICT_REQUIRED_PATCHES" == 1 && "$ALLOW_DERIVEDDATA_FALLBACK" == 0 ]] || exit 71
# A Release archive's Inject Google Keys phase needs the sign-in settings
# unchanged from the workflow step.
[[ "${GOOGLE_CLIENT_ID:-}" == "123456789-fixture.apps.googleusercontent.com" &&
  "${GOOGLE_URL_SCHEME:-}" == "com.googleusercontent.apps.123456789-fixture" ]] || exit 72
if [[ "${FAKE_XCODEBUILD_FAIL:-0}" == "1" ]]; then
  echo "error: fixture compile failure" >&2
  echo "** ARCHIVE FAILED **" >&2
  exit 65
fi
"$FAKE_MAKE_TREE" "$archive_path" "$FAKE_COMMIT"
if [[ "${FAKE_XCODEBUILD_SIGNED:-0}" == "1" ]]; then
  mkdir -p "$archive_path/Products/Applications/fearless.app/_CodeSignature"
fi
SCRIPT
chmod +x "$BIN_DIR/security" "$BIN_DIR/codesign" "$BIN_DIR/xcodebuild"

pack_tree() {
  COPYFILE_DISABLE=1 tar -c -z --no-mac-metadata --no-xattrs --no-acls --no-fflags \
    -f "$2" -C "$1" fearless.xcarchive
}

# A fresh fixture archive tree for one case, packed by the caller.
new_tree() {
  local tree="$TREES/$1"
  rm -rf "$tree"
  mkdir -p "$tree"
  "$MAKE_TREE" "$tree/fearless.xcarchive" "$FIXTURE_COMMIT"
  printf '%s\n' "$tree"
}

VALID_TREE="$(new_tree valid)"
VALID_ARCHIVE="$TMP_DIR/valid.tar.gz"
pack_tree "$VALID_TREE" "$VALID_ARCHIVE"
VALID_APP="Products/Applications/fearless.app"

run_gate() {
  rm -rf "$OUTPUT" "$STATE"
  mkdir -p "$OUTPUT" "$STATE"
  local archive="${TEST_ARCHIVE:-$VALID_ARCHIVE}"
  local digest="${TEST_ARCHIVE_SHA256-}"
  if [[ -z "${TEST_ARCHIVE_SHA256+x}" ]]; then
    digest="$(shasum -a 256 "$archive" 2>/dev/null | awk '{ print $1 }' || true)"
  fi
  SECRET_SENTINEL="$SECRET_SENTINEL" \
  FAKE_STATE="$STATE" \
  FAKE_KEYCHAIN="$KEYCHAIN" \
  FAKE_IDENTITY_SHA1="$IDENTITY_SHA1" \
  FAKE_IDENTITY_COUNT="${FAKE_IDENTITY_COUNT:-1}" \
  FAKE_CODESIGN_SIGN_FAIL="${FAKE_CODESIGN_SIGN_FAIL:-0}" \
  FAKE_CODESIGN_VERIFY_FAIL="${FAKE_CODESIGN_VERIFY_FAIL:-0}" \
  FAKE_REQUIREMENT_FAIL="${FAKE_REQUIREMENT_FAIL:-0}" \
  FAKE_SIGNED_ENTITLEMENTS_PLIST="${FAKE_SIGNED_ENTITLEMENTS_PLIST:-}" \
  FAKE_DSYM_CALLED="$OUTPUT/dsym-called" \
  IOS_RELEASE_ROOT_DIR="$FIXTURE" \
  IOS_RELEASE_SECURITY_BIN="$BIN_DIR/security" \
  IOS_RELEASE_CODESIGN_BIN="$BIN_DIR/codesign" \
  IOS_RELEASE_SIGNING_REQUIRED="${TEST_SIGNING_REQUIRED:-0}" \
  IOS_RELEASE_SIGNING_KEYCHAIN="${TEST_KEYCHAIN-$KEYCHAIN}" \
  IOS_RELEASE_PROVISIONING_PROFILE="${TEST_PROFILE-$TMP_DIR/profile.plist}" \
  IOS_RELEASE_UNSIGNED_ARCHIVE="$archive" \
  IOS_RELEASE_UNSIGNED_ARCHIVE_SHA256="$digest" \
  IOS_RELEASE_EXPECTED_GIT_COMMIT="${TEST_EXPECTED_COMMIT-$FIXTURE_COMMIT}" \
  GITHUB_ACTIONS="${TEST_GITHUB_ACTIONS:-false}" \
  GITHUB_EVENT_NAME="${TEST_GITHUB_EVENT_NAME:-}" \
  GITHUB_REF="${TEST_GITHUB_REF:-}" \
  GITHUB_SHA="${TEST_GITHUB_SHA:-}" \
  TMPDIR="$GATE_TMP" \
    "$GATE" >"$OUTPUT/stdout" 2>"$OUTPUT/stderr"
}

assert_clean() {
  if grep -Fq "$SECRET_SENTINEL" "$OUTPUT/stdout" "$OUTPUT/stderr"; then
    fail "$1 leaked signing identity material"
  fi
  if grep -Fq "$IDENTITY_SHA1" "$OUTPUT/stdout" "$OUTPUT/stderr"; then
    fail "$1 printed the signing certificate digest"
  fi
  if find "$GATE_TMP" -mindepth 1 -print -quit | grep -q .; then
    fail "$1 left its temporary signing directory"
  fi
}

expect_failure() {
  local label="$1"
  if run_gate; then
    fail "$label was accepted"
  fi
  assert_clean "$label"
}

expect_success() {
  local label="$1"
  if ! run_gate; then
    sed -n '1,40p' "$OUTPUT/stderr" >&2
    fail "$label was rejected"
  fi
  assert_clean "$label"
}

plist_key_count() {
  plutil -convert json -o - "$1" | python3 -c 'import json, sys; print(len(json.load(sys.stdin)))'
}

expect_success "valid prebuilt Release archive"
# Kept for the signed-entitlement variants below.
cp "$STATE/app-entitlements.plist" "$TMP_DIR/signed.plist"
grep -Fq 'PASSED' "$OUTPUT/stdout" || fail "valid prebuilt Release archive did not report success"
[[ -f "$OUTPUT/dsym-called" ]] || fail "signed Release archive did not invoke dSYM materialization"
# Inside-out: every nested item before the bundle holding it, the app last.
sign_order="$(grep '^SIGN ' "$STATE/sign.log" | sed 's/^SIGN //')"
[[ "$(printf '%s\n' "$sign_order" | tail -n 1)" == "fearless.app" ]] || fail "the application was not signed last"
nested_position="$(printf '%s\n' "$sign_order" | grep -nFx 'fearless.app/Frameworks/Alpha.framework/Frameworks/Nested.framework' | cut -d: -f1)"
outer_position="$(printf '%s\n' "$sign_order" | grep -nFx 'fearless.app/Frameworks/Alpha.framework' | cut -d: -f1)"
[[ -n "$nested_position" && -n "$outer_position" && "$nested_position" -lt "$outer_position" ]] ||
  fail "nested frameworks were not signed before the framework holding them"
grep -Fxq 'fearless.app/Frameworks/libswift_Concurrency.dylib' <<<"$sign_order" ||
  fail "embedded dynamic libraries were not signed"
[[ "$(printf '%s\n' "$sign_order" | awk 'END { print NR }')" == "4" ]] ||
  fail "the gate signed something other than the app, its frameworks and its libraries"
! grep -q '^BROKEN ' "$STATE/sign.log" || fail "a signature was broken by signing in the wrong order"
signed_with="$STATE/app-entitlements.plist"
[[ "$(plist_key_count "$signed_with")" == "8" ]] || fail "the app was not signed with exactly the release entitlements"
[[ "$(plutil -extract application-identifier raw -o - "$signed_with")" == "YLWWUD25VZ.jp.co.soramitsu.fearlesswallet" &&
  "$(plutil -extract 'com\.apple\.developer\.team-identifier' raw -o - "$signed_with")" == "YLWWUD25VZ" &&
  "$(plutil -extract get-task-allow raw -o - "$signed_with")" == "false" &&
  "$(plutil -extract beta-reports-active raw -o - "$signed_with")" == "true" &&
  "$(plutil -extract 'com\.apple\.security\.application-groups.0' raw -o - "$signed_with")" == "group.jp.co.soramitsu.fearlesswallet" ]] ||
  fail "the app was not signed with the profile identity and the release capabilities"

TEST_GITHUB_ACTIONS=true TEST_GITHUB_EVENT_NAME=push TEST_SIGNING_REQUIRED=1 \
  TEST_GITHUB_REF=refs/heads/develop TEST_GITHUB_SHA="$FIXTURE_COMMIT" TEST_EXPECTED_COMMIT='' \
  expect_success "trusted release-branch push"

TEST_GITHUB_ACTIONS=true TEST_GITHUB_EVENT_NAME=push TEST_SIGNING_REQUIRED=1 \
  TEST_GITHUB_REF=refs/heads/develop TEST_GITHUB_SHA="$(printf '%040d' 0)" TEST_EXPECTED_COMMIT='' \
  expect_failure "archive built from a different commit than the run"
TEST_GITHUB_ACTIONS=true TEST_GITHUB_EVENT_NAME=push TEST_SIGNING_REQUIRED=1 \
  TEST_GITHUB_REF=refs/heads/develop TEST_GITHUB_SHA='' \
  expect_failure "trusted push without a commit to bind the archive to"
TEST_EXPECTED_COMMIT="$(printf '%040d' 1)" expect_failure "archive from another commit"

TEST_GITHUB_ACTIONS=true TEST_GITHUB_EVENT_NAME=pull_request \
  TEST_GITHUB_REF=refs/pull/1/merge expect_failure "pull-request signing attempt"
TEST_GITHUB_ACTIONS=true TEST_GITHUB_EVENT_NAME=push \
  TEST_GITHUB_REF=refs/heads/feature/untrusted expect_failure "non-release-branch signing attempt"
TEST_SIGNING_REQUIRED=invalid expect_failure "invalid signing-required policy"

TEST_KEYCHAIN='' TEST_PROFILE='' run_gate || fail "missing optional signing material did not skip cleanly"
grep -Fq 'SKIPPED' "$OUTPUT/stdout" || fail "missing optional signing material was not explicit"
[[ ! -e "$OUTPUT/dsym-called" && ! -s "$STATE/sign.log" ]] || fail "unsigned skip signed or materialized anything"
TEST_KEYCHAIN='' TEST_PROFILE='' TEST_SIGNING_REQUIRED=1 expect_failure "missing required signing material"
TEST_PROFILE='' expect_failure "identity without a provisioning profile"
FAKE_IDENTITY_COUNT=0 expect_failure "profile without a signing identity"
FAKE_IDENTITY_COUNT=2 expect_failure "two distribution identities in the signing keychain"
TEST_KEYCHAIN="$TMP_DIR/missing.keychain-db" expect_failure "missing signing keychain"

TEST_ARCHIVE_SHA256="$(printf '%064d' 0)" expect_failure "archive that does not match the recorded digest"
TEST_ARCHIVE_SHA256='' expect_failure "archive without a recorded digest"
TEST_ARCHIVE="$TMP_DIR/missing.tar.gz" expect_failure "missing unsigned archive"
[[ ! -s "$STATE/sign.log" ]] || fail "a rejected archive was signed"

# Archives the release-archive job must never be able to get signed.
expect_archive_failure() {
  local label="$1"
  local tree="$2"
  pack_tree "$tree" "$TMP_DIR/case.tar.gz"
  TEST_ARCHIVE="$TMP_DIR/case.tar.gz" expect_failure "$label"
  [[ ! -s "$STATE/sign.log" ]] || fail "$label was signed before it was rejected"
}

tree="$(new_tree symlink)"
ln -s /etc "$tree/fearless.xcarchive/$VALID_APP/Frameworks/escape"
expect_archive_failure "archive with a symbolic link" "$tree"

tree="$(new_tree hardlink)"
ln "$tree/fearless.xcarchive/$VALID_APP/fearless" "$tree/fearless.xcarchive/$VALID_APP/hardlinked"
expect_archive_failure "archive with a hard link" "$tree"

tree="$(new_tree extension)"
mkdir -p "$tree/fearless.xcarchive/$VALID_APP/PlugIns/Widget.appex"
expect_archive_failure "archive with an app extension" "$tree"

tree="$(new_tree plugins)"
mkdir -p "$tree/fearless.xcarchive/$VALID_APP/PlugIns"
printf 'plug-in\n' >"$tree/fearless.xcarchive/$VALID_APP/PlugIns/Loader.bundle"
expect_archive_failure "archive with a PlugIns directory" "$tree"

tree="$(new_tree nested-app)"
mkdir -p "$tree/fearless.xcarchive/$VALID_APP/Frameworks/Alpha.framework/Helper.app"
expect_archive_failure "archive with a nested application" "$tree"

tree="$(new_tree two-apps)"
cp -R "$tree/fearless.xcarchive/$VALID_APP" "$tree/fearless.xcarchive/Products/Applications/Other.app"
expect_archive_failure "archive with two applications" "$tree"

tree="$(new_tree wrong-bundle)"
plutil -replace CFBundleIdentifier -string 'com.attacker.wallet' "$tree/fearless.xcarchive/$VALID_APP/Info.plist"
expect_archive_failure "mismatched application bundle identifier" "$tree"

tree="$(new_tree no-privacy)"
rm "$tree/fearless.xcarchive/$VALID_APP/PrivacyInfo.xcprivacy"
expect_archive_failure "missing privacy manifest" "$tree"

tree="$(new_tree no-executable)"
rm "$tree/fearless.xcarchive/$VALID_APP/fearless"
expect_archive_failure "missing application executable" "$tree"

tree="$(new_tree extra-top-level)"
mkdir "$tree/extra"
COPYFILE_DISABLE=1 tar -c -z -f "$TMP_DIR/case.tar.gz" -C "$tree" fearless.xcarchive extra
TEST_ARCHIVE="$TMP_DIR/case.tar.gz" expect_failure "archive with more than the xcarchive"

python3 - "$TMP_DIR/traversal.tar" "$TMP_DIR/absolute.tar" <<'PYTHON'
import io
import sys
import tarfile

for path, name in zip(sys.argv[1:], ("fearless.xcarchive/../../escaped", "/tmp/fearless.xcarchive/escaped")):
    with tarfile.open(path, "w") as archive:
        data = b"escaped"
        entry = tarfile.TarInfo(name)
        entry.size = len(data)
        archive.addfile(entry, io.BytesIO(data))
PYTHON
TEST_ARCHIVE="$TMP_DIR/traversal.tar" expect_failure "archive entry that leaves the unpack directory"
TEST_ARCHIVE="$TMP_DIR/absolute.tar" expect_failure "archive entry with an absolute path"
[[ ! -e "$TMP_DIR/escaped" && ! -e /tmp/fearless.xcarchive/escaped ]] || fail "an archive entry escaped the unpack directory"

FAKE_CODESIGN_SIGN_FAIL=1 expect_failure "codesign failure"
FAKE_CODESIGN_VERIFY_FAIL=1 expect_failure "invalid application signature"
FAKE_REQUIREMENT_FAIL=1 expect_failure "signature not made with the release certificate"

restore_entitlements() {
  cp "$TMP_DIR/release.entitlements" "$FIXTURE/fearless/WalletConnect.entitlements"
}
plutil -insert 'keychain-access-groups' -xml '<array><string>group.com.walletconnect.sdk</string></array>' \
  "$FIXTURE/fearless/WalletConnect.entitlements"
expect_failure "release entitlements with an unreviewed keychain group"
restore_entitlements
plutil -insert 'com\.apple\.developer\.healthkit' -bool YES "$FIXTURE/fearless/WalletConnect.entitlements"
expect_failure "release entitlements with an unreviewed capability"
grep -Fq 'declares an unreviewed capability' "$OUTPUT/stderr" ||
  fail "an unreviewed capability was not refused before the identity keys were added"
restore_entitlements
plutil -replace 'com\.apple\.security\.application-groups.0' -string 'group.com.walletconnect.sdk' \
  "$FIXTURE/fearless/WalletConnect.entitlements"
expect_failure "release entitlements with another application group"
restore_entitlements
plutil -remove 'com\.apple\.developer\.associated-domains' "$FIXTURE/fearless/WalletConnect.entitlements"
expect_failure "release entitlements without the associated domains"
restore_entitlements
plutil -insert 'get-task-allow' -bool YES "$FIXTURE/fearless/WalletConnect.entitlements"
expect_failure "release entitlements that enable debugging"
restore_entitlements
expect_success "restored release entitlements"

signed_variant() {
  cp "$TMP_DIR/signed.plist" "$TMP_DIR/signed-$1.plist"
  printf '%s\n' "$TMP_DIR/signed-$1.plist"
}
variant="$(signed_variant bad-group)"
plutil -replace 'com\.apple\.security\.application-groups.0' -string 'group.com.walletconnect.sdk' "$variant"
FAKE_SIGNED_ENTITLEMENTS_PLIST="$variant" expect_failure "mismatched signed application group"
variant="$(signed_variant keychain)"
plutil -insert 'keychain-access-groups' -xml '<array><string>group.com.walletconnect.sdk</string></array>' "$variant"
FAKE_SIGNED_ENTITLEMENTS_PLIST="$variant" expect_failure "unreviewed signed keychain group"
variant="$(signed_variant task)"
plutil -replace 'get-task-allow' -bool YES "$variant"
FAKE_SIGNED_ENTITLEMENTS_PLIST="$variant" expect_failure "signed/profile get-task-allow mismatch"
variant="$(signed_variant no-beta)"
plutil -replace 'beta-reports-active' -bool NO "$variant"
FAKE_SIGNED_ENTITLEMENTS_PLIST="$variant" expect_failure "signed archive without beta reporting"
variant="$(signed_variant extra-domain)"
plutil -insert 'com\.apple\.developer\.associated-domains.2' -string 'applinks:attacker.example' "$variant"
FAKE_SIGNED_ENTITLEMENTS_PLIST="$variant" expect_failure "wildcard profile with an unreviewed signed associated domain"
variant="$(signed_variant extra-icloud-service)"
plutil -insert 'com\.apple\.developer\.icloud-services.1' -string 'CloudDocuments' "$variant"
FAKE_SIGNED_ENTITLEMENTS_PLIST="$variant" expect_failure "wildcard profile with an unreviewed signed iCloud service"
variant="$(signed_variant extra-key)"
plutil -insert 'com\.apple\.developer\.healthkit' -bool YES "$variant"
FAKE_SIGNED_ENTITLEMENTS_PLIST="$variant" expect_failure "signed entitlement outside the release contract"

profile_variant() {
  cp "$TMP_DIR/profile.plist" "$TMP_DIR/profile-$1.plist"
  printf '%s\n' "$TMP_DIR/profile-$1.plist"
}
variant="$(profile_variant exact-authorizations)"
plutil -replace 'Entitlements.com\.apple\.developer\.associated-domains' \
  -xml '<array><string>applinks:fearlesswallet.io</string><string>webcredentials:fearlesswallet.io</string></array>' "$variant"
plutil -replace 'Entitlements.com\.apple\.developer\.icloud-services' -xml '<array><string>CloudKit</string></array>' "$variant"
TEST_PROFILE="$variant" expect_success "exact-array profile authorizations"
variant="$(profile_variant array-wildcards)"
plutil -replace 'Entitlements.com\.apple\.developer\.associated-domains' -xml '<array><string>*</string></array>' "$variant"
plutil -replace 'Entitlements.com\.apple\.developer\.icloud-services' -xml '<array><string>*</string></array>' "$variant"
TEST_PROFILE="$variant" expect_success "array wildcard profile authorizations"

variant="$(profile_variant development)"
plutil -replace 'Entitlements.get-task-allow' -bool YES "$variant"
TEST_PROFILE="$variant" expect_failure "development provisioning profile"
variant="$(profile_variant adhoc)"
plutil -insert 'ProvisionedDevices' -xml '<array><string>00000000-0000000000000000</string></array>' "$variant"
TEST_PROFILE="$variant" expect_failure "ad-hoc provisioning profile"
variant="$(profile_variant enterprise)"
plutil -insert 'ProvisionsAllDevices' -bool YES "$variant"
TEST_PROFILE="$variant" expect_failure "enterprise provisioning profile"
variant="$(profile_variant no-beta)"
plutil -replace 'Entitlements.beta-reports-active' -bool NO "$variant"
TEST_PROFILE="$variant" expect_failure "profile without beta reporting"
variant="$(profile_variant bad-domain)"
plutil -replace 'Entitlements.com\.apple\.developer\.associated-domains' \
  -xml '<array><string>webcredentials:fearlesswallet.io</string></array>' "$variant"
TEST_PROFILE="$variant" expect_failure "profile missing the application-link domain"
variant="$(profile_variant near-wildcard-domain)"
plutil -replace 'Entitlements.com\.apple\.developer\.associated-domains' -string '*evil' "$variant"
TEST_PROFILE="$variant" expect_failure "profile with malformed associated-domain wildcard"
variant="$(profile_variant bad-icloud-service)"
plutil -replace 'Entitlements.com\.apple\.developer\.icloud-services' -xml '<array><string>CloudDocuments</string></array>' "$variant"
TEST_PROFILE="$variant" expect_failure "profile missing CloudKit authorization"
variant="$(profile_variant near-wildcard-service)"
plutil -replace 'Entitlements.com\.apple\.developer\.icloud-services' -string '*evil' "$variant"
TEST_PROFILE="$variant" expect_failure "profile with malformed iCloud-service wildcard"
variant="$(profile_variant bad-container)"
plutil -replace 'Entitlements.com\.apple\.developer\.icloud-container-identifiers' \
  -xml '<array><string>iCloud.jp.co.soramitsu.fearless</string></array>' "$variant"
TEST_PROFILE="$variant" expect_failure "profile with stale CloudKit container"
variant="$(profile_variant other-team)"
plutil -replace 'TeamIdentifier.0' -string 'AAAAAAAAAA' "$variant"
TEST_PROFILE="$variant" expect_failure "profile issued to another team"
variant="$(profile_variant expired)"
plutil -replace 'ExpirationDate' -date '2026-01-01T00:00:00Z' "$variant"
TEST_PROFILE="$variant" expect_failure "expired provisioning profile"
variant="$(profile_variant without-certificate)"
plutil -remove 'DeveloperCertificates.1' "$variant"
TEST_PROFILE="$variant" expect_failure "profile that does not list the signing certificate"
[[ ! -s "$STATE/sign.log" ]] || fail "an unusable profile let the gate sign"

# The release-archive job's script produces exactly what the gate accepts.
run_archive_build() {
  rm -rf "$TMP_DIR/archive-output" "$TMP_DIR/github-output" "$OUTPUT"
  mkdir -p "$OUTPUT"
  : >"$TMP_DIR/github-output"
  FAKE_MAKE_TREE="$MAKE_TREE" \
  FAKE_COMMIT="$FIXTURE_COMMIT" \
  FAKE_XCODEBUILD_FAIL="${FAKE_XCODEBUILD_FAIL:-0}" \
  FAKE_XCODEBUILD_SIGNED="${FAKE_XCODEBUILD_SIGNED:-0}" \
  GOOGLE_CLIENT_ID="123456789-fixture.apps.googleusercontent.com" \
  GOOGLE_URL_SCHEME="com.googleusercontent.apps.123456789-fixture" \
  IOS_RELEASE_ROOT_DIR="$FIXTURE" \
  IOS_RELEASE_XCODEBUILD_BIN="$BIN_DIR/xcodebuild" \
  GITHUB_ACTIONS="${TEST_GITHUB_ACTIONS:-false}" \
  GITHUB_SHA="${TEST_GITHUB_SHA:-}" \
  GITHUB_OUTPUT="$TMP_DIR/github-output" \
  RUNNER_TEMP="$GATE_TMP" \
    "$ARCHIVE_BUILD" --output-dir "${TEST_OUTPUT_DIR:-$TMP_DIR/archive-output}" \
    >"$OUTPUT/stdout" 2>"$OUTPUT/stderr"
}

TEST_GITHUB_ACTIONS=true TEST_GITHUB_SHA="$FIXTURE_COMMIT" run_archive_build || {
  sed -n '1,40p' "$OUTPUT/stderr" >&2
  fail "the unsigned Release archive build was rejected"
}
built_archive="$TMP_DIR/archive-output/unsigned-release-archive.tar.gz"
recorded_sha256="$(sed -n 's/^sha256=//p' "$TMP_DIR/github-output")"
[[ "$recorded_sha256" =~ ^[0-9a-f]{64}$ && "$recorded_sha256" == "$(shasum -a 256 "$built_archive" | awk '{ print $1 }')" ]] ||
  fail "the unsigned Release archive build did not publish the digest of what it packed"
if tar -t -v -f "$built_archive" | grep -Eq '(^|/)\._'; then
  fail "the unsigned Release archive was packed with AppleDouble metadata"
fi
[[ ! -e "$TMP_DIR/archive-output/fearless.xcarchive" ]] || fail "the unsigned archive build left the archive unpacked"
if find "$GATE_TMP" -mindepth 1 -print -quit | grep -q .; then
  fail "the unsigned archive build left its working directory"
fi
TEST_ARCHIVE="$built_archive" TEST_ARCHIVE_SHA256="$recorded_sha256" \
  TEST_GITHUB_ACTIONS=true TEST_GITHUB_EVENT_NAME=push TEST_SIGNING_REQUIRED=1 \
  TEST_GITHUB_REF=refs/heads/master TEST_GITHUB_SHA="$FIXTURE_COMMIT" TEST_EXPECTED_COMMIT='' \
  expect_success "archive from the release-archive build"

expect_archive_build_failure() {
  local label="$1"
  if run_archive_build; then
    fail "$label was accepted"
  fi
  [[ ! -s "$TMP_DIR/github-output" ]] || fail "$label published a digest"
}
FAKE_XCODEBUILD_FAIL=1 expect_archive_build_failure "failing Release archive"
grep -Fq 'ARCHIVE FAILED' "$OUTPUT/stderr" || fail "a failing Release archive did not show its errors"
FAKE_XCODEBUILD_SIGNED=1 expect_archive_build_failure "archive the build job signed"
TEST_GITHUB_ACTIONS=true TEST_GITHUB_SHA="$(printf '%040d' 0)" \
  expect_archive_build_failure "checkout of another commit than the run"
mkdir -p "$TMP_DIR/existing-output"
TEST_OUTPUT_DIR="$TMP_DIR/existing-output" expect_archive_build_failure "archive into an existing directory"
mv "$FIXTURE/SourcePackages" "$FIXTURE/SourcePackages.unresolved"
expect_archive_build_failure "archive without resolved Swift packages"
mv "$FIXTURE/SourcePackages.unresolved" "$FIXTURE/SourcePackages"

echo "[release-signing-gate-test] all behavioral fixtures passed"
