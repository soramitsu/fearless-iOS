#!/usr/bin/env bash
set -euo pipefail

# Signs the unsigned Release archive that the release-archive job built, then
# checks the result against the production signing contract. Only Apple's
# tools and this repository's scripts run here: nothing builds, resolves or
# runs dependency code while the signing identity is available.

PREFIX="[release-signing-gate]"
ROOT_DIR="${IOS_RELEASE_ROOT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
EXPECTED_TEAM_ID="YLWWUD25VZ"
EXPECTED_BUNDLE_ID="jp.co.soramitsu.fearlesswallet"
EXPECTED_APPLICATION_ID="$EXPECTED_TEAM_ID.$EXPECTED_BUNDLE_ID"
EXPECTED_ICLOUD_CONTAINER="iCloud.$EXPECTED_BUNDLE_ID"
EXPECTED_APP_GROUP="group.$EXPECTED_BUNDLE_ID"
RELEASE_ENTITLEMENTS_FILE="$ROOT_DIR/fearless/WalletConnect.entitlements"
SECURITY_BIN="${IOS_RELEASE_SECURITY_BIN:-/usr/bin/security}"
CODESIGN_BIN="${IOS_RELEASE_CODESIGN_BIN:-/usr/bin/codesign}"
PLUTIL_BIN="${IOS_RELEASE_PLUTIL_BIN:-/usr/bin/plutil}"
SIGNING_REQUIRED="${IOS_RELEASE_SIGNING_REQUIRED:-0}"
SIGNING_KEYCHAIN="${IOS_RELEASE_SIGNING_KEYCHAIN:-}"
PROVISIONING_PROFILE="${IOS_RELEASE_PROVISIONING_PROFILE:-}"
UNSIGNED_ARCHIVE="${IOS_RELEASE_UNSIGNED_ARCHIVE:-}"
UNSIGNED_ARCHIVE_SHA256="${IOS_RELEASE_UNSIGNED_ARCHIVE_SHA256:-}"
EXPECTED_GIT_COMMIT="${IOS_RELEASE_EXPECTED_GIT_COMMIT:-}"

fail() {
  echo "$PREFIX ERROR: $*" >&2
  exit 1
}

normalize_boolean() {
  case "$1" in
    1|true) printf '1\n' ;;
    0|false|'') printf '0\n' ;;
    *) fail "IOS_RELEASE_SIGNING_REQUIRED must be exactly 0, false, 1, or true." ;;
  esac
}

SIGNING_REQUIRED="$(normalize_boolean "$SIGNING_REQUIRED")"

