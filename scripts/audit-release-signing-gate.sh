#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEME_FILE="${IOS_RELEASE_GATE_AUDIT_SCHEME_FILE:-$ROOT_DIR/fearless.xcodeproj/xcshareddata/xcschemes/fearless.xcscheme}"
WORKFLOW_FILE="${IOS_RELEASE_GATE_AUDIT_WORKFLOW_FILE:-$ROOT_DIR/.github/workflows/codecov.yml}"
RUN_PR_FILE="${IOS_RELEASE_GATE_AUDIT_RUN_PR_FILE:-$ROOT_DIR/scripts/ci/run-pr.sh}"
GATE_FILE="${IOS_RELEASE_GATE_AUDIT_GATE_FILE:-$ROOT_DIR/scripts/ci/run-release-signing-gate.sh}"
BOOTSTRAP_FILE="${IOS_RELEASE_GATE_AUDIT_BOOTSTRAP_FILE:-$ROOT_DIR/scripts/ci/run-release-signing-ci.sh}"
BOOTSTRAP_TEST_FILE="${IOS_RELEASE_GATE_AUDIT_BOOTSTRAP_TEST_FILE:-$ROOT_DIR/scripts/test-release-signing-bootstrap.sh}"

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

for required_file in "$SCHEME_FILE" "$WORKFLOW_FILE" "$RUN_PR_FILE" "$GATE_FILE" "$BOOTSTRAP_FILE" "$BOOTSTRAP_TEST_FILE"; do
  [[ -f "$required_file" ]] || fail "Missing release-signing gate input: $required_file"
done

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
  '          IOS_RELEASE_CERTIFICATE_P12_BASE64: ${{ secrets.IOS_RELEASE_CERTIFICATE_P12_BASE64 }}' \
  '          IOS_RELEASE_CERTIFICATE_PASSWORD: ${{ secrets.IOS_RELEASE_CERTIFICATE_PASSWORD }}' \
  '          IOS_RELEASE_PROVISIONING_PROFILE_BASE64: ${{ secrets.IOS_RELEASE_PROVISIONING_PROFILE_BASE64 }}' \
  '        run: bash ./scripts/ci/run-release-signing-ci.sh'; do
  grep -Fqx "$signed_step_line" <<<"$signed_gate_step" || fail \
    'Trusted GitHub CI must require and bootstrap all ephemeral Release-signing inputs in its protected step.'
done
if grep -Fq 'vars.IOS_RELEASE_SIGNING_REQUIRED' <<<"$signed_gate_step"; then
  fail 'Trusted release CI must not make signed archive validation optional through a repository variable.'
fi

# Dependency code runs in the build job, so signing happens in a separate job
# behind the protected environment, and only a job without dependency code may
# request an OIDC token.
python3 - "$WORKFLOW_FILE" <<'PYTHON'
from pathlib import Path
import re
import sys

text = Path(sys.argv[1]).read_text()


def fail(message):
    raise SystemExit("[release-signing-gate-audit][error] " + message)


def active(block):
    return "\n".join(line for line in block.splitlines() if not line.lstrip().startswith("#"))


def has_oidc(block):
    return re.search(r"^\s+id-token:\s*write\s*$", active(block), re.MULTILINE) is not None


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
signing_job = jobs[signing[0]]
settings = {match.group(1): match.group(2).strip()
            for match in re.finditer(r"^    ([A-Za-z_-]+):(.*)$", active(signing_job), re.MULTILINE)}
required_settings = {
    "environment": "ios-release-signing",
    "needs": "build",
    "if": "${{ github.event_name == 'push' && (github.ref == 'refs/heads/develop' || github.ref == 'refs/heads/master') }}",
}
for key, value in required_settings.items():
    if settings.get(key) != value:
        fail("The signing job must run after the build, for release-branch pushes only, behind the ios-release-signing environment.")
if has_oidc(signing_job):
    fail("The signing job runs dependency code and must not request an OIDC token.")
if "persist-credentials: false" not in active(signing_job):
    fail("The signing job must not keep the checkout token on disk.")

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

require_literal "$GATE_FILE" 'set -euo pipefail' \
  'The release-signing gate must fail on command, variable, or pipeline errors.'
require_literal "$GATE_FILE" "-configuration Release" \
  'The release-signing gate must archive the Release configuration.'
require_literal "$GATE_FILE" "-destination 'generic/platform=iOS'" \
  'The release-signing gate must target a generic iOS device.'
require_literal "$GATE_FILE" '-disableAutomaticPackageResolution' \
  'The release-signing gate must not mutate dependency resolution.'
require_literal "$GATE_FILE" 'archive >"$build_log" 2>&1' \
  'The release-signing gate must create and privately capture a real archive.'
require_literal "$GATE_FILE" '"$CODESIGN_BIN" --verify --deep --strict' \
  'The archived application signature must be strictly verified.'
