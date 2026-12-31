#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUDIT="$ROOT_DIR/scripts/audit-ton-production-send-readiness.sh"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ton-send-readiness-test.XXXXXX")"
CASES=0
EXPECTED_CASES=107

cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM

fail() {
  echo "[ton-send-readiness-test][error] $*" >&2
  exit 1
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

make_fixture() {
  local fixture="$1"
  mkdir -p \
    "$fixture/config" \
    "$fixture/docs" \
    "$fixture/fearless/Modules/Send" \
    "$fixture/fearless/Common/Services/ChainRegistry" \
    "$fixture/fearless/Common/Model" \
    "$fixture/scripts/ci" \
    "$fixture/.github/workflows"
  cp "$ROOT_DIR/config/ton-production-send-readiness.json" "$fixture/config/"
  cp "$ROOT_DIR/docs/ton-production-send-readiness.md" "$fixture/docs/"
  cp "$ROOT_DIR/docs/release-checklist.md" "$fixture/docs/"
  cp "$ROOT_DIR/fearless/Modules/Send/SendDependencyContainer.swift" "$fixture/fearless/Modules/Send/"
  cp "$ROOT_DIR/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" "$fixture/fearless/Common/Services/ChainRegistry/"
  cp "$ROOT_DIR/fearless/Common/Model/TonTransferTransactionBuilder.swift" "$fixture/fearless/Common/Model/"
  cp "$ROOT_DIR/fearless/Common/Model/TonSendService.swift" "$fixture/fearless/Common/Model/"
  cp "$ROOT_DIR/fearless/Common/Model/TonAPIRemoteClient.swift" "$fixture/fearless/Common/Model/"
  cp "$ROOT_DIR/fearless/Common/Model/TonKeyDerivation.swift" "$fixture/fearless/Common/Model/"
  cp "$ROOT_DIR/fearless/Common/Model/TonTransferFeeQuote.swift" "$fixture/fearless/Common/Model/"
  [[ ! -d "$ROOT_DIR/docs/evidence" ]] || cp -R "$ROOT_DIR/docs/evidence" "$fixture/docs/"
  cp "$ROOT_DIR/scripts/ci/run-pr.sh" "$fixture/scripts/ci/"
  cp "$ROOT_DIR/.github/workflows/codecov.yml" "$fixture/.github/workflows/"
}

new_fixture() {
  local name="$1"
  local fixture="$TMP_DIR/$name"
  make_fixture "$fixture"
  printf '%s\n' "$fixture"
}

set_json() {
  local manifest="$1"
  local field_path="$2"
  local json_value="$3"
  node - "$manifest" "$field_path" "$json_value" <<'NODE'
const fs = require('node:fs');
const [path, fieldPath, encoded] = process.argv.slice(2);
const value = JSON.parse(encoded);
const document = JSON.parse(fs.readFileSync(path, 'utf8'));
const segments = fieldPath.split('.');
let cursor = document;
for (const segment of segments.slice(0, -1)) cursor = cursor[segment];
cursor[segments.at(-1)] = value;
fs.writeFileSync(path, `${JSON.stringify(document, null, 2)}\n`);
NODE
}

mutate_swift_decoy() {
  local file="$1"
  local scenario="$2"
  node - "$file" "$scenario" <<'NODE'
const fs = require('node:fs');
const [path, scenario] = process.argv.slice(2);
const policy = 'static let production = TonProductionSendReleasePolicy(isEnabled: false)';
const origin = 'static let canonicalAuthenticatedOrigin = URL(string: "https://tonapi.io")!';
const allowlist = 'static let reviewedProductionSendOrigins = [canonicalAuthenticatedOrigin, canonicalTestnetOrigin]';
const testnetOrigin = 'static let canonicalTestnetOrigin = URL(string: "https://testnet.tonapi.io")!';
const enabledPolicy = 'static let production = TonProductionSendReleasePolicy(isEnabled: true)';
const evilOrigin = 'static let canonicalAuthenticatedOrigin = URL(string: "https://evil.example")!';
const expandedAllowlist = 'static let reviewedProductionSendOrigins = [canonicalAuthenticatedOrigin, canonicalTestnetOrigin, URL(string: "https://evil.example")!]';

const mutations = {
  'policy-multiline-string': [policy, `let disabledPolicyDecoy = """
        ${policy}
        """
    ${enabledPolicy}`],
  'policy-raw-string': [policy, `let disabledPolicyDecoy = #"${policy}"#
    ${enabledPolicy}`],
  'policy-raw-multiline-string': [policy, `let disabledPolicyDecoy = #"""
        ${policy}
        """#
    ${enabledPolicy}`],
  'policy-nested-comment': [policy, `/* outer disabled-policy decoy
       /* nested decoy */
       ${policy}
    */
    ${enabledPolicy}`],
  'policy-inactive-false': [policy, `#if false
        ${policy}
    #else
        ${enabledPolicy}
    #endif`],
  'policy-inactive-debug': [policy, `#if DEBUG
        ${policy}
    #else
        ${enabledPolicy}
    #endif`],
  'policy-unterminated-raw-string': [policy, `let disabledPolicyDecoy = #"${policy}
    ${enabledPolicy}`],
  'origin-multiline-string': [origin, `let authenticatedOriginDecoy = """
        ${origin}
        """
    ${evilOrigin}`],
  'origin-raw-string': [origin, `let authenticatedOriginDecoy = #"${origin}"#
    ${evilOrigin}`],
  'origin-raw-multiline-string': [origin, `let authenticatedOriginDecoy = ##"""
        ${origin}
        """##
    ${evilOrigin}`],
  'origin-nested-comment': [origin, `/* outer authenticated-origin decoy
       /* nested decoy */
       ${origin}
    */
    ${evilOrigin}`],
  'origin-inactive-false': [origin, `#if false
        ${origin}
    #else
        ${evilOrigin}
    #endif`],
  'origin-unterminated-nested-comment': [origin, `/* outer authenticated-origin decoy
       /* nested decoy */
       ${origin}
    ${evilOrigin}`],
  'testnet-origin-raw-string': [testnetOrigin, `let testnetOriginDecoy = #"${testnetOrigin}"#
    static let canonicalTestnetOrigin = URL(string: "https://evil.example")!`],
  'allowlist-raw-string': [allowlist, `let reviewedAllowlistDecoy = #"${allowlist}"#
    ${expandedAllowlist}`]
};

const mutation = mutations[scenario];
if (!mutation) throw new Error(`unknown Swift decoy scenario: ${scenario}`);
const [needle, replacement] = mutation;
const source = fs.readFileSync(path, 'utf8');
const first = source.indexOf(needle);
if (first === -1) throw new Error(`Swift mutation marker is missing for ${scenario}`);
if (source.indexOf(needle, first + needle.length) !== -1) {
  throw new Error(`Swift mutation marker is ambiguous for ${scenario}`);
}
fs.writeFileSync(path, source.slice(0, first) + replacement + source.slice(first + needle.length));
NODE
}

expect_failure() {
  local label="$1"
  local fixture="$2"
  local expected="$3"
  local digest output status
  digest="$(sha256_file "$fixture/config/ton-production-send-readiness.json")"
  status=0
  output="$(
    TON_SEND_AUDIT_ROOT="$fixture" \
    TON_SEND_AUDIT_EXPECTED_MANIFEST_SHA256="$digest" \
      bash "$AUDIT" 2>&1
  )" || status=$?
  [[ "$status" -ne 0 ]] || fail "$label unexpectedly passed"
  grep -Fq -- "$expected" <<<"$output" ||
    fail "$label failed for the wrong reason; expected '$expected', got: $output"
  CASES=$((CASES + 1))
  echo "[ton-send-readiness-test] rejected $label"
}

