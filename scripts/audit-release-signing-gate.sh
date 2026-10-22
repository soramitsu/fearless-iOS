#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEME_FILE="${IOS_RELEASE_GATE_AUDIT_SCHEME_FILE:-$ROOT_DIR/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme}"
WORKFLOW_FILE="${IOS_RELEASE_GATE_AUDIT_WORKFLOW_FILE:-$ROOT_DIR/.github/workflows/codecov.yml}"
RUN_PR_FILE="${IOS_RELEASE_GATE_AUDIT_RUN_PR_FILE:-$ROOT_DIR/scripts/ci/run-pr.sh}"
ARCHIVE_FILE="${IOS_RELEASE_GATE_AUDIT_ARCHIVE_FILE:-$ROOT_DIR/scripts/ci/build-unsigned-release-archive.sh}"
GATE_FILE="${IOS_RELEASE_GATE_AUDIT_GATE_FILE:-$ROOT_DIR/scripts/ci/run-release-signing-gate.sh}"
BOOTSTRAP_FILE="${IOS_RELEASE_GATE_AUDIT_BOOTSTRAP_FILE:-$ROOT_DIR/scripts/ci/run-release-signing-ci.sh}"
BOOTSTRAP_TEST_FILE="${IOS_RELEASE_GATE_AUDIT_BOOTSTRAP_TEST_FILE:-$ROOT_DIR/scripts/test-release-signing-bootstrap.sh}"
DSYM_FILE="${IOS_RELEASE_GATE_AUDIT_DSYM_FILE:-$ROOT_DIR/scripts/ci/materialize-embedded-framework-dsyms.sh}"

fail() {
  echo "[release-signing-gate-audit][error] $*" >&2
  exit 1
}

require_literal() {
  local file="$1"
  local literal="$2"
  local message="$3"
  grep -Fq -- "$literal" "$file" || fail "$message"
}

require_active_literal() {
  local file="$1"
  local literal="$2"
  local message="$3"
  awk -v expected="$literal" '
    {
      line = $0
      sub(/^[[:space:]]*/, "", line)
      sub(/[[:space:]]*$/, "", line)
      if (line == expected) found = 1
    }
    END { exit found ? 0 : 1 }
  ' "$file" || fail "$message"
}

active_lines() {
  awk '{ line = $0; sub(/^[[:space:]]*/, "", line); if (line !~ /^#/) print }' "$1"
}

# Like require_literal, on the code lines of a script (see below), so a comment
# cannot satisfy it.
require_code() {
  local code="$1"
  local literal="$2"
  local message="$3"
  grep -Fq -- "$literal" "$code" || fail "$message"
}

first_line_number() {
  local file="$1"
  local literal="$2"
  grep -nF -- "$literal" "$file" | head -n 1 | cut -d: -f1 || true
}

# The signing path may run Apple's tools and this repository's scripts only:
# no bootstrap, CocoaPods, xcodebuild or SwiftPM.
reject_dependency_code() {
  local code="$1"
  local label="$2"
  if grep -Eq \
    'bootstrap\.sh|(^|[^A-Za-z0-9_.$-])pod([^A-Za-z0-9_-]|$)|Pods/|PODS_ROOT|xcodebuild|(^|[^A-Za-z0-9_-])swift([[:space:]]+|-)(build|package|run|test)([^A-Za-z0-9_-]|$)|resolvePackageDependencies|SourcePackages' \
    "$code"; then
    fail "$label must not run dependency code: no bootstrap.sh, CocoaPods, xcodebuild or SwiftPM."
  fi
}

for required_file in "$SCHEME_FILE" "$WORKFLOW_FILE" "$RUN_PR_FILE" "$ARCHIVE_FILE" "$GATE_FILE" \
  "$BOOTSTRAP_FILE" "$BOOTSTRAP_TEST_FILE" "$DSYM_FILE"; do
  [[ -f "$required_file" ]] || fail "Missing release-signing gate input: $required_file"
done

# The code lines of each script on the signing path, read once.
code_dir="$(mktemp -d)"
trap 'rm -rf "$code_dir"' EXIT
ARCHIVE_CODE="$code_dir/archive"
GATE_CODE="$code_dir/gate"
BOOTSTRAP_CODE="$code_dir/bootstrap"
DSYM_CODE="$code_dir/dsym"
active_lines "$ARCHIVE_FILE" >"$ARCHIVE_CODE"
active_lines "$GATE_FILE" >"$GATE_CODE"
active_lines "$BOOTSTRAP_FILE" >"$BOOTSTRAP_CODE"
active_lines "$DSYM_FILE" >"$DSYM_CODE"