if [[ "${GITHUB_ACTIONS:-false}" == "true" ]]; then
  [[ "${GITHUB_EVENT_NAME:-}" == "push" ]] || fail \
    "The real signing gate refuses to access signing material outside a trusted push."
  case "${GITHUB_REF:-}" in
    refs/heads/develop|refs/heads/master) ;;
    *) fail "The real signing gate refuses to access signing material outside a release branch." ;;
  esac
  [[ "$SIGNING_REQUIRED" == "1" ]] || fail \
    "Trusted release CI must require signing material; IOS_RELEASE_SIGNING_REQUIRED must be 1."
  # The archive must come from the commit this run checked out.
  EXPECTED_GIT_COMMIT="${GITHUB_SHA:-}"
  [[ "$EXPECTED_GIT_COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail \
    "Trusted release CI must bind the archive to the commit of this run."
fi

for command_path in "$SECURITY_BIN" "$CODESIGN_BIN" "$PLUTIL_BIN" /usr/bin/tar /usr/bin/shasum /usr/bin/base64 /usr/bin/cmp; do
  [[ -x "$command_path" ]] || fail "A required Apple signing tool is unavailable."
done

temporary_root="$(mktemp -d "${TMPDIR:-/tmp}/fearless-release-signing.XXXXXX")"
chmod 700 "$temporary_root"
cleanup() {
  rm -rf "$temporary_root"
}
trap cleanup EXIT INT TERM

plist_type() {
  local file="$1"
  local key_path="$2"
  "$PLUTIL_BIN" -type "$key_path" "$file" 2>/dev/null
}

plist_value() {
  local file="$1"
  local key_path="$2"
  "$PLUTIL_BIN" -extract "$key_path" raw -o - "$file" 2>/dev/null
}

plist_array_contains() {
  local file="$1"
  local key_path="$2"
  local expected="$3"
  local count index value

  [[ "$(plist_type "$file" "$key_path" || true)" == "array" ]] || return 1
  count="$(plist_value "$file" "$key_path" || true)"
  [[ "$count" =~ ^[0-9]+$ ]] || return 1
  index=0
  while ((index < count)); do
    value="$(plist_value "$file" "$key_path.$index" || true)"
    [[ "$value" == "$expected" ]] && return 0
    index=$((index + 1))
  done
  return 1
}

plist_array_is_exact_set() {
  local file="$1"
  local key_path="$2"
  local expected_count="$3"
  shift 3
  local count expected

  [[ "$(plist_type "$file" "$key_path" || true)" == "array" ]] || return 1
  count="$(plist_value "$file" "$key_path" || true)"
  [[ "$count" == "$expected_count" ]] || return 1
  for expected in "$@"; do
    plist_array_contains "$file" "$key_path" "$expected" || return 1
  done
}

# True when the dictionary holds exactly the given keys: with them removed, it
# must convert to the same XML as an empty dictionary.
empty_dictionary="$temporary_root/empty.plist"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0"><dict/></plist>' >"$empty_dictionary"
plist_has_only_keys() {
  local file="$1"
  shift
  local remainder="$temporary_root/remaining-keys.plist"
  local key matched=1

  cp "$file" "$remainder" || return 1
  for key in "$@"; do
    "$PLUTIL_BIN" -remove "$key" "$remainder" >/dev/null 2>&1 || matched=0
  done
  if ((matched == 1)) &&
    [[ "$("$PLUTIL_BIN" -convert xml1 -o - "$remainder" 2>/dev/null || true)" == \
      "$("$PLUTIL_BIN" -convert xml1 -o - "$empty_dictionary" 2>/dev/null || true)" ]]; then
    matched=1
  else
    matched=0
  fi
  rm -f "$remainder"
  ((matched == 1))
}

profile_supports_value() {
  local profile="$1"
  local key_path="$2"
  local expected="$3"
  local value_type value

  value_type="$(plist_type "$profile" "$key_path" || true)"
  case "$value_type" in
    string)
      value="$(plist_value "$profile" "$key_path" || true)"
      [[ "$value" == "*" || "$value" == "$expected" ]]
      ;;
    array)
      plist_array_contains "$profile" "$key_path" "$expected" ||
        plist_array_contains "$profile" "$key_path" "*"
      ;;
    *) return 1 ;;
  esac
}

profile_matches_release_contract() {
  local profile="$1"
  [[ "$(plist_value "$profile" 'Entitlements.application-identifier' || true)" == \
      "$EXPECTED_APPLICATION_ID" ]] || return 1
  [[ "$(plist_value "$profile" 'Entitlements.com\.apple\.developer\.team-identifier' || true)" == \
      "$EXPECTED_TEAM_ID" ]] || return 1
  plist_array_is_exact_set "$profile" 'TeamIdentifier' 1 "$EXPECTED_TEAM_ID" || return 1
  plist_array_is_exact_set \
    "$profile" \
    'Entitlements.com\.apple\.developer\.icloud-container-identifiers' \
    1 \
    "$EXPECTED_ICLOUD_CONTAINER" || return 1
  plist_array_is_exact_set \
    "$profile" \
    'Entitlements.com\.apple\.security\.application-groups' \
    1 \
    "$EXPECTED_APP_GROUP" || return 1
  profile_supports_value \
    "$profile" \
    'Entitlements.com\.apple\.developer\.associated-domains' \
    'applinks:fearlesswallet.io' || return 1
  profile_supports_value \
    "$profile" \
    'Entitlements.com\.apple\.developer\.associated-domains' \
    'webcredentials:fearlesswallet.io' || return 1
  profile_supports_value \
    "$profile" \
    'Entitlements.com\.apple\.developer\.icloud-services' \
    'CloudKit' || return 1
  [[ "$(plist_value "$profile" 'Entitlements.get-task-allow' || true)" == "false" ]] || return 1
  [[ "$(plist_value "$profile" 'Entitlements.beta-reports-active' || true)" == "true" ]] || return 1
  ! plist_type "$profile" 'ProvisionedDevices' >/dev/null 2>&1 || return 1
  [[ "$(plist_value "$profile" 'ProvisionsAllDevices' || true)" != "true" ]] || return 1
}