expect_failure_with_digest() {
  local label="$1"
  local fixture="$2"
  local digest="$3"
  local expected="$4"
  local output status=0
  output="$(
    TON_SEND_AUDIT_ROOT="$fixture" \
    TON_SEND_AUDIT_EXPECTED_MANIFEST_SHA256="$digest" \
      bash "$AUDIT" 2>&1
  )" || status=$?
  [[ "$status" -ne 0 ]] || fail "$label unexpectedly passed"
  grep -Fq -- "$expected" <<<"$output" ||
    fail "$label failed for the wrong reason; expected '$expected', got: $output"
  CASES=$((CASES + 1))
  echo "[ton-send-readiness-test] rejected $label"
}

HASH="$(printf 'ab%.0s' {1..32})"
STAGES="unsigned-emulation signed-emulation broadcast on-chain-reconciliation exact-fee-verification recipient-credit-verification"

# Writes an evidence file and names it in the manifest, as a real record would.
record_evidence() {
  local fixture="$1" section="$2" file="$3" text="$4"
  local manifest="$fixture/config/ton-production-send-readiness.json"
  mkdir -p "$fixture/docs/evidence"
  printf '%s\n' "$text" > "$fixture/docs/evidence/$file"
  set_json "$manifest" "$section.evidence" \
    "{\"path\":\"docs/evidence/$file\",\"sha256\":\"$(sha256_file "$fixture/docs/evidence/$file")\",\"recordedAt\":\"2026-12-31\"}"
  set_json "$manifest" "$section.criterionSatisfied" true
}

clear_evidence() {
  local manifest="$1/config/ton-production-send-readiness.json" section
  for section in feeEvidence expiredIntentRecoveryEvidence; do
    set_json "$manifest" "$section.evidence" null
    set_json "$manifest" "$section.criterionSatisfied" false
  done
  set_json "$manifest" missingEvidence \
    '["wallet-v4r2-fee-parity","endpoint-credential-attestation","funded-mainnet-transfer","expired-message-recovery"]'
}

record_everything() {
  local manifest="$1/config/ton-production-send-readiness.json"
  record_evidence "$1" feeEvidence parity.md "fees"
  record_evidence "$1" endpointCredentialEvidence key.md "release-provisioning registry-origin exposure-review"
  record_evidence "$1" fundedMainnetEvidence transfer.md "$STAGES $HASH"
  record_evidence "$1" expiredIntentRecoveryEvidence recovery.md "recovery"
  set_json "$manifest" fundedMainnetEvidence.transactionHash "\"$HASH\""
  set_json "$manifest" missingEvidence '[]'
  set_json "$manifest" releaseEvidenceBundle '{"reviewers":["A. Reviewer"],"reviewedAt":"2026-12-31","allCriteriaSatisfied":true}'
}

enable_switch() {
  local manifest="$1/config/ton-production-send-readiness.json"
  set_json "$manifest" status '"ready"'
  set_json "$manifest" releaseEnabled true
  set_json "$manifest" runtimeGuard.productionInitializer '"isEnabled: true"'
  perl -0pi -e 's/static let production = TonProductionSendReleasePolicy\(isEnabled: false\)/static let production = TonProductionSendReleasePolicy(isEnabled: true)/' \
    "$1/fearless/Modules/Send/SendDependencyContainer.swift"
  perl -0pi -e 's/Status: \*\*BLOCKED \/ fail closed\*\*\./Status: **READY**./' "$1/docs/ton-production-send-readiness.md"
}