archive_action="$(sed -n '/<ArchiveAction/,/<\/ArchiveAction>/p' "$SCHEME_FILE")"
grep -Fq 'buildConfiguration = "Release"' <<<"$archive_action" ||
  fail 'ArchiveAction must use the Release configuration.'
require_literal "$SCHEME_FILE" 'export STRICT_REQUIRED_PATCHES=1' \
  'The manual archive preaction must enforce required dependency patches.'
require_literal "$SCHEME_FILE" 'export ALLOW_DERIVEDDATA_FALLBACK=0' \
  'The manual archive preaction must use the repository-owned package checkout.'
require_literal "$SCHEME_FILE" 'if ! bash \&quot;${PROJECT_DIR}/scripts/spm-shared-features-fixes.sh\&quot;' \
  'The manual archive preaction must check dependency-patch failure explicitly.'
require_literal "$SCHEME_FILE" 'error: Required shared-features compatibility fixes failed.' \
  'The manual archive preaction must provide actionable failure diagnostics.'
if grep -Eq 'spm-shared-features-fixes\.sh[^<]*[|][|][[:space:]]*true' "$SCHEME_FILE"; then
  fail 'The manual archive preaction must not ignore dependency-patch failures.'
fi

require_active_literal "$WORKFLOW_FILE" 'bash ./scripts/test-release-signing-gate-audit.sh' \
  'GitHub CI must run the release-signing gate mutation self-test.'
require_active_literal "$WORKFLOW_FILE" 'bash ./scripts/test-release-signing-gate.sh' \
  'GitHub CI must run the behavioral release-signing gate self-test.'
require_active_literal "$WORKFLOW_FILE" 'bash ./scripts/test-release-signing-bootstrap.sh' \
  'GitHub CI must run the signing-bootstrap behavioral self-test.'
require_active_literal "$WORKFLOW_FILE" 'bash ./scripts/audit-release-signing-gate.sh' \
  'GitHub CI must audit the real release-signing gate.'
signed_gate_step="$(awk '
  /^      - name: Signed Release archive gate$/ { capture = 1 }
  capture {
    if (seen && /^      - name:/) exit
    print
    seen = 1
  }
' "$WORKFLOW_FILE")"
[[ -n "$signed_gate_step" ]] || fail \
  'GitHub CI must define a dedicated signed Release archive gate step.'
grep -Fqx "        if: github.event_name == 'push'" <<<"$signed_gate_step" || fail \
  'The real signing gate step must run only for trusted protected-branch pushes.'
for signed_step_line in \
  "          IOS_RELEASE_SIGNING_REQUIRED: '1'" \
  '          IOS_RELEASE_UNSIGNED_ARCHIVE_SHA256: ${{ needs.release-archive.outputs.archive-sha256 }}' \
  '          IOS_RELEASE_CERTIFICATE_P12_BASE64: ${{ secrets.IOS_RELEASE_CERTIFICATE_P12_BASE64 }}' \
  '          IOS_RELEASE_CERTIFICATE_PASSWORD: ${{ secrets.IOS_RELEASE_CERTIFICATE_PASSWORD }}' \
  '          IOS_RELEASE_PROVISIONING_PROFILE_BASE64: ${{ secrets.IOS_RELEASE_PROVISIONING_PROFILE_BASE64 }}' \
  '        run: bash ./scripts/ci/run-release-signing-ci.sh'; do
  grep -Fqx "$signed_step_line" <<<"$signed_gate_step" || fail \
    'Trusted GitHub CI must require and bootstrap all ephemeral Release-signing inputs, and the recorded archive digest, in its protected step.'
done
if grep -Fq 'vars.IOS_RELEASE_SIGNING_REQUIRED' <<<"$signed_gate_step"; then
  fail 'Trusted release CI must not make signed archive validation optional through a repository variable.'
fi

# Dependency code runs in the build and release-archive jobs only. The signing
# job signs the archive those jobs produced: it runs none of that code, it is
# the only job behind the protected environment, and only a job without
# dependency code may request an OIDC token.
python3 - "$WORKFLOW_FILE" <<'PYTHON'
from pathlib import Path
import re
import sys