require_literal "$GATE_FILE" 'profile_matches_release_contract "$embedded_profile"' \
  'The embedded profile must be validated against the production contract.'
wildcard_authorization_call_count="$(
  grep -F -c 'profile_supports_value \' "$GATE_FILE" || true
)"
[[ "$wildcard_authorization_call_count" == "3" ]] ||
  fail 'The embedded profile must authorize both associated domains and CloudKit through the wildcard-aware validator.'
require_literal "$GATE_FILE" '"$value" == "*" || "$value" == "$expected"' \
  'Apple provisioning-profile string wildcards must be recognized exactly.'
require_literal "$GATE_FILE" 'plist_array_contains "$profile" "$key_path" "*"' \
  'Apple provisioning-profile array wildcards must be recognized exactly.'
require_literal "$GATE_FILE" 'Entitlements.beta-reports-active' \
  'The embedded profile must authorize TestFlight beta reporting.'
require_literal "$GATE_FILE" "'beta-reports-active'" \
  'The signed application must carry TestFlight beta reporting.'
require_literal "$GATE_FILE" '[[ "$(plist_value "$profile" '\''Entitlements.beta-reports-active'\'' || true)" == "true" ]]' \
  'The embedded profile beta entitlement must be exactly true.'
require_literal "$GATE_FILE" '[[ "$(plist_value "$signed_entitlements" '\''beta-reports-active'\'' || true)" == "true" ]]' \
  'The signed application beta entitlement must be exactly true.'
require_literal "$GATE_FILE" 'signed_get_task_allow" == "false" && "$profile_get_task_allow" == "false"' \
  'The signed application and profile must both disable development debugging.'
require_literal "$GATE_FILE" 'ProvisionedDevices' \
  'Ad-hoc and development provisioning profiles must be rejected.'
require_literal "$GATE_FILE" 'IOS_RELEASE_EXPECTED_PROFILE_UUID' \
  'Trusted CI must bind the archive to the bootstrapped profile UUID.'
require_literal "$GATE_FILE" 'PROVISIONING_PROFILE_SPECIFIER=$PROFILE_SPECIFIER' \
  'The Release archive command must select the bootstrapped profile explicitly.'
require_literal "$GATE_FILE" 'PrivacyInfo.xcprivacy' \
  'The signed Release archive must contain the privacy manifest.'
require_literal "$GATE_FILE" 'keychain-access-groups' \
  'The signed Release archive must reject unreviewed keychain access groups.'
require_literal "$GATE_FILE" 'Signing material is only partially configured' \
  'Partially configured signing material must fail closed.'
require_literal "$GATE_FILE" 'IOS_RELEASE_SIGNING_REQUIRED' \
  'Trusted CI must be able to require signing material explicitly.'
require_literal "$GATE_FILE" '[[ "${GITHUB_EVENT_NAME:-}" == "push" ]]' \
  'The gate itself must refuse non-push GitHub events before reading signing material.'
require_literal "$GATE_FILE" 'refs/heads/develop|refs/heads/master' \
  'The gate itself must restrict signing-material access to release branches.'
require_literal "$GATE_FILE" 'chmod 600 "$build_log"' \
  'The raw archive log must be private.'
require_literal "$GATE_FILE" '[REDACTED_DIGEST]' \
  'Archive failure diagnostics must redact certificate digests.'
require_literal "$GATE_FILE" 's/(Signing Identity:).*/\1 [REDACTED]/' \
  'Archive failure diagnostics must redact signing identities.'
require_literal "$GATE_FILE" 's/(Provisioning Profile:).*/\1 [REDACTED]/' \
  'Archive failure diagnostics must redact provisioning profile details.'
require_literal "$GATE_FILE" 's/(Certificate:).*/\1 [REDACTED]/' \
  'Archive failure diagnostics must redact certificate details.'

if grep -Eq '(^|[[:space:]])set[[:space:]]+-x|(^|[[:space:]])(printenv|env)([[:space:]]|$)' "$GATE_FILE"; then
  fail 'The release-signing gate must not dump commands or environment variables.'
fi
if grep -Eq '^[[:space:]]*(echo|printf).*(identity_output|find-identity)' "$GATE_FILE"; then
  fail 'The release-signing gate must not print signing identity output.'
fi

require_literal "$BOOTSTRAP_FILE" 'set -euo pipefail' \
  'The signing bootstrap must fail closed on shell errors.'
require_literal "$BOOTSTRAP_FILE" 'GITHUB_EVENT_NAME:-}" == "push"' \
  'The signing bootstrap must reject non-push events before reading secrets.'
require_literal "$BOOTSTRAP_FILE" 'refs/heads/develop|refs/heads/master' \
  'The signing bootstrap must restrict secret use to release branches.'