accept() {
  local label="$1" fixture="$2"
  TON_SEND_AUDIT_ROOT="$fixture" \
  TON_SEND_AUDIT_EXPECTED_MANIFEST_SHA256="$(sha256_file "$fixture/config/ton-production-send-readiness.json")" \
    bash "$AUDIT" >/dev/null || fail "$label was rejected"
  CASES=$((CASES + 1))
  echo "[ton-send-readiness-test] accepted $label"
}

baseline="$(new_fixture baseline)"
TON_SEND_AUDIT_ROOT="$baseline" bash "$AUDIT" >/dev/null ||
  fail "valid blocked baseline was rejected"
CASES=$((CASES + 1))
echo "[ton-send-readiness-test] accepted valid blocked baseline"

fixture="$(new_fixture release-enabled)"
set_json "$fixture/config/ton-production-send-readiness.json" releaseEnabled true
expect_failure "release-enabled manifest" "$fixture" "releaseEnabled must remain false"

fixture="$(new_fixture ready-status)"
set_json "$fixture/config/ton-production-send-readiness.json" status '"ready"'
expect_failure "ready status claim" "$fixture" "status must remain blocked"

fixture="$(new_fixture runtime-initializer-enabled)"
set_json "$fixture/config/ton-production-send-readiness.json" runtimeGuard.productionInitializer '"isEnabled: true"'
expect_failure "enabled manifest runtime initializer" "$fixture" "production initializer must follow releaseEnabled"

fixture="$(new_fixture runtime-override)"
set_json "$fixture/config/ton-production-send-readiness.json" runtimeGuard.runtimeOverrideAllowed true
expect_failure "runtime override claim" "$fixture" "runtime override must remain forbidden"

fixture="$(new_fixture unsigned-endpoint)"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.unsignedEndpoint '"/v2/wallet/emulate"'
expect_failure "unsigned endpoint drift" "$fixture" "unsigned emulation endpoint drifted"

fixture="$(new_fixture signed-endpoint)"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.signedEndpoint '"/v2/traces/emulate"'
expect_failure "signed endpoint drift" "$fixture" "signed emulation endpoint drifted"

fixture="$(new_fixture wallet-version)"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.walletVersion '"Wallet V5R1"'
expect_failure "wallet version drift" "$fixture" "fee evidence wallet version drifted"

fixture="$(new_fixture credential-origin)"
set_json "$fixture/config/ton-production-send-readiness.json" endpointCredentialEvidence.requiredOrigin '"https://evil.example"'
expect_failure "authenticated origin drift" "$fixture" "required authenticated origin drifted"

fixture="$(new_fixture funded-criterion)"
set_json "$fixture/config/ton-production-send-readiness.json" fundedMainnetEvidence.criterionSatisfied true
expect_failure "funded criterion claim" "$fixture" "funded mainnet criterion must remain unsatisfied without evidence"

fixture="$(new_fixture fee-criterion)"
clear_evidence "$fixture"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.criterionSatisfied true
expect_failure "fee criterion claim" "$fixture" "fee parity criterion must remain unsatisfied without evidence"

fixture="$(new_fixture credential-criterion)"
set_json "$fixture/config/ton-production-send-readiness.json" endpointCredentialEvidence.criterionSatisfied true
expect_failure "credential criterion claim" "$fixture" "endpoint credential criterion must remain unsatisfied without evidence"

fixture="$(new_fixture recovery-criterion)"
clear_evidence "$fixture"
set_json "$fixture/config/ton-production-send-readiness.json" expiredIntentRecoveryEvidence.criterionSatisfied true
expect_failure "recovery criterion claim" "$fixture" "expired-message recovery criterion must remain unsatisfied without evidence"

fixture="$(new_fixture evidence-in-words)"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.evidence '"reviewed"'
expect_failure "evidence claimed in words" "$fixture" "fee parity evidence must be an object"

fixture="$(new_fixture evidence-outside)"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.evidence '{"path":"docs/evidence/../../secret.md","sha256":"0000000000000000000000000000000000000000000000000000000000000000","recordedAt":"2026-12-31"}'
expect_failure "evidence outside the repository" "$fixture" "fee parity evidence must be a file in docs/evidence"

fixture="$(new_fixture evidence-missing)"
record_evidence "$fixture" feeEvidence parity.md "fees"
rm "$fixture/docs/evidence/parity.md"
expect_failure "missing evidence file" "$fixture" "fee parity evidence file is missing or is not a regular file"

fixture="$(new_fixture evidence-symlink)"
record_evidence "$fixture" feeEvidence parity.md "fees"
mv "$fixture/docs/evidence/parity.md" "$fixture/docs/evidence/other.md"
ln -s other.md "$fixture/docs/evidence/parity.md"
expect_failure "symlinked evidence file" "$fixture" "fee parity evidence file is missing or is not a regular file"

fixture="$(new_fixture evidence-changed)"
record_evidence "$fixture" feeEvidence parity.md "fees"
printf "more\n" >> "$fixture/docs/evidence/parity.md"
expect_failure "evidence changed after its record" "$fixture" "fee parity evidence file changed after it was recorded"