text = Path(sys.argv[1]).read_text()
CHECKOUT = "actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5"
DOWNLOAD = "actions/download-artifact@d3f86a106a0bac45b974a628896c90dbdf5c8093"
UPLOAD = "actions/upload-artifact@ea165f8d65b6e75b540449e92b4886f43607fa02"
RELEASE_PUSH = "${{ github.event_name == 'push' && (github.ref == 'refs/heads/develop' || github.ref == 'refs/heads/master') }}"
DEPENDENCY_CODE = (
    (r"bootstrap\.sh", "bootstrap.sh"),
    (r"(?<![A-Za-z0-9_.$-])pod(?![A-Za-z0-9_-])|\bPods/|PODS_ROOT", "CocoaPods"),
    (r"xcodebuild", "xcodebuild"),
    (r"(?<![A-Za-z0-9_-])swift(?:\s+|-)(?:build|package|run|test)\b|resolvePackageDependencies|SourcePackages", "SwiftPM"),
)


def fail(message):
    raise SystemExit("[release-signing-gate-audit][error] " + message)


def active(block):
    return "\n".join(line for line in block.splitlines() if not line.lstrip().startswith("#"))


def has_oidc(block):
    return re.search(r"^\s+id-token:\s*write\s*$", active(block), re.MULTILINE) is not None


def settings_of(block):
    return {match.group(1): match.group(2).strip()
            for match in re.finditer(r"^    ([A-Za-z_-]+):(.*)$", active(block), re.MULTILINE)}


def steps_of(block):
    starts = list(re.finditer(r"^      - ", block, re.MULTILINE))
    return [block[start.start():starts[index + 1].start() if index + 1 < len(starts) else len(block)]
            for index, start in enumerate(starts)]


jobs_header = re.search(r"^jobs:\n", text, re.MULTILINE)
if jobs_header is None:
    fail("The release workflow must define jobs.")
if re.search(r"id-token:", active(text[:jobs_header.start()])):
    fail("The workflow-wide permissions must not grant an OIDC token.")
body = text[jobs_header.end():]
starts = list(re.finditer(r"^  ([A-Za-z0-9_-]+):[ \t]*$", body, re.MULTILINE))
jobs = {}
for index, start in enumerate(starts):
    end = starts[index + 1].start() if index + 1 < len(starts) else len(body)
    jobs[start.group(1)] = body[start.end():end]

signing = [name for name, block in jobs.items() if "      - name: Signed Release archive gate\n" in block]
if len(signing) != 1:
    fail("Exactly one job must run the signed Release archive gate.")
signing_name = signing[0]
signing_job = jobs[signing_name]
settings = settings_of(signing_job)
needs = {part.strip() for part in settings.get("needs", "").strip("[]").split(",") if part.strip()}
if (settings.get("environment") != "ios-release-signing" or settings.get("if") != RELEASE_PUSH
        or needs != {"build", "release-archive"}):
    fail("The signing job must run after the build and the unsigned archive, for release-branch pushes only, behind the ios-release-signing environment.")
if has_oidc(signing_job):
    fail("The signing job must not request an OIDC token.")
if "persist-credentials: false" not in active(signing_job):
    fail("The signing job must not keep the checkout token on disk.")
for pattern, label in DEPENDENCY_CODE:
    if re.search(pattern, active(signing_job)):
        fail("The signing job must not run dependency code (" + label + "); it signs the archive the release-archive job built.")
uses = re.findall(r"^\s+(?:-\s+)?uses:\s*(\S+)", active(signing_job), re.MULTILINE)
if sorted(uses) != sorted([CHECKOUT, DOWNLOAD]):
    fail("The signing job may use only the pinned checkout and artifact download actions.")
runs = re.findall(r"^\s+(?:-\s+)?run:\s*(.*)$", active(signing_job), re.MULTILINE)
if runs != ["bash ./scripts/ci/run-release-signing-ci.sh"]:
    fail("The signing job may run nothing but the signing bootstrap.")
downloads = [step for step in steps_of(signing_job) if DOWNLOAD in step]
if (len(downloads) != 1
        or "          artifact-ids: ${{ needs.release-archive.outputs.artifact-id }}\n" not in active(downloads[0]) + "\n"
        or re.search(r"^          (?:name|pattern|run-id|repository|github-token):", active(downloads[0]), re.MULTILINE)):
    fail("The signing job must download exactly the artifact the release-archive job uploaded, by its ID.")

for name, block in jobs.items():
    if "environment" in settings_of(block) and name != signing_name:
        fail("Only the signing job may enter the ios-release-signing environment.")

archive_jobs = [name for name, block in jobs.items()
                if re.search(r"^\s+run: bash \./scripts/ci/build-unsigned-release-archive\.sh ", active(block), re.MULTILINE)]
if archive_jobs != ["release-archive"]:
    fail("Exactly the release-archive job must build the unsigned Release archive.")