# The exact entitlements Xcode signs a Release archive with: the project's
# release capabilities plus the identity keys taken from the App Store profile.
entitlements_match_release_contract() {
  local entitlements="$1"
  plist_has_only_keys \
    "$entitlements" \
    'application-identifier' \
    'com\.apple\.developer\.team-identifier' \
    'get-task-allow' \
    'beta-reports-active' \
    'com\.apple\.developer\.associated-domains' \
    'com\.apple\.developer\.icloud-container-identifiers' \
    'com\.apple\.developer\.icloud-services' \
    'com\.apple\.security\.application-groups' || return 1
  [[ "$(plist_value "$entitlements" 'application-identifier' || true)" == "$EXPECTED_APPLICATION_ID" ]] || return 1
  [[ "$(plist_value "$entitlements" 'com\.apple\.developer\.team-identifier' || true)" == "$EXPECTED_TEAM_ID" ]] || return 1
  [[ "$(plist_value "$entitlements" 'beta-reports-active' || true)" == "true" ]] || return 1
  [[ "$(plist_value "$entitlements" 'get-task-allow' || true)" == "false" ]] || return 1
  plist_array_is_exact_set \
    "$entitlements" \
    'com\.apple\.developer\.associated-domains' \
    2 \
    'applinks:fearlesswallet.io' \
    'webcredentials:fearlesswallet.io' || return 1
  plist_array_is_exact_set \
    "$entitlements" \
    'com\.apple\.developer\.icloud-container-identifiers' \
    1 \
    "$EXPECTED_ICLOUD_CONTAINER" || return 1
  plist_array_is_exact_set \
    "$entitlements" \
    'com\.apple\.developer\.icloud-services' \
    1 \
    'CloudKit' || return 1
  plist_array_is_exact_set \
    "$entitlements" \
    'com\.apple\.security\.application-groups' \
    1 \
    "$EXPECTED_APP_GROUP" || return 1
  ! plist_type "$entitlements" 'keychain-access-groups' >/dev/null 2>&1 || return 1
}

identity_count=0
identity_sha1=""
if [[ -n "$SIGNING_KEYCHAIN" ]]; then
  [[ -f "$SIGNING_KEYCHAIN" && ! -L "$SIGNING_KEYCHAIN" ]] || fail "The signing keychain is unavailable."
  identity_output="$("$SECURITY_BIN" find-identity -v -p codesigning "$SIGNING_KEYCHAIN" 2>/dev/null || true)"
  identity_hashes="$(printf '%s\n' "$identity_output" | awk -v team="$EXPECTED_TEAM_ID" '
    /^[[:space:]]*[0-9]+\)[[:space:]]+[0-9A-Fa-f]{40}[[:space:]]+/ &&
      ($0 ~ /"Apple Distribution:/ || $0 ~ /"iPhone Distribution:/) &&
      index($0, "(" team ")\"") { print toupper($2) }
  ' | LC_ALL=C sort -u)"
  unset identity_output
  identity_count="$(printf '%s' "$identity_hashes" | awk 'NF { count += 1 } END { print count + 0 }')"
  identity_sha1="$identity_hashes"