fixture="$(new_fixture evidence-date)"
record_evidence "$fixture" feeEvidence parity.md "fees"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.evidence.recordedAt '"2026-02-31"'
expect_failure "evidence without a real date" "$fixture" "fee parity evidence needs the date it was recorded"

fixture="$(new_fixture evidence-unclaimed)"
record_evidence "$fixture" feeEvidence parity.md "fees"
set_json "$fixture/config/ton-production-send-readiness.json" feeEvidence.criterionSatisfied false
expect_failure "recorded evidence without its criterion" "$fixture" "fee parity evidence is recorded, so its criterion must say so"

fixture="$(new_fixture credential-attestations)"
set_json "$fixture/config/ton-production-send-readiness.json" endpointCredentialEvidence.requiredAttestations '["registry-origin"]'
expect_failure "dropped credential attestation" "$fixture" "endpoint credential attestations drifted"

fixture="$(new_fixture credential-incomplete)"
record_evidence "$fixture" endpointCredentialEvidence key.md "release-provisioning registry-origin"
expect_failure "incomplete credential attestation" "$fixture" "endpoint credential evidence does not cover exposure-review"

fixture="$(new_fixture funded-hash)"
set_json "$fixture/config/ton-production-send-readiness.json" fundedMainnetEvidence.transactionHash '"0000000000000000000000000000000000000000000000000000000000000000"'
expect_failure "placeholder funded transaction hash" "$fixture" "no funded-mainnet transaction hash may be claimed without evidence"

fixture="$(new_fixture funded-stages)"
set_json "$fixture/config/ton-production-send-readiness.json" fundedMainnetEvidence.requiredStages '["broadcast"]'
expect_failure "incomplete funded evidence stages" "$fixture" "funded mainnet required stages drifted"

fixture="$(new_fixture funded-no-hash)"
record_evidence "$fixture" fundedMainnetEvidence transfer.md "$STAGES"
expect_failure "funded evidence without a hash" "$fixture" "funded mainnet evidence needs the transaction hash"

fixture="$(new_fixture funded-other-hash)"
record_evidence "$fixture" fundedMainnetEvidence transfer.md "$STAGES"
set_json "$fixture/config/ton-production-send-readiness.json" fundedMainnetEvidence.transactionHash "\"$HASH\""
expect_failure "funded evidence for another transaction" "$fixture" "funded mainnet evidence does not name its transaction"

fixture="$(new_fixture funded-no-credit)"
record_evidence "$fixture" fundedMainnetEvidence transfer.md "${STAGES/recipient-credit-verification/} $HASH"
set_json "$fixture/config/ton-production-send-readiness.json" fundedMainnetEvidence.transactionHash "\"$HASH\""
expect_failure "funded evidence without the recipient credit" "$fixture" "funded mainnet evidence does not cover recipient-credit-verification"

fixture="$(new_fixture selected-procedure)"
set_json "$fixture/config/ton-production-send-readiness.json" expiredIntentRecoveryEvidence.selectedProcedure '"quarantine"'
expect_failure "unselected recovery procedure" "$fixture" "expired-intent recovery procedure drifted"

fixture="$(new_fixture missing-list)"
set_json "$fixture/config/ton-production-send-readiness.json" missingEvidence '[]'
expect_failure "hidden missing evidence" "$fixture" "list of missing evidence drifted"

fixture="$(new_fixture evidence-reviewers)"
set_json "$fixture/config/ton-production-send-readiness.json" releaseEvidenceBundle.reviewers '["A. Reviewer"]'
set_json "$fixture/config/ton-production-send-readiness.json" releaseEvidenceBundle.reviewedAt '"2026-12-31"'
expect_failure "review of incomplete evidence" "$fixture" "incomplete release evidence cannot have been reviewed"

fixture="$(new_fixture all-criteria)"
set_json "$fixture/config/ton-production-send-readiness.json" releaseEvidenceBundle.allCriteriaSatisfied true
expect_failure "all-criteria claim" "$fixture" "release evidence bundle must remain incomplete"

# Everything recorded and reviewed, with the switch on: the only state that may ship it.
fixture="$(new_fixture enabled)"
record_everything "$fixture"
enable_switch "$fixture"
accept "complete evidence with the switch on" "$fixture"

fixture="$(new_fixture complete-but-off)"
record_everything "$fixture"
accept "complete evidence with the switch still off" "$fixture"

fixture="$(new_fixture enabled-unreviewed)"
record_everything "$fixture"
enable_switch "$fixture"
set_json "$fixture/config/ton-production-send-readiness.json" releaseEvidenceBundle.reviewers '[]'
set_json "$fixture/config/ton-production-send-readiness.json" releaseEvidenceBundle.reviewedAt null
set_json "$fixture/config/ton-production-send-readiness.json" releaseEvidenceBundle.allCriteriaSatisfied false
expect_failure "enabled switch without a review" "$fixture" "releaseEnabled must remain false: missing review"

for section in feeEvidence:wallet-v4r2-fee-parity endpointCredentialEvidence:endpoint-credential-attestation \
  fundedMainnetEvidence:funded-mainnet-transfer expiredIntentRecoveryEvidence:expired-message-recovery; do
  fixture="$(new_fixture "enabled-without-${section%%:*}")"
  record_everything "$fixture"
  enable_switch "$fixture"
  set_json "$fixture/config/ton-production-send-readiness.json" "${section%%:*}.evidence" null
  set_json "$fixture/config/ton-production-send-readiness.json" "${section%%:*}.criterionSatisfied" false
  set_json "$fixture/config/ton-production-send-readiness.json" fundedMainnetEvidence.transactionHash \
    "$([[ "$section" == funded* ]] && echo null || echo "\"$HASH\"")"
  set_json "$fixture/config/ton-production-send-readiness.json" missingEvidence "[\"${section##*:}\"]"
  set_json "$fixture/config/ton-production-send-readiness.json" releaseEvidenceBundle \
    '{"reviewers":[],"reviewedAt":null,"allCriteriaSatisfied":false}'
  expect_failure "enabled switch without ${section##*:}" "$fixture" "releaseEnabled must remain false: missing ${section##*:}"