archive_job = jobs["release-archive"]
archive_settings = settings_of(archive_job)
if archive_settings.get("needs") != "build" or archive_settings.get("if") != RELEASE_PUSH:
    fail("The unsigned Release archive must run after the build, for release-branch pushes only.")
if has_oidc(archive_job) or "secrets." in active(archive_job):
    fail("The release-archive job runs dependency code and must hold no secrets or OIDC token.")
if "persist-credentials: false" not in active(archive_job):
    fail("The release-archive job must not keep the checkout token on disk.")
for required in (
    "      archive-sha256: ${{ steps.archive.outputs.sha256 }}",
    "      artifact-id: ${{ steps.upload.outputs.artifact-id }}",
    "          GOOGLE_CLIENT_ID: ${{ vars.GOOGLE_CLIENT_ID }}",
    "          GOOGLE_URL_SCHEME: ${{ vars.GOOGLE_URL_SCHEME }}",
    "        uses: " + UPLOAD + " # v4.6.2",
    "          name: unsigned-release-archive",
    "          path: ${{ runner.temp }}/unsigned-release-archive/unsigned-release-archive.tar.gz",
):
    if required not in active(archive_job).splitlines():
        fail("The release-archive job must archive with the Google sign-in settings, upload the packed archive, and publish its digest and artifact ID.")

if [name for name, block in jobs.items() if "      - name: Build & Test (Simulator)\n" in block] != ["build"]:
    fail("The dependency build and tests must stay in the build job.")
if has_oidc(jobs["build"]):
    fail("The build job runs dependency code and must not request an OIDC token.")
for name, block in jobs.items():
    if has_oidc(block):
        for marker in ("bootstrap.sh", "xcodebuild", "pod install", "swift build", "swift package"):
            if marker in active(block):
                fail("The " + name + " job holds an OIDC token and must not run dependency code.")

step_start = signing_job.index("      - name: Signed Release archive gate\n")
next_step = re.search(r"^      - name:", signing_job[step_start + 1:], re.MULTILINE)
signed_step = signing_job[step_start:step_start + 1 + next_step.start()] if next_step else signing_job[step_start:]
references = len(re.findall(r"secrets\.IOS_RELEASE_", active(text)))
if references != 3 or len(re.findall(r"secrets\.IOS_RELEASE_", active(signed_step))) != 3:
    fail("Release-signing secrets may be referenced only by the signed Release archive gate step.")
if re.search(r"secrets\s*\[|toJSON\(\s*secrets\s*\)", active(text)):
    fail("The release workflow must not expand secrets dynamically.")
PYTHON

require_active_literal "$RUN_PR_FILE" 'bash "$WORKSPACE_DIR/scripts/test-release-signing-gate-audit.sh"' \
  'PR CI must run the release-signing gate mutation self-test.'
require_active_literal "$RUN_PR_FILE" 'bash "$WORKSPACE_DIR/scripts/test-release-signing-gate.sh"' \
  'PR CI must run the behavioral release-signing gate self-test.'
require_active_literal "$RUN_PR_FILE" 'bash "$WORKSPACE_DIR/scripts/test-release-signing-bootstrap.sh"' \
  'PR CI must run the signing-bootstrap behavioral self-test.'
require_active_literal "$RUN_PR_FILE" 'bash "$WORKSPACE_DIR/scripts/audit-release-signing-gate.sh"' \
  'PR CI must audit the real release-signing gate.'

# The unsigned archive: a real Release device archive, built without any
# signing setting or material.
require_code "$ARCHIVE_CODE" 'set -euo pipefail' \
  'The unsigned archive build must fail on command, variable, or pipeline errors.'
require_code "$ARCHIVE_CODE" "-configuration Release" \
  'The unsigned archive build must archive the Release configuration.'
require_code "$ARCHIVE_CODE" "-destination 'generic/platform=iOS'" \
  'The unsigned archive build must target a generic iOS device.'
require_code "$ARCHIVE_CODE" '-disableAutomaticPackageResolution' \
  'The unsigned archive build must not mutate dependency resolution.'
require_code "$ARCHIVE_CODE" 'STRICT_REQUIRED_PATCHES=1' \
  'The unsigned archive build must enforce required dependency patches.'
require_code "$ARCHIVE_CODE" 'ALLOW_DERIVEDDATA_FALLBACK=0' \
  'The unsigned archive build must use the repository-owned package checkout.'
require_code "$ARCHIVE_CODE" 'CODE_SIGNING_ALLOWED=NO' \
  'The unsigned archive build must disable code signing for every target.'
require_code "$ARCHIVE_CODE" '"FEARLESS_GIT_COMMIT=$source_commit"' \
  'The unsigned archive must record the commit it was built from.'