fi
profile_count=0
if [[ -n "$PROVISIONING_PROFILE" ]]; then
  [[ -f "$PROVISIONING_PROFILE" && ! -L "$PROVISIONING_PROFILE" ]] || fail "The provisioning profile is unavailable."
  profile_count=1
fi

if ((identity_count == 0 && profile_count == 0)); then
  if [[ "$SIGNING_REQUIRED" == "1" ]]; then
    fail "Signed Release validation is required, but no code-signing identity or provisioning profile was supplied."
  fi
  echo "$PREFIX SKIPPED: no code-signing identity or provisioning profile was supplied."
  exit 0
fi
if ((identity_count == 0 || profile_count == 0)); then
  fail "Signing material is only partially configured; both a code-signing identity and a provisioning profile are required."
fi
((identity_count == 1)) || fail "The signing keychain must hold exactly one distribution identity for the team."
[[ "$identity_sha1" =~ ^[0-9A-F]{40}$ ]] || fail "The signing identity hash is malformed."

# The archive was built by a job that runs dependency code; accept exactly the
# file that job recorded, and unpack nothing but plain files and directories.
[[ -n "$UNSIGNED_ARCHIVE" && -f "$UNSIGNED_ARCHIVE" && ! -L "$UNSIGNED_ARCHIVE" ]] || fail \
  "The unsigned Release archive is unavailable."
[[ "$UNSIGNED_ARCHIVE_SHA256" =~ ^[0-9a-f]{64}$ ]] || fail \
  "The unsigned Release archive digest is missing or malformed."
actual_archive_sha256="$(/usr/bin/shasum -a 256 "$UNSIGNED_ARCHIVE" | awk '{ print $1 }' || true)"
[[ "$actual_archive_sha256" == "$UNSIGNED_ARCHIVE_SHA256" ]] || fail \
  "The unsigned Release archive does not match the digest its build recorded."

unpack_root="$temporary_root/unpacked"
mkdir "$unpack_root"
# Without -P, tar refuses ".." and writes through symlinks, and strips leading
# slashes; ownership, special permission bits, extended attributes, ACLs and
# flags are not restored.
/usr/bin/tar -x --no-same-owner --no-same-permissions --no-xattrs --no-acls --no-fflags --no-mac-metadata \
  -f "$UNSIGNED_ARCHIVE" -C "$unpack_root" >/dev/null 2>&1 || fail \
  "The unsigned Release archive could not be unpacked safely."
top_level_count="$(find "$unpack_root" -mindepth 1 -maxdepth 1 | awk 'END { print NR }')"
archive_path="$unpack_root/fearless.xcarchive"
[[ "$top_level_count" == "1" && -d "$archive_path" && ! -L "$archive_path" ]] || fail \
  "The unsigned Release archive must contain exactly fearless.xcarchive."
unsafe_entry="$(find "$archive_path" \( -type l -o \( ! -type f ! -type d \) -o \( -type f -links +1 \) \
  -o -perm -4000 -o -perm -2000 -o -perm -1000 \) -print -quit)"
[[ -z "$unsafe_entry" ]] || fail \
  "The unsigned Release archive contains a link, a special file, or a special permission bit."
chmod -R u+w "$archive_path"

applications_dir="$archive_path/Products/Applications"
[[ -d "$applications_dir" && ! -L "$applications_dir" ]] || fail "The Release archive contains no Applications directory."
app_path=""
app_count=0
while IFS= read -r -d '' candidate_app; do
  app_path="$candidate_app"
  app_count=$((app_count + 1))
done < <(find "$applications_dir" -mindepth 1 -maxdepth 1 -type d -name '*.app' -print0)
[[ "$app_count" == "1" && -n "$app_path" ]] || fail \
  "The Release archive must contain exactly one application product."

[[ "$(plist_value "$app_path/Info.plist" 'CFBundleIdentifier' || true)" == "$EXPECTED_BUNDLE_ID" ]] || fail \
  "The archived application bundle identifier does not match the production contract."