done

fixture="$(new_fixture enabled-manifest-only)"
record_everything "$fixture"
enable_switch "$fixture"
cp "$ROOT_DIR/fearless/Modules/Send/SendDependencyContainer.swift" "$fixture/fearless/Modules/Send/"
expect_failure "enabled manifest with a disabled policy" "$fixture" "TON production policy must have exactly one active true initializer"

fixture="$(new_fixture enabled-document)"
record_everything "$fixture"
enable_switch "$fixture"
cp "$ROOT_DIR/docs/ton-production-send-readiness.md" "$fixture/docs/"
expect_failure "enabled switch with a blocked document" "$fixture" "TON readiness status"

fixture="$(new_fixture unknown-key)"
set_json "$fixture/config/ton-production-send-readiness.json" unexpected '"decoy"'
expect_failure "unknown manifest key" "$fixture" "top-level manifest keys drifted"

fixture="$(new_fixture invalid-json)"
printf '{invalid\n' > "$fixture/config/ton-production-send-readiness.json"
expect_failure "invalid JSON" "$fixture" "invalid readiness JSON"

fixture="$(new_fixture oversized-json)"
dd if=/dev/zero bs=33000 count=1 2>/dev/null | tr '\0' ' ' >> "$fixture/config/ton-production-send-readiness.json"
expect_failure "oversized manifest" "$fixture" "readiness manifest exceeds 32 KiB"

fixture="$(new_fixture digest-mismatch)"
set_json "$fixture/config/ton-production-send-readiness.json" assessedAt '"2026-12-30"'
expect_failure_with_digest "unpinned manifest mutation" "$fixture" \
  "$(sha256_file "$ROOT_DIR/config/ton-production-send-readiness.json")" \
  "readiness manifest digest mismatch"

fixture="$(new_fixture invalid-expected-digest)"
expect_failure_with_digest "invalid expected digest" "$fixture" "NOT-A-DIGEST" \
  "expected manifest digest must be exactly 64 lowercase hexadecimal characters"

fixture="$(new_fixture manifest-symlink)"
rm "$fixture/config/ton-production-send-readiness.json"
ln -s ../docs/ton-production-send-readiness.md "$fixture/config/ton-production-send-readiness.json"
expect_failure_with_digest "symlinked manifest" "$fixture" \
  "$(printf '0%.0s' {1..64})" \
  "required regular file is missing or is a symlink"

fixture="$(new_fixture document-symlink)"
rm "$fixture/docs/ton-production-send-readiness.md"
ln -s release-checklist.md "$fixture/docs/ton-production-send-readiness.md"
expect_failure "symlinked readiness document" "$fixture" "required regular file is missing or is a symlink"

fixture="$(new_fixture document-status)"
perl -0pi -e 's/Status: \*\*BLOCKED \/ fail closed\*\*\./Status: READY./' "$fixture/docs/ton-production-send-readiness.md"
expect_failure "removed blocked document status" "$fixture" "blocked TON readiness status"

fixture="$(new_fixture document-replacement)"
perl -0pi -e 's/reviewed and attested local-TVM or quote mechanism/local fallback/' "$fixture/docs/ton-production-send-readiness.md"
expect_failure "weakened replacement documentation" "$fixture" "reviewed attested replacement requirement"

fixture="$(new_fixture checklist-command)"
perl -0pi -e 's/bash \.\/scripts\/test-ton-production-send-readiness-audit\.sh && bash \.\/scripts\/audit-ton-production-send-readiness\.sh/echo skipped-ton-gate/' "$fixture/docs/release-checklist.md"
expect_failure "removed release-checklist command" "$fixture" "release-checklist TON readiness command"

fixture="$(new_fixture checklist-parity)"
perl -0pi -e 's/exact fee parity with the corresponding signed Wallet V4R2/fees are assumed to match/' "$fixture/docs/release-checklist.md"
expect_failure "weakened checklist fee parity" "$fixture" "release-checklist exact fee parity requirement"

fixture="$(new_fixture checklist-finality)"
perl -0pi -e 's/finalized-chain absence proof or explicit audited quarantine/local timeout/' "$fixture/docs/release-checklist.md"
expect_failure "weakened checklist recovery" "$fixture" "release-checklist finalized-absence or quarantine requirement"

fixture="$(new_fixture run-pr-self-test)"
perl -0pi -e 's/bash "\$WORKSPACE_DIR\/scripts\/test-ton-production-send-readiness-audit\.sh"/echo removed-ton-self-test/' "$fixture/scripts/ci/run-pr.sh"
expect_failure "removed PR CI self-test" "$fixture" "PR CI TON readiness adversarial self-test"

fixture="$(new_fixture run-pr-audit)"
perl -0pi -e 's/bash "\$WORKSPACE_DIR\/scripts\/audit-ton-production-send-readiness\.sh"/echo removed-ton-audit/' "$fixture/scripts/ci/run-pr.sh"
expect_failure "removed PR CI audit" "$fixture" "PR CI TON readiness audit"