require_code "$ARCHIVE_CODE" 'archive >"$build_log" 2>&1' \
  'The unsigned archive build must create a real archive.'
require_code "$ARCHIVE_CODE" '--no-mac-metadata --no-xattrs --no-acls --no-fflags' \
  'The unsigned archive must be packed as plain file contents and modes.'
require_code "$ARCHIVE_CODE" "printf 'sha256=%s\\n' \"\$digest\" >>\"\$GITHUB_OUTPUT\"" \
  'The unsigned archive build must publish the digest of the packed archive.'
if grep -Eq 'IOS_RELEASE_(CERTIFICATE|PROVISIONING)|security[[:space:]]+import|codesign|CODE_SIGN_IDENTITY|CODE_SIGN_STYLE|DEVELOPMENT_TEAM|PROVISIONING_PROFILE|CODE_SIGNING_ALLOWED=YES' "$ARCHIVE_CODE"; then
  fail 'The unsigned archive build must not read signing material, sign, or select a signing identity.'
fi

# The gate: signs the prebuilt archive with Apple's tools only, inside-out,
# with the release entitlements and the supplied profile, then checks it.
require_code "$GATE_CODE" 'set -euo pipefail' \
  'The release-signing gate must fail on command, variable, or pipeline errors.'
reject_dependency_code "$GATE_CODE" 'The release-signing gate'
reject_dependency_code "$BOOTSTRAP_CODE" 'The signing bootstrap'
reject_dependency_code "$DSYM_CODE" 'The dSYM materializer the gate runs'
require_code "$GATE_CODE" '[[ "$actual_archive_sha256" == "$UNSIGNED_ARCHIVE_SHA256" ]]' \
  'The gate must accept only the archive whose digest the build recorded.'
require_code "$GATE_CODE" '/usr/bin/tar -x --no-same-owner --no-same-permissions --no-xattrs --no-acls --no-fflags --no-mac-metadata' \
  'The gate must unpack the archive without owners, special permissions, attributes, ACLs or flags.'
if grep -E '/usr/bin/tar ' "$GATE_FILE" | grep -E '(^|[[:space:]])(-P|-p|--absolute-paths|--insecure|--preserve-permissions|--same-owner|--xattrs|--acls|--fflags|--mac-metadata)([[:space:]]|$)' >/dev/null; then
  fail 'The gate must not unpack absolute paths, links through symlinks, or full permissions.'
fi
digest_check_line="$(first_line_number "$GATE_CODE" '[[ "$actual_archive_sha256" == "$UNSIGNED_ARCHIVE_SHA256" ]]')"
unpack_line="$(first_line_number "$GATE_CODE" '/usr/bin/tar -x ')"
[[ -n "$digest_check_line" && -n "$unpack_line" && "$digest_check_line" -lt "$unpack_line" ]] || fail \
  'The gate must check the archive digest before it unpacks anything.'
require_code "$GATE_CODE" '\( -type l -o \( ! -type f ! -type d \)' \
  'The gate must reject links and special files in the unpacked archive.'
require_code "$GATE_CODE" "-name '*.appex'" \
  'The gate must refuse extensions it has no profile for.'
require_code "$GATE_CODE" 'RELEASE_ENTITLEMENTS_FILE="$ROOT_DIR/fearless/WalletConnect.entitlements"' \
  'The gate must sign with the project Release entitlements.'
require_code "$GATE_CODE" 'The release entitlements file declares an unreviewed capability.' \
  'The gate must refuse unreviewed capabilities in the Release entitlements.'
require_code "$GATE_CODE" 'entitlements_match_release_contract "$release_entitlements"' \
  'The gate must check the entitlements before it signs with them.'
require_code "$GATE_CODE" 'entitlements_match_release_contract "$signed_entitlements"' \
  'The gate must check the signed entitlements key by key.'
require_code "$GATE_CODE" '"$SECURITY_BIN" find-identity -v -p codesigning "$SIGNING_KEYCHAIN"' \
  'The gate must take the signing identity only from the ephemeral keychain.'
require_code "$GATE_CODE" 'The provisioning profile does not list the signing certificate.' \
  'The gate must check that the profile lists the signing certificate.'
require_code "$GATE_CODE" 'The provisioning profile has expired.' \
  'The gate must refuse an expired provisioning profile.'
require_code "$GATE_CODE" "find \"\$app_path\" -mindepth 1 -depth" \
  'The gate must sign nested code inside-out.'