if [[ -n "$EXPECTED_GIT_COMMIT" ]]; then
  [[ "$(plist_value "$app_path/Info.plist" 'FearlessGitCommit' || true)" == "$EXPECTED_GIT_COMMIT" ]] || fail \
    "The archived application was not built from the commit this job checked out."
fi
executable_name="$(plist_value "$app_path/Info.plist" 'CFBundleExecutable' || true)"
[[ "$executable_name" =~ ^[A-Za-z0-9._-]+$ && -f "$app_path/$executable_name" ]] || fail \
  "The archived application executable is missing or unsafe."
[[ -f "$app_path/PrivacyInfo.xcprivacy" ]] || fail \
  "The archived application does not contain PrivacyInfo.xcprivacy."
# Extensions and nested apps need App IDs and profiles of their own, which the
# release contract does not provide.
for nested_bundle_dir in PlugIns Extensions Watch AppClips SystemExtensions; do
  [[ ! -e "$app_path/$nested_bundle_dir" ]] || fail \
    "The archived application contains $nested_bundle_dir, which the release signing contract does not cover."
done
nested_bundle="$(find "$app_path" -mindepth 1 \( -name '*.appex' -o -name '*.app' \) -print -quit)"
[[ -z "$nested_bundle" ]] || fail \
  "The archived application contains an extension or nested app that the release signing contract does not cover."

profile_plist="$temporary_root/profile.plist"
: >"$profile_plist"
chmod 600 "$profile_plist"
"$SECURITY_BIN" cms -D -i "$PROVISIONING_PROFILE" >"$profile_plist" 2>/dev/null || fail \
  "The provisioning profile could not be decoded."
profile_matches_release_contract "$profile_plist" || fail \
  "The provisioning profile does not authorize the production entitlement contract."
[[ "$(plist_type "$profile_plist" 'ExpirationDate' || true)" == "date" ]] || fail \
  "The provisioning profile has no expiration date."
profile_expiration="$(plist_value "$profile_plist" 'ExpirationDate' || true)"
[[ "$profile_expiration" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ &&
  "$profile_expiration" > "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" ]] || fail \
  "The provisioning profile has expired."
# xcodebuild refuses a profile that does not list the signing certificate;
# codesign does not, so the gate checks it.
developer_certificate_count="$(plist_value "$profile_plist" 'DeveloperCertificates' || true)"
[[ "$(plist_type "$profile_plist" 'DeveloperCertificates' || true)" == "array" &&
  "$developer_certificate_count" =~ ^[0-9]+$ && "$developer_certificate_count" -le 100 ]] || fail \
  "The provisioning profile lists no developer certificates."
profile_lists_identity=0
certificate_index=0
while ((certificate_index < developer_certificate_count)); do
  if [[ "$(plist_type "$profile_plist" "DeveloperCertificates.$certificate_index" || true)" == "data" ]]; then
    certificate_sha1="$(plist_value "$profile_plist" "DeveloperCertificates.$certificate_index" |
      /usr/bin/base64 -D 2>/dev/null | /usr/bin/shasum -a 1 | awk '{ print toupper($1) }' || true)"
    [[ "$certificate_sha1" == "$identity_sha1" ]] && profile_lists_identity=1
  fi
  certificate_index=$((certificate_index + 1))
done
((profile_lists_identity == 1)) || fail \
  "The provisioning profile does not list the signing certificate."

# The project's Release entitlements must declare exactly the reviewed
# capabilities; the identity keys come from the App Store profile, as Xcode
# adds them when it signs a Release archive.
[[ -f "$RELEASE_ENTITLEMENTS_FILE" && ! -L "$RELEASE_ENTITLEMENTS_FILE" ]] || fail \
  "The release entitlements file is unavailable."
release_entitlements="$temporary_root/release.entitlements"
"$PLUTIL_BIN" -convert xml1 -o "$release_entitlements" "$RELEASE_ENTITLEMENTS_FILE" >/dev/null 2>&1 || fail \
  "The release entitlements file is not a property list."