require_literal "$BOOTSTRAP_FILE" 'IOS_RELEASE_SIGNING_REQUIRED:-}" == "1"' \
  'The signing bootstrap must require literal signed-archive enforcement.'
for secret_name in \
  IOS_RELEASE_CERTIFICATE_P12_BASE64 \
  IOS_RELEASE_CERTIFICATE_PASSWORD \
  IOS_RELEASE_PROVISIONING_PROFILE_BASE64; do
  require_literal "$BOOTSTRAP_FILE" "$secret_name" \
    "The signing bootstrap must consume $secret_name explicitly."
done
require_literal "$BOOTSTRAP_FILE" 'Release-signing secrets are missing' \
  'Missing signing secrets must fail closed.'
require_literal "$BOOTSTRAP_FILE" 'Release-signing secrets are only partially configured' \
  'Partially configured signing secrets must fail closed.'
require_literal "$BOOTSTRAP_FILE" 'if ((configured != 3)); then' \
  'Signing secrets must use an exact all-or-nothing cardinality gate.'
require_literal "$BOOTSTRAP_FILE" 'create-keychain' \
  'The signing bootstrap must create an ephemeral keychain.'
require_literal "$BOOTSTRAP_FILE" 'set-key-partition-list' \
  'The signing bootstrap must constrain imported certificate access.'
require_literal "$BOOTSTRAP_FILE" 'delete-keychain "$keychain_path"' \
  'The signing bootstrap must delete its ephemeral keychain.'
require_literal "$BOOTSTRAP_FILE" 'rm -f -- "$installed_profile"' \
  'The signing bootstrap must remove its installed provisioning profile.'
require_literal "$BOOTSTRAP_FILE" 'unset certificate_base64 profile_base64' \
  'The signing bootstrap must drop encoded signing material before invoking build tools.'
require_literal "$BOOTSTRAP_FILE" 'unset certificate_password' \
  'The signing bootstrap must drop the certificate password immediately after import.'
if grep -Eq '(^|[[:space:]])set[[:space:]]+-x|(^|[[:space:]])(printenv|env)([[:space:]]|$)' "$BOOTSTRAP_FILE"; then
  fail 'The signing bootstrap must not dump commands or environment variables.'
fi
require_literal "$BOOTSTRAP_FILE" '-x -T /usr/bin/codesign' \
  'The signing bootstrap must import the private key non-extractable and trust only codesign with it.'
if grep -Fq -- '-T /usr/bin/security' "$BOOTSTRAP_FILE"; then
  fail 'The signing bootstrap must not let the security tool use the imported private key.'
fi
require_literal "$BOOTSTRAP_FILE" 'rm -f -- "$certificate_file"' \
  'The signing bootstrap must delete the decoded certificate as soon as it is imported.'
github_actions_tools="$(awk '
  !seen && $0 == "if [[ \"${GITHUB_ACTIONS:-false}\" == \"true\" ]]; then" { capture = 1; seen = 1; next }
  capture && /^(elif|else|fi)([[:space:]]|$)/ { exit }
  capture { print }
' "$BOOTSTRAP_FILE")"
for pinned_line in \
  'ROOT_DIR="$SCRIPT_ROOT_DIR"' \
  'GATE="$ROOT_DIR/scripts/ci/run-release-signing-gate.sh"' \
  'SECURITY_BIN="/usr/bin/security"' \
  'PLUTIL_BIN="/usr/bin/plutil"' \
  'BASE64_BIN="/usr/bin/base64"' \
  'OPENSSL_BIN="/usr/bin/openssl"' \
  'unset "$override_name"' \
  'IOS_RELEASE_XCODEBUILD_BIN IOS_RELEASE_CODESIGN_BIN'; do
  grep -Fq -- "$pinned_line" <<<"$github_actions_tools" || fail \
    'Inside GitHub Actions the signing bootstrap must use only the system tools and its own gate, and clear the gate overrides.'
done
if grep -Fq '${IOS_RELEASE_' <<<"$github_actions_tools"; then
  fail 'Inside GitHub Actions the signing bootstrap must not read IOS_RELEASE_* tool overrides.'
fi
fixture_check_line="$(grep -nF '[[ "$certificate_base64" == "$SELF_TEST_MATERIAL_PREFIX"* && "$profile_base64" == "$SELF_TEST_MATERIAL_PREFIX"* ]]' \
  "$BOOTSTRAP_FILE" | head -n 1 | cut -d: -f1 || true)"
first_tool_line="$(grep -nE '\$(SECURITY_BIN|BASE64_BIN|OPENSSL_BIN|PLUTIL_BIN|GATE)([^A-Za-z0-9_]|$)' \
  "$BOOTSTRAP_FILE" | head -n 1 | cut -d: -f1 || true)"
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

echo "[release-signing-gate-audit] passed"