nested_sign_line="$(first_line_number "$GATE_CODE" '--timestamp=none --preserve-metadata=identifier')"
app_sign_line="$(first_line_number "$GATE_CODE" '--timestamp=none --entitlements "$release_entitlements" --generate-entitlement-der')"
[[ -n "$nested_sign_line" && -n "$app_sign_line" && "$nested_sign_line" -lt "$app_sign_line" ]] || fail \
  'The gate must sign the nested code first and the application last, with the release entitlements.'
[[ "$(grep -cF -- '--keychain "$SIGNING_KEYCHAIN"' "$GATE_CODE" || true)" == "2" ]] || fail \
  'Every signature must come from the ephemeral keychain.'
if grep -Eq -- '--preserve-metadata=[^[:space:]]*(entitlements|requirements|flags)' "$GATE_FILE"; then
  fail 'Nested code must not keep entitlements, requirements or flags from the unsigned build.'
fi
require_code "$GATE_CODE" 'release_requirement="=anchor apple generic and certificate leaf = H\"$identity_sha1\""' \
  'Every signature must chain to Apple and use exactly the release certificate.'
require_code "$GATE_CODE" '/usr/bin/cmp -s "$PROVISIONING_PROFILE" "$app_path/embedded.mobileprovision"' \
  'The archive must embed exactly the supplied App Store profile.'
require_code "$GATE_CODE" 'EXPECTED_GIT_COMMIT="${GITHUB_SHA:-}"' \
  'Trusted CI must bind the archive to the commit it checked out.'
require_code "$GATE_CODE" '"$CODESIGN_BIN" --verify --deep --strict' \
  'The archived application signature must be strictly verified.'
require_code "$GATE_CODE" 'profile_matches_release_contract "$embedded_profile"' \
  'The embedded profile must be validated against the production contract.'
wildcard_authorization_call_count="$(
  grep -F -c 'profile_supports_value \' "$GATE_FILE" || true
)"
[[ "$wildcard_authorization_call_count" == "3" ]] ||
  fail 'The embedded profile must authorize both associated domains and CloudKit through the wildcard-aware validator.'
require_code "$GATE_CODE" '"$value" == "*" || "$value" == "$expected"' \
  'Apple provisioning-profile string wildcards must be recognized exactly.'
require_code "$GATE_CODE" 'plist_array_contains "$profile" "$key_path" "*"' \
  'Apple provisioning-profile array wildcards must be recognized exactly.'
require_code "$GATE_CODE" 'Entitlements.beta-reports-active' \
  'The embedded profile must authorize TestFlight beta reporting.'
require_code "$GATE_CODE" "'beta-reports-active'" \
  'The signed application must carry TestFlight beta reporting.'
require_code "$GATE_CODE" '[[ "$(plist_value "$profile" '\''Entitlements.beta-reports-active'\'' || true)" == "true" ]]' \
  'The embedded profile beta entitlement must be exactly true.'
require_code "$GATE_CODE" '[[ "$(plist_value "$signed_entitlements" '\''beta-reports-active'\'' || true)" == "true" ]]' \
  'The signed application beta entitlement must be exactly true.'
require_code "$GATE_CODE" 'signed_get_task_allow" == "false" && "$profile_get_task_allow" == "false"' \
  'The signed application and profile must both disable development debugging.'
require_code "$GATE_CODE" 'ProvisionedDevices' \
  'Ad-hoc and development provisioning profiles must be rejected.'
require_code "$GATE_CODE" 'PrivacyInfo.xcprivacy' \
  'The signed Release archive must contain the privacy manifest.'
require_code "$GATE_CODE" 'keychain-access-groups' \
  'The signed Release archive must reject unreviewed keychain access groups.'
require_code "$GATE_CODE" 'bash "$ROOT_DIR/scripts/ci/materialize-embedded-framework-dsyms.sh"' \
  'The signed Release archive must get its embedded-framework dSYMs.'
require_code "$GATE_CODE" 'Signing material is only partially configured' \
  'Partially configured signing material must fail closed.'
require_code "$GATE_CODE" 'IOS_RELEASE_SIGNING_REQUIRED' \
  'Trusted CI must be able to require signing material explicitly.'
require_code "$GATE_CODE" '[[ "${GITHUB_EVENT_NAME:-}" == "push" ]]' \
  'The gate itself must refuse non-push GitHub events before reading signing material.'
require_code "$GATE_CODE" 'refs/heads/develop|refs/heads/master' \
  'The gate itself must restrict signing-material access to release branches.'
require_code "$GATE_CODE" 'chmod 600 "$sign_log"' \
  'The raw signing log must be private.'
require_code "$GATE_CODE" '[REDACTED_DIGEST]' \
  'Signing failure diagnostics must redact certificate digests.'