fixture="$(new_fixture workflow-self-test)"
perl -0pi -e 's/bash \.\/scripts\/test-ton-production-send-readiness-audit\.sh/echo removed-ton-self-test/' "$fixture/.github/workflows/codecov.yml"
expect_failure "removed GitHub CI self-test" "$fixture" "GitHub CI TON readiness adversarial self-test"

fixture="$(new_fixture workflow-audit)"
perl -0pi -e 's/bash \.\/scripts\/audit-ton-production-send-readiness\.sh/echo removed-ton-audit/' "$fixture/.github/workflows/codecov.yml"
expect_failure "removed GitHub CI audit" "$fixture" "GitHub CI TON readiness audit"

fixture="$(new_fixture production-policy-enabled)"
perl -0pi -e 's/static let production = TonProductionSendReleasePolicy\(isEnabled: false\)/static let production = TonProductionSendReleasePolicy(isEnabled: true)/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "enabled Swift production policy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture public-policy-initializer)"
perl -0pi -e 's/private init\(isEnabled: Bool\)/init(isEnabled: Bool)/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "public Swift policy initializer" "$fixture" "TON release-policy initializer must remain private"

fixture="$(new_fixture escaped-debug-policy)"
perl -0pi -e 's/#if DEBUG\n        static let enabledForTests/#if RELEASE\n        static let enabledForTests/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "test policy outside DEBUG" "$fixture" "TON enabledForTests policy escaped the DEBUG block"

fixture="$(new_fixture comment-decoy-policy)"
perl -0pi -e 's/static let production = TonProductionSendReleasePolicy\(isEnabled: false\)/\/\/ static let production = TonProductionSendReleasePolicy(isEnabled: false)\n    static let production = TonProductionSendReleasePolicy(isEnabled: true)/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "comment-decoy disabled policy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture multiline-string-policy-decoy)"
mutate_swift_decoy "$fixture/fearless/Modules/Send/SendDependencyContainer.swift" policy-multiline-string
expect_failure "multiline-string disabled-policy decoy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture raw-string-policy-decoy)"
mutate_swift_decoy "$fixture/fearless/Modules/Send/SendDependencyContainer.swift" policy-raw-string
expect_failure "raw-string disabled-policy decoy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture raw-multiline-policy-decoy)"
mutate_swift_decoy "$fixture/fearless/Modules/Send/SendDependencyContainer.swift" policy-raw-multiline-string
expect_failure "raw-multiline-string disabled-policy decoy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture nested-comment-policy-decoy)"
mutate_swift_decoy "$fixture/fearless/Modules/Send/SendDependencyContainer.swift" policy-nested-comment
expect_failure "nested-comment disabled-policy decoy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture inactive-false-policy-decoy)"
mutate_swift_decoy "$fixture/fearless/Modules/Send/SendDependencyContainer.swift" policy-inactive-false
expect_failure "inactive-false disabled-policy decoy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture inactive-debug-policy-decoy)"
mutate_swift_decoy "$fixture/fearless/Modules/Send/SendDependencyContainer.swift" policy-inactive-debug
expect_failure "inactive-DEBUG disabled-policy decoy" "$fixture" "TON production policy must have exactly one active false initializer"

fixture="$(new_fixture unterminated-raw-policy-decoy)"
mutate_swift_decoy "$fixture/fearless/Modules/Send/SendDependencyContainer.swift" policy-unterminated-raw-string
expect_failure "unterminated raw policy string" "$fixture" "unterminated Swift string literal"

fixture="$(new_fixture canonical-origin-source)"
perl -0pi -e 's#https://tonapi\.io#https://evil.example#' "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
expect_failure "source canonical-origin drift" "$fixture" "canonical authenticated TonAPI origin drifted"

fixture="$(new_fixture multiline-string-origin-decoy)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" origin-multiline-string
expect_failure "multiline-string authenticated-origin decoy" "$fixture" "canonical authenticated TonAPI origin drifted"

fixture="$(new_fixture raw-string-origin-decoy)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" origin-raw-string
expect_failure "raw-string authenticated-origin decoy" "$fixture" "canonical authenticated TonAPI origin drifted"

fixture="$(new_fixture raw-multiline-origin-decoy)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" origin-raw-multiline-string
expect_failure "raw-multiline-string authenticated-origin decoy" "$fixture" "canonical authenticated TonAPI origin drifted"

fixture="$(new_fixture nested-comment-origin-decoy)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" origin-nested-comment
expect_failure "nested-comment authenticated-origin decoy" "$fixture" "canonical authenticated TonAPI origin drifted"

fixture="$(new_fixture inactive-origin-decoy)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" origin-inactive-false
expect_failure "inactive-branch authenticated-origin decoy" "$fixture" "canonical authenticated TonAPI origin drifted"

fixture="$(new_fixture unterminated-origin-comment)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" origin-unterminated-nested-comment
expect_failure "unterminated nested origin comment" "$fixture" "unterminated nested block comment"

fixture="$(new_fixture expanded-origin-allowlist)"
perl -0pi -e 's/\[canonicalAuthenticatedOrigin, canonicalTestnetOrigin\]/[canonicalAuthenticatedOrigin, canonicalTestnetOrigin, URL(string: "https:\/\/evil.example")!]/' "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
expect_failure "expanded send-origin allowlist" "$fixture" "reviewed TonAPI send-origin allowlist drifted"