plist_has_only_keys \
  "$release_entitlements" \
  'com\.apple\.developer\.associated-domains' \
  'com\.apple\.developer\.icloud-container-identifiers' \
  'com\.apple\.developer\.icloud-services' \
  'com\.apple\.security\.application-groups' || fail \
  "The release entitlements file declares an unreviewed capability."
"$PLUTIL_BIN" -insert 'application-identifier' -string "$EXPECTED_APPLICATION_ID" "$release_entitlements" &&
  "$PLUTIL_BIN" -insert 'com\.apple\.developer\.team-identifier' -string "$EXPECTED_TEAM_ID" "$release_entitlements" &&
  "$PLUTIL_BIN" -insert 'get-task-allow' -bool NO "$release_entitlements" &&
  "$PLUTIL_BIN" -insert 'beta-reports-active' -bool YES "$release_entitlements" || fail \
  "The release entitlements could not be completed."
entitlements_match_release_contract "$release_entitlements" || fail \
  "The release entitlements do not match the production contract."

sign_log="$temporary_root/codesign.log"
: >"$sign_log"
chmod 600 "$sign_log"
signing_failed() {
  echo "$PREFIX ERROR: signing the $1 failed. Sanitized diagnostics:" >&2
  sed -E \
    -e 's/[0-9A-Fa-f]{40,64}/[REDACTED_DIGEST]/g' \
    -e 's/(Signing Identity:).*/\1 [REDACTED]/' \
    -e 's/(Provisioning Profile:).*/\1 [REDACTED]/' \
    -e 's/(Certificate:).*/\1 [REDACTED]/' \
    -e 's/"(Apple|iPhone) Distribution:[^"]*"/"[REDACTED_IDENTITY]"/g' \
    "$sign_log" |
    tail -n 20 >&2 || true
  exit 1
}

# Inside-out: find -depth lists everything inside a bundle before the bundle,
# and the application is signed last.
nested_code=()
while IFS= read -r -d '' code_path; do
  nested_code+=("$code_path")
done < <(find "$app_path" -mindepth 1 -depth \( \( -type d -name '*.framework' \) -o \( -type f -name '*.dylib' \) \) -print0)
for code_path in ${nested_code[@]+"${nested_code[@]}"}; do
  "$CODESIGN_BIN" --force --sign "$identity_sha1" --keychain "$SIGNING_KEYCHAIN" \
    --timestamp=none --preserve-metadata=identifier \
    "$code_path" >>"$sign_log" 2>&1 || signing_failed "embedded code"
done
if [[ -e "$app_path/embedded.mobileprovision" || -L "$app_path/embedded.mobileprovision" ]]; then
  [[ -f "$app_path/embedded.mobileprovision" && ! -L "$app_path/embedded.mobileprovision" ]] || fail \
    "The archived application has an unsafe embedded provisioning profile."
  rm -f "$app_path/embedded.mobileprovision"
fi
cp "$PROVISIONING_PROFILE" "$app_path/embedded.mobileprovision"
chmod 644 "$app_path/embedded.mobileprovision"
"$CODESIGN_BIN" --force --sign "$identity_sha1" --keychain "$SIGNING_KEYCHAIN" \
  --timestamp=none --entitlements "$release_entitlements" --generate-entitlement-der \
  "$app_path" >>"$sign_log" 2>&1 || signing_failed "application"

"$CODESIGN_BIN" --verify --deep --strict "$app_path" >/dev/null 2>&1 || fail \
  "The archived application failed strict code-signature verification."
# Every signature must chain to Apple and use exactly the release certificate.
release_requirement="=anchor apple generic and certificate leaf = H\"$identity_sha1\""
for code_path in ${nested_code[@]+"${nested_code[@]}"} "$app_path"; do
  "$CODESIGN_BIN" --verify --strict -R "$release_requirement" "$code_path" >/dev/null 2>&1 || fail \
    "Signed code in the archive is not signed by the release certificate."
done
[[ -f "$app_path/embedded.mobileprovision" ]] || fail \
  "The archived application does not contain an embedded provisioning profile."