require_code "$GATE_CODE" 's/(Signing Identity:).*/\1 [REDACTED]/' \
  'Signing failure diagnostics must redact signing identities.'
require_code "$GATE_CODE" 's/(Provisioning Profile:).*/\1 [REDACTED]/' \
  'Signing failure diagnostics must redact provisioning profile details.'
require_code "$GATE_CODE" 's/(Certificate:).*/\1 [REDACTED]/' \
  'Signing failure diagnostics must redact certificate details.'

if grep -Eq '(^|[[:space:]])set[[:space:]]+-x|(^|[[:space:]])(printenv|env)([[:space:]]|$)' "$GATE_FILE"; then
  fail 'The release-signing gate must not dump commands or environment variables.'
fi
if grep -Eq '^[[:space:]]*(echo|printf).*(identity_output|identity_hashes|identity_sha1|find-identity)' "$GATE_FILE"; then
  fail 'The release-signing gate must not print signing identity output.'
fi

require_code "$BOOTSTRAP_CODE" 'set -euo pipefail' \
  'The signing bootstrap must fail closed on shell errors.'
require_code "$BOOTSTRAP_CODE" 'GITHUB_EVENT_NAME:-}" == "push"' \
  'The signing bootstrap must reject non-push events before reading secrets.'
require_code "$BOOTSTRAP_CODE" 'refs/heads/develop|refs/heads/master' \
  'The signing bootstrap must restrict secret use to release branches.'
require_code "$BOOTSTRAP_CODE" 'IOS_RELEASE_SIGNING_REQUIRED:-}" == "1"' \
  'The signing bootstrap must require literal signed-archive enforcement.'
for secret_name in \
  IOS_RELEASE_CERTIFICATE_P12_BASE64 \
  IOS_RELEASE_CERTIFICATE_PASSWORD \
  IOS_RELEASE_PROVISIONING_PROFILE_BASE64; do
  require_code "$BOOTSTRAP_CODE" "$secret_name" \
    "The signing bootstrap must consume $secret_name explicitly."
done
require_code "$BOOTSTRAP_CODE" 'Release-signing secrets are missing' \
  'Missing signing secrets must fail closed.'
require_code "$BOOTSTRAP_CODE" 'Release-signing secrets are only partially configured' \
  'Partially configured signing secrets must fail closed.'
require_code "$BOOTSTRAP_CODE" 'if ((configured != 3)); then' \
  'Signing secrets must use an exact all-or-nothing cardinality gate.'
require_code "$BOOTSTRAP_CODE" 'create-keychain' \
  'The signing bootstrap must create an ephemeral keychain.'
require_code "$BOOTSTRAP_CODE" 'set-key-partition-list' \
  'The signing bootstrap must constrain imported certificate access.'
require_code "$BOOTSTRAP_CODE" 'delete-keychain "$keychain_path"' \
  'The signing bootstrap must delete its ephemeral keychain.'
require_code "$BOOTSTRAP_CODE" 'IOS_RELEASE_SIGNING_KEYCHAIN="$keychain_path"' \
  'The signing bootstrap must hand the gate its ephemeral keychain.'
require_code "$BOOTSTRAP_CODE" 'IOS_RELEASE_PROVISIONING_PROFILE="$profile_file"' \
  'The signing bootstrap must hand the gate the decoded profile from its private directory.'
if grep -Eq 'Provisioning Profiles|/usr/bin/install' "$BOOTSTRAP_CODE"; then
  fail 'The signing bootstrap must not install the provisioning profile where other tools would find it.'
fi
require_code "$BOOTSTRAP_CODE" 'unset certificate_base64 profile_base64' \
  'The signing bootstrap must drop encoded signing material before invoking the gate.'
require_code "$BOOTSTRAP_CODE" 'unset certificate_password' \
  'The signing bootstrap must drop the certificate password immediately after import.'
if grep -Eq '(^|[[:space:]])set[[:space:]]+-x|(^|[[:space:]])(printenv|env)([[:space:]]|$)' "$BOOTSTRAP_FILE"; then
  fail 'The signing bootstrap must not dump commands or environment variables.'
fi
require_code "$BOOTSTRAP_CODE" '-x -T /usr/bin/codesign' \
  'The signing bootstrap must import the private key non-extractable and trust only codesign with it.'
if grep -Fq -- '-T /usr/bin/security' "$BOOTSTRAP_FILE"; then
  fail 'The signing bootstrap must not let the security tool use the imported private key.'