fixture="$(new_fixture raw-string-allowlist-decoy)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" allowlist-raw-string
expect_failure "raw-string reviewed-allowlist decoy" "$fixture" "reviewed TonAPI send-origin allowlist drifted"

fixture="$(new_fixture credential-length)"
perl -0pi -e 's/bytes\.count <= 4096/bytes.count <= 8192/' "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
expect_failure "relaxed credential length" "$fixture" "TonAPI release credential validation contract drifted"

fixture="$(new_fixture credential-ascii)"
perl -0pi -e 's/\(0x21 \.\.\. 0x7E\)/\(0x20 ... 0x7E\)/' "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
expect_failure "credential whitespace acceptance" "$fixture" "TonAPI release credential validation contract drifted"

fixture="$(new_fixture credential-origin-binding)"
perl -0pi -e 's/usesAuthorization && Self\.isReviewedProductionSendServerURL\(tonAPIURL\)/Self.isReviewedProductionSendServerURL(tonAPIURL)/' "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
expect_failure "missing credential/origin binding" "$fixture" "TonAPI signed-operation credential/origin binding drifted"

fixture="$(new_fixture unsigned-signature-check)"
perl -0pi -e 's/ignore_signature_check: true/ignore_signature_check: false/' "$fixture/fearless/Common/Model/TonAPIRemoteClient.swift"
expect_failure "unsigned emulation signature-bypass drift" "$fixture" "TonAPI unsigned signature-bypass emulation seam drifted"

fixture="$(new_fixture signed-endpoint-guard)"
perl -0pi -e 's/(func emulateSigned\([\s\S]{0,300}?)try requireTrustedSignedOperationEndpoint\(\)/$1/' "$fixture/fearless/Common/Model/TonAPIRemoteClient.swift"
expect_failure "removed signed-emulation endpoint guard" "$fixture" "TonAPI signed Wallet V4R2 emulation seam drifted"

fixture="$(new_fixture signed-fee-drift)"
perl -0pi -e 's/!feeQuote\.covers\(signedFeeNanotons: emulation\.totalFeeNanotons\)/feeQuote.covers(signedFeeNanotons: emulation.totalFeeNanotons)/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "reversed signed fee-drift guard" "$fixture" "signed-emulation fee drift must fail closed"

fixture="$(new_fixture wide-fee-allowance)"
perl -0pi -e 's/maximumFeeIncreaseDivisor: UInt64 = 100/maximumFeeIncreaseDivisor: UInt64 = 10/' "$fixture/fearless/Common/Model/TonTransferFeeQuote.swift"
expect_failure "widened fee allowance" "$fixture" "signed-emulation fee may exceed its quote by at most one hundredth"

fixture="$(new_fixture unbounded-fee)"
perl -0pi -e 's/signedFeeNanotons - feeNanotons <= feeNanotons \/ Self\.maximumFeeIncreaseDivisor/true/' "$fixture/fearless/Common/Model/TonTransferFeeQuote.swift"
expect_failure "unbounded signed fee" "$fixture" "signed-emulation fee may exceed its quote by at most one hundredth"

fixture="$(new_fixture renewed-quote-any-fee)"
perl -0pi -e 's/reviewed\.covers\(signedFeeNanotons: renewed\.feeNanotons\)/true/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "renewed quote with any fee" "$fixture" "a renewed quote must match the reviewed payment, wallet state and fee"

fixture="$(new_fixture renewed-quote-any-state)"
perl -0pi -e 's/renewed\.walletState == reviewed\.walletState/true/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "renewed quote with another wallet state" "$fixture" "a renewed quote must match the reviewed payment, wallet state and fee"

fixture="$(new_fixture replaced-without-lookup)"
perl -0pi -e 's/lookUp == \.notFound/true/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "expired message replaced without a look-up" "$fixture" "an expired TON message may be replaced only when the chain proves that it was not sent"

fixture="$(new_fixture unswitched-derived-account)"
perl -0pi -e 's/guard TonProductionSendReleasePolicy\.production\.isEnabled else/guard true else/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "derived account around the switch" "$fixture" "TON Release send without a native account must obey the production policy"

fixture="$(new_fixture unsigned-builder)"
perl -0pi -e 's/static func buildForFeeEstimation\(/static func buildAdvisoryEstimate\(/' "$fixture/fearless/Common/Model/TonTransferTransactionBuilder.swift"
expect_failure "removed unsigned Wallet V4R2 builder" "$fixture" "Wallet V4R2 unsigned fee-estimation builder drifted"

fixture="$(new_fixture insecure-testnet-origin)"
perl -0pi -e 's#https://testnet\.tonapi\.io#http://testnet.tonapi.io#' "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
expect_failure "insecure testnet endpoint" "$fixture" "canonical testnet TonAPI origin drifted"

fixture="$(new_fixture raw-string-testnet-origin-decoy)"
mutate_swift_decoy "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift" testnet-origin-raw-string
expect_failure "raw-string testnet-origin decoy" "$fixture" "canonical testnet TonAPI origin drifted"

fixture="$(new_fixture missing-testnet-allowlist)"
perl -0pi -e 's/\[canonicalAuthenticatedOrigin, canonicalTestnetOrigin\]/[canonicalAuthenticatedOrigin]/' "$fixture/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
expect_failure "removed released testnet support" "$fixture" "reviewed TonAPI send-origin allowlist drifted"

fixture="$(new_fixture unqualified-legacy-entry)"
perl -0pi -e 's/wallet\.legacyTonAccount == nil/false/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "unqualified legacy entry" "$fixture" "legacy TON entry guard must exclude unqualified accounts"