/usr/bin/cmp -s "$PROVISIONING_PROFILE" "$app_path/embedded.mobileprovision" || fail \
  "The embedded provisioning profile is not the supplied App Store profile."
[[ -f "$app_path/PrivacyInfo.xcprivacy" ]] || fail \
  "The archived application does not contain PrivacyInfo.xcprivacy."

signed_entitlements="$temporary_root/signed-entitlements.plist"
embedded_profile="$temporary_root/embedded-profile.plist"
: >"$signed_entitlements"
: >"$embedded_profile"
chmod 600 "$signed_entitlements" "$embedded_profile"
"$CODESIGN_BIN" -d --entitlements - --xml "$app_path" >"$signed_entitlements" 2>/dev/null || fail \
  "Signed entitlements could not be extracted from the archived application."
"$SECURITY_BIN" cms -D -i "$app_path/embedded.mobileprovision" >"$embedded_profile" 2>/dev/null || fail \
  "The embedded provisioning profile could not be decoded."

[[ "$(plist_value "$app_path/Info.plist" 'CFBundleIdentifier' || true)" == "$EXPECTED_BUNDLE_ID" ]] || fail \
  "The archived application bundle identifier does not match the production contract."
[[ "$(plist_value "$signed_entitlements" 'application-identifier' || true)" == "$EXPECTED_APPLICATION_ID" ]] || fail \
  "The signed application identifier does not match the production contract."
[[ "$(plist_value "$signed_entitlements" 'com\.apple\.developer\.team-identifier' || true)" == "$EXPECTED_TEAM_ID" ]] || fail \
  "The signed team identifier does not match the production contract."
[[ "$(plist_value "$signed_entitlements" 'beta-reports-active' || true)" == "true" ]] || fail \
  "The signed application must carry the App Store beta-reports-active entitlement."
plist_array_is_exact_set \
  "$signed_entitlements" \
  'com\.apple\.developer\.associated-domains' \
  2 \
  'applinks:fearlesswallet.io' \
  'webcredentials:fearlesswallet.io' || fail \
  "The signed associated-domain entitlement does not match the production contract."
plist_array_is_exact_set \
  "$signed_entitlements" \
  'com\.apple\.developer\.icloud-container-identifiers' \
  1 \
  "$EXPECTED_ICLOUD_CONTAINER" || fail \
  "The signed CloudKit container entitlement does not match the production contract."
plist_array_is_exact_set \
  "$signed_entitlements" \
  'com\.apple\.developer\.icloud-services' \
  1 \
  'CloudKit' || fail \
  "The signed CloudKit service entitlement does not match the production contract."
plist_array_is_exact_set \
  "$signed_entitlements" \
  'com\.apple\.security\.application-groups' \
  1 \
  "$EXPECTED_APP_GROUP" || fail \
  "The signed application-group entitlement does not match the production contract."
if plist_type "$signed_entitlements" 'keychain-access-groups' >/dev/null 2>&1; then
  fail "The archived application contains an unreviewed explicit keychain access-group entitlement."
fi
entitlements_match_release_contract "$signed_entitlements" || fail \
  "The signed entitlements contain an unreviewed entitlement."

profile_matches_release_contract "$embedded_profile" || fail \
  "The embedded provisioning profile does not authorize the production entitlement contract."

signed_get_task_allow="$(plist_value "$signed_entitlements" 'get-task-allow' || true)"
profile_get_task_allow="$(plist_value "$embedded_profile" 'Entitlements.get-task-allow' || true)"
[[ "$signed_get_task_allow" == "false" && "$profile_get_task_allow" == "false" ]] || fail \
  "The production archive and embedded profile must both set get-task-allow to false."

bash "$ROOT_DIR/scripts/ci/materialize-embedded-framework-dsyms.sh" \
  "$archive_path"

echo "$PREFIX PASSED: the prebuilt Release archive was signed, and its entitlements, provisioning profile, privacy manifest and symbols are consistent."