fi
require_code "$BOOTSTRAP_CODE" 'rm -f -- "$certificate_file"' \
  'The signing bootstrap must delete the decoded certificate as soon as it is imported.'
github_actions_tools="$(awk '
  !seen && $0 == "if [[ \"${GITHUB_ACTIONS:-false}\" == \"true\" ]]; then" { capture = 1; seen = 1; next }
  capture && /^(elif|else|fi)([[:space:]]|$)/ { exit }
  capture && !/^[[:space:]]*#/ { print }
' "$BOOTSTRAP_FILE")"
for pinned_line in \
  'ROOT_DIR="$SCRIPT_ROOT_DIR"' \
  'GATE="$ROOT_DIR/scripts/ci/run-release-signing-gate.sh"' \
  'SECURITY_BIN="/usr/bin/security"' \
  'PLUTIL_BIN="/usr/bin/plutil"' \
  'BASE64_BIN="/usr/bin/base64"' \
  'OPENSSL_BIN="/usr/bin/openssl"' \
  'UNSIGNED_ARCHIVE="${RUNNER_TEMP:-}/unsigned-release-archive/unsigned-release-archive.tar.gz"' \
  'unset "$override_name"' \
  'IOS_RELEASE_PLUTIL_BIN IOS_RELEASE_BASE64_BIN IOS_RELEASE_OPENSSL_BIN IOS_RELEASE_CODESIGN_BIN' \
  'IOS_RELEASE_SIGNING_KEYCHAIN IOS_RELEASE_PROVISIONING_PROFILE IOS_RELEASE_UNSIGNED_ARCHIVE' \
  'IOS_RELEASE_EXPECTED_GIT_COMMIT; do'; do
  grep -Fq -- "$pinned_line" <<<"$github_actions_tools" || fail \
    'Inside GitHub Actions the signing bootstrap must use only the system tools, its own gate and the downloaded archive, and clear the gate overrides.'
done
if grep -Fq '${IOS_RELEASE_' <<<"$github_actions_tools"; then
  fail 'Inside GitHub Actions the signing bootstrap must not read IOS_RELEASE_* tool overrides.'
fi
fixture_check_line="$(grep -nF '[[ "$certificate_base64" == "$SELF_TEST_MATERIAL_PREFIX"* && "$profile_base64" == "$SELF_TEST_MATERIAL_PREFIX"* ]]' \
  "$BOOTSTRAP_CODE" | head -n 1 | cut -d: -f1 || true)"
first_tool_line="$(grep -nE '\$(SECURITY_BIN|BASE64_BIN|OPENSSL_BIN|PLUTIL_BIN|GATE)([^A-Za-z0-9_]|$)' \
  "$BOOTSTRAP_CODE" | head -n 1 | cut -d: -f1 || true)"
[[ -n "$fixture_check_line" && -n "$first_tool_line" && "$fixture_check_line" -lt "$first_tool_line" ]] || fail \
  'The self-test switch must accept only the synthetic fixture, checked before any signing tool runs.'
require_literal "$BOOTSTRAP_TEST_FILE" 'missing signing secrets' \
  'The signing-bootstrap self-test must reject missing secret configuration.'
require_literal "$BOOTSTRAP_TEST_FILE" 'partially configured signing secrets' \
  'The signing-bootstrap self-test must reject partial secret configuration.'
require_literal "$BOOTSTRAP_TEST_FILE" 'ephemeral keychain cleanup failure' \
  'The signing-bootstrap self-test must reject cleanup failures.'
require_literal "$BOOTSTRAP_TEST_FILE" 'assert_no_secret_leak' \
  'The signing-bootstrap self-test must enforce output redaction.'
require_literal "$BOOTSTRAP_TEST_FILE" 'certificate was not imported non-extractable for codesign only' \
  'The signing-bootstrap self-test must check the non-extractable import.'
require_literal "$BOOTSTRAP_TEST_FILE" 'the security tool was allowed to use the imported key' \
  'The signing-bootstrap self-test must reject a key the security tool may use.'
require_literal "$BOOTSTRAP_TEST_FILE" 'GitHub Actions run resolved a signing tool through an override' \
  'The signing-bootstrap self-test must prove tool overrides are ignored inside GitHub Actions.'
require_literal "$BOOTSTRAP_TEST_FILE" 'self-test switch with real-looking signing material' \
  'The signing-bootstrap self-test must prove the self-test switch refuses real signing material.'
require_literal "$BOOTSTRAP_TEST_FILE" 'missing unsigned Release archive' \
  'The signing-bootstrap self-test must refuse to sign without the downloaded archive.'

echo "[release-signing-gate-audit] passed"