fixture="$(new_fixture unqualified-legacy-factory)"
perl -0pi -e 's/tonSendReleasePolicy\.isEnabled \|\| wallet\.legacyTonAccount != nil/tonSendReleasePolicy.isEnabled || true/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "unqualified legacy factory" "$fixture" "legacy TON factory guard must exclude unqualified accounts"

fixture="$(new_fixture wrong-entry-network)"
perl -0pi -e 's/TonChainSelection\.network\(for: chainAsset\.chain\) != \.testnet/TonChainSelection.network(for: chainAsset.chain) != .mainnet/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "mainnet entry exception" "$fixture" "legacy TON entry guard must exclude unqualified accounts"

fixture="$(new_fixture wrong-factory-network)"
perl -0pi -e 's/guard network == \.testnet/guard network == .mainnet/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "mainnet factory exception" "$fixture" "legacy TON factory guard must exclude unqualified accounts"

fixture="$(new_fixture wrong-factory-origin)"
perl -0pi -e 's/reviewedSendNetwork\(for: factory\.serverURL\) == network/reviewedSendNetwork(for: factory.serverURL) != network/' "$fixture/fearless/Modules/Send/SendDependencyContainer.swift"
expect_failure "wrong factory origin" "$fixture" "TON factory must bind the selected chain to its reviewed network"

fixture="$(new_fixture wrong-journal-origin)"
perl -0pi -e 's/requireNetworkOrigin\(\.testnet\)/requireNetworkOrigin(.mainnet)/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "wrong journal origin" "$fixture" "TON testnet requires the reviewed testnet origin before journal access"

fixture="$(new_fixture mismatched-legacy-request-key)"
perl -0pi -e 's/nativeAccount\.publicKey == request\.publicKey/nativeAccount.publicKey != request.publicKey/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "mismatched legacy request key" "$fixture" "legacy TON Release send must bind the exact native public key and address"

fixture="$(new_fixture unchecked-legacy-signing-key)"
perl -0pi -e 's/try legacyAccount\.validatedPrivateKey\(key\)/key/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "unchecked legacy signing key" "$fixture" "legacy TON send must validate the original native signing key"

fixture="$(new_fixture unsupported-legacy-contract)"
perl -0pi -e 's/contractVersion == "v4R2"/contractVersion == "v5R1"/' "$fixture/fearless/Common/Model/TonKeyDerivation.swift"
expect_failure "unqualified legacy contract" "$fixture" "legacy TON identity must bind the released V4R2 contract and address"

fixture="$(new_fixture legacy-address-mismatch)"
perl -0pi -e 's/try address\.hash == TonAddressCodec/try address.hash != TonAddressCodec/' "$fixture/fearless/Common/Model/TonKeyDerivation.swift"
expect_failure "legacy address mismatch" "$fixture" "legacy TON identity must bind the released V4R2 contract and address"

fixture="$(new_fixture parenthesized-legacy-address)"
perl -0pi -e 's/try address\.hash == TonAddressCodec\.v4R2AccountHash\(publicKey: publicKey\)/address.hash == (try TonAddressCodec.v4R2AccountHash(publicKey: publicKey))/' "$fixture/fearless/Common/Model/TonKeyDerivation.swift"
grep -Fq 'address.hash == (try TonAddressCodec.v4R2AccountHash(publicKey: publicKey))' "$fixture/fearless/Common/Model/TonKeyDerivation.swift" ||
  fail "parenthesized legacy address fixture was not applied"
TON_SEND_AUDIT_ROOT="$fixture" bash "$AUDIT" >/dev/null ||
  fail "equivalent parenthesized legacy address comparison was rejected"
CASES=$((CASES + 1))
echo "[ton-send-readiness-test] accepted parenthesized legacy address comparison"
perl -0pi -e 's/address\.hash == \(try TonAddressCodec/address.hash != (try TonAddressCodec/' "$fixture/fearless/Common/Model/TonKeyDerivation.swift"
expect_failure "parenthesized legacy address mismatch" "$fixture" "legacy TON identity must bind the released V4R2 contract and address"

fixture="$(new_fixture legacy-public-suffix-mismatch)"
perl -0pi -e 's/secret\.suffix\(32\) == publicKey/secret.suffix(32) != publicKey/g' "$fixture/fearless/Common/Model/TonKeyDerivation.swift"
expect_failure "legacy key suffix mismatch" "$fixture" "legacy TON private key must match both seed-derived and stored public keys"

fixture="$(new_fixture legacy-private-seed-mismatch)"
perl -0pi -e 's/rawRepresentation: secret\.prefix\(32\)/rawRepresentation: secret.suffix(32)/' "$fixture/fearless/Common/Model/TonKeyDerivation.swift"
expect_failure "legacy private seed mismatch" "$fixture" "legacy TON private key must match both seed-derived and stored public keys"

fixture="$(new_fixture missing-tonconnect-network-binding)"
perl -0pi -e 's/(func sendTonConnect\([\s\S]{0,600}?)try requireNetworkOrigin\(request\.network\)/$1/' "$fixture/fearless/Common/Model/TonSendService.swift"
expect_failure "missing TonConnect network binding" "$fixture" "legacy TonConnect must bind its explicit network and native account"

if ((CASES != EXPECTED_CASES)); then
  fail "executed $CASES fixtures; expected exactly $EXPECTED_CASES"
fi
echo "[ton-send-readiness-test] all $CASES fixtures passed"
