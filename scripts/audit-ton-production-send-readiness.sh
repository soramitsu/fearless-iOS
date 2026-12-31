#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="${TON_SEND_AUDIT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
MANIFEST="$ROOT_DIR/config/ton-production-send-readiness.json"
DOC="$ROOT_DIR/docs/ton-production-send-readiness.md"
RELEASE_CHECKLIST="$ROOT_DIR/docs/release-checklist.md"
SEND_CONTAINER="$ROOT_DIR/fearless/Modules/Send/SendDependencyContainer.swift"
CHAIN_REGISTRY="$ROOT_DIR/fearless/Common/Services/ChainRegistry/ChainRegistry.swift"
TON_BUILDER="$ROOT_DIR/fearless/Common/Model/TonTransferTransactionBuilder.swift"
TON_SERVICE="$ROOT_DIR/fearless/Common/Model/TonSendService.swift"
TON_REMOTE="$ROOT_DIR/fearless/Common/Model/TonAPIRemoteClient.swift"
TON_KEYS="$ROOT_DIR/fearless/Common/Model/TonKeyDerivation.swift"
TON_QUOTE="$ROOT_DIR/fearless/Common/Model/TonTransferFeeQuote.swift"
RUN_PR="$ROOT_DIR/scripts/ci/run-pr.sh"
WORKFLOW="$ROOT_DIR/.github/workflows/codecov.yml"
EXPECTED_MANIFEST_SHA256="${TON_SEND_AUDIT_EXPECTED_MANIFEST_SHA256:-6244a07ed2cc041bf452af1d2799fbb76991688242a7bd5ec5e5e2adb8d207a9}"

fail() {
  echo "[ton-send-readiness][ios][error] $*" >&2
  exit 1
}

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

require_file() {
  local path="$1"
  [[ -f "$path" && ! -L "$path" ]] ||
    fail "required regular file is missing or is a symlink: ${path#"$ROOT_DIR/"}"
}

require_fixed() {
  local path="$1"
  local marker="$2"
  local label="$3"
  grep -Fq -- "$marker" "$path" || fail "$label is missing from ${path#"$ROOT_DIR/"}"
}

require_active_line() {
  local path="$1"
  local expected="$2"
  local label="$3"
  awk -v expected="$expected" '
    {
      line = $0
      sub(/^[[:space:]]*/, "", line)
      sub(/[[:space:]]*$/, "", line)
      if (line == expected) found = 1
    }
    END { exit found ? 0 : 1 }
  ' "$path" || fail "$label is missing from ${path#"$ROOT_DIR/"}"
}

for path in \
  "$MANIFEST" "$DOC" "$RELEASE_CHECKLIST" "$SEND_CONTAINER" \
  "$CHAIN_REGISTRY" "$TON_BUILDER" "$TON_SERVICE" "$TON_REMOTE" "$TON_KEYS" "$TON_QUOTE" "$RUN_PR" "$WORKFLOW"; do
  require_file "$path"
done

manifest_bytes="$(wc -c < "$MANIFEST" | tr -d '[:space:]')"
[[ "$manifest_bytes" =~ ^[0-9]+$ && "$manifest_bytes" -le 32768 ]] ||
  fail "readiness manifest exceeds 32 KiB"
[[ "$EXPECTED_MANIFEST_SHA256" =~ ^[0-9a-f]{64}$ ]] ||
  fail "expected manifest digest must be exactly 64 lowercase hexadecimal characters"
actual_manifest_sha256="$(sha256_file "$MANIFEST")"
[[ "$actual_manifest_sha256" == "$EXPECTED_MANIFEST_SHA256" ]] ||
  fail "readiness manifest digest mismatch: expected $EXPECTED_MANIFEST_SHA256, got $actual_manifest_sha256"

node - "$MANIFEST" "$ROOT_DIR" <<'NODE'
const crypto = require('node:crypto');
const fs = require('node:fs');
const nodePath = require('node:path');
const path = process.argv[2];
const root = process.argv[3];
let manifest;
try {
  manifest = JSON.parse(fs.readFileSync(path, 'utf8'));
} catch (error) {
  console.error(`[ton-send-readiness][ios][error] invalid readiness JSON: ${error.message}`);
  process.exit(1);
}

function fail(message) {
  console.error(`[ton-send-readiness][ios][error] ${message}`);
  process.exit(1);
}

function assert(condition, message) {
  if (!condition) fail(message);
}

function exactKeys(value, expected, label) {
  assert(value && typeof value === 'object' && !Array.isArray(value), `${label} must be an object`);
  const actual = Object.keys(value).sort();
  const wanted = [...expected].sort();
  assert(JSON.stringify(actual) === JSON.stringify(wanted), `${label} keys drifted`);
}

function exactArray(value, expected, label) {
  assert(Array.isArray(value), `${label} must be an array`);
  assert(JSON.stringify(value) === JSON.stringify(expected), `${label} drifted`);
  assert(new Set(value).size === value.length, `${label} must not contain duplicates`);
}

// Evidence is a file of this repository, named with the digest it had when it was reviewed. A criterion is satisfied
// exactly when its evidence is recorded; a claim without a file, or a file that changed since, fails.
function isDate(value) {
  return typeof value === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) === value;
}

function readEvidence(section, label) {
  assert(typeof section.criterionSatisfied === 'boolean', `${label} criterion must be true or false`);
  if (section.evidence === null) {
    assert(section.criterionSatisfied === false, `${label} criterion must remain unsatisfied without evidence`);
    return null;
  }
  exactKeys(section.evidence, ['path', 'sha256', 'recordedAt'], `${label} evidence`);
  const { path: file, sha256, recordedAt } = section.evidence;
  assert(typeof file === 'string' && /^docs\/evidence\/[a-z0-9][a-z0-9.-]*\.(md|json)$/.test(file) && !file.includes('..'),
    `${label} evidence must be a file in docs/evidence`);
  assert(/^[0-9a-f]{64}$/.test(sha256), `${label} evidence digest must be 64 lowercase hexadecimal characters`);
  assert(isDate(recordedAt), `${label} evidence needs the date it was recorded`);
  const absolute = nodePath.join(root, file);
  const stat = fs.lstatSync(absolute, { throwIfNoEntry: false });
  assert(stat && stat.isFile() && stat.size > 0, `${label} evidence file is missing or is not a regular file`);
  const bytes = fs.readFileSync(absolute);
  assert(crypto.createHash('sha256').update(bytes).digest('hex') === sha256, `${label} evidence file changed after it was recorded`);
  assert(section.criterionSatisfied === true, `${label} evidence is recorded, so its criterion must say so`);
  return bytes.toString('utf8');
}

exactKeys(manifest, [
  'schemaVersion', 'platform', 'chain', 'assessedAt', 'status',
  'releaseEnabled', 'runtimeGuard', 'feeEvidence',
  'endpointCredentialEvidence', 'fundedMainnetEvidence',
  'expiredIntentRecoveryEvidence', 'releaseEvidenceBundle', 'missingEvidence'
], 'top-level manifest');
assert(manifest.schemaVersion === 2, 'schemaVersion must be 2');
assert(manifest.platform === 'ios', 'platform must be ios');
assert(manifest.chain === 'ton-mainnet', 'chain must be ton-mainnet');
assert(isDate(manifest.assessedAt), 'assessment date must be a date');

exactKeys(manifest.runtimeGuard, [
  'policyType', 'productionInitializer', 'runtimeOverrideAllowed',
  'debugTestOverrideOnly'
], 'runtimeGuard');
assert(manifest.runtimeGuard.policyType === 'TonProductionSendReleasePolicy', 'runtime policy type drifted');
assert(manifest.runtimeGuard.runtimeOverrideAllowed === false, 'runtime override must remain forbidden');
assert(manifest.runtimeGuard.debugTestOverrideOnly === true, 'enablement must remain DEBUG-test-only');

const fee = manifest.feeEvidence;
exactKeys(fee, [
  'walletVersion', 'activeMechanism', 'unsignedEndpoint', 'signedEndpoint',
  'requiredComparison', 'evidence', 'criterionSatisfied'
], 'feeEvidence');
assert(fee.walletVersion === 'Wallet V4R2', 'fee evidence wallet version drifted');
assert(fee.activeMechanism === 'tonapi-unsigned-ignore-signature-check-plus-signed-emulation', 'fee mechanism drifted');
assert(fee.unsignedEndpoint === '/v2/traces/emulate?ignore_signature_check=true', 'unsigned emulation endpoint drifted');
assert(fee.signedEndpoint === '/v2/wallet/emulate', 'signed emulation endpoint drifted');
assert(fee.requiredComparison === 'exact-total-fee-nanotons-for-identical-wallet-v4r2-template', 'fee parity comparison drifted');

const credential = manifest.endpointCredentialEvidence;
exactKeys(credential, [
  'requiredOrigin', 'credentialContract', 'requiredAttestations', 'evidence', 'criterionSatisfied'
], 'endpointCredentialEvidence');
assert(credential.requiredOrigin === 'https://tonapi.io', 'required authenticated origin drifted');
assert(credential.credentialContract === 'nonempty-visible-ascii-maximum-4096-bytes', 'credential contract drifted');
exactArray(credential.requiredAttestations, [
  'release-provisioning', 'registry-origin', 'exposure-review'
], 'endpoint credential attestations');

const funded = manifest.fundedMainnetEvidence;
exactKeys(funded, [
  'walletVersion', 'requiredStages', 'transactionHash', 'evidence', 'criterionSatisfied'
], 'fundedMainnetEvidence');
assert(funded.walletVersion === 'Wallet V4R2', 'funded evidence wallet version drifted');
exactArray(funded.requiredStages, [
  'unsigned-emulation',
  'signed-emulation',
  'broadcast',
  'on-chain-reconciliation',
  'exact-fee-verification',
  'recipient-credit-verification'
], 'funded mainnet required stages');

const recovery = manifest.expiredIntentRecoveryEvidence;
exactKeys(recovery, [
  'requiredPolicy', 'selectedProcedure', 'evidence', 'criterionSatisfied'
], 'expiredIntentRecoveryEvidence');
assert(recovery.requiredPolicy === 'finalized-chain-absence-or-explicit-audited-quarantine', 'expired-intent recovery policy drifted');
assert(recovery.selectedProcedure === 'finalized-chain-absence', 'expired-intent recovery procedure drifted');

const evidence = {
  'wallet-v4r2-fee-parity': readEvidence(fee, 'fee parity'),
  'endpoint-credential-attestation': readEvidence(credential, 'endpoint credential'),
  'funded-mainnet-transfer': readEvidence(funded, 'funded mainnet'),
  'expired-message-recovery': readEvidence(recovery, 'expired-message recovery')
};
const attested = evidence['endpoint-credential-attestation'];
if (attested !== null) {
  for (const item of credential.requiredAttestations) {
    assert(attested.includes(item), `endpoint credential evidence does not cover ${item}`);
  }
}
const transfer = evidence['funded-mainnet-transfer'];
if (transfer === null) {
  assert(funded.transactionHash === null, 'no funded-mainnet transaction hash may be claimed without evidence');
} else {
  assert(typeof funded.transactionHash === 'string' && /^[0-9a-f]{64}$/.test(funded.transactionHash),
    'funded mainnet evidence needs the transaction hash');
  assert(transfer.includes(funded.transactionHash), 'funded mainnet evidence does not name its transaction');
  for (const stage of funded.requiredStages) {
    assert(transfer.includes(stage), `funded mainnet evidence does not cover ${stage}`);
  }
}
const missing = Object.keys(evidence).filter((name) => evidence[name] === null);
exactArray(manifest.missingEvidence, missing, 'list of missing evidence');

const bundle = manifest.releaseEvidenceBundle;
exactKeys(bundle, ['reviewers', 'reviewedAt', 'allCriteriaSatisfied'], 'releaseEvidenceBundle');
assert(Array.isArray(bundle.reviewers) && bundle.reviewers.every((name) => typeof name === 'string' && name.trim().length > 1),
  'release evidence reviewers must be names');
assert(new Set(bundle.reviewers).size === bundle.reviewers.length, 'release evidence reviewers must not repeat');
const isReviewed = bundle.reviewers.length > 0;
assert(isReviewed ? isDate(bundle.reviewedAt) : bundle.reviewedAt === null, 'release evidence needs both a reviewer and a review date');
assert(!isReviewed || missing.length === 0, 'incomplete release evidence cannot have been reviewed');
assert(bundle.allCriteriaSatisfied === (missing.length === 0 && isReviewed), 'release evidence bundle must remain incomplete until all four are recorded and reviewed');

// The switch follows the evidence, never the other way round.
assert(typeof manifest.releaseEnabled === 'boolean', 'releaseEnabled must be true or false');
if (manifest.releaseEnabled) {
  assert(bundle.allCriteriaSatisfied, `releaseEnabled must remain false: missing ${missing.join(', ') || 'review'}`);
}
assert(manifest.status === (manifest.releaseEnabled ? 'ready' : 'blocked'), 'status must remain blocked while the switch is off');
assert(manifest.runtimeGuard.productionInitializer === `isEnabled: ${manifest.releaseEnabled}`, 'production initializer must follow releaseEnabled');
NODE

RELEASE_ENABLED="$(node -p 'JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8")).releaseEnabled === true' "$MANIFEST")"

node - "$SEND_CONTAINER" "$CHAIN_REGISTRY" "$TON_BUILDER" "$TON_SERVICE" "$TON_KEYS" "$TON_REMOTE" "$RELEASE_ENABLED" "$TON_QUOTE" <<'NODE'
const fs = require('node:fs');

function fail(message) {
  console.error(`[ton-send-readiness][ios][error] ${message}`);
  process.exit(1);
}

const stringMarkerPrefix = '__TON_SWIFT_STRING_LITERAL_';

function masked(value) {
  return value.replace(/[^\r\n]/g, ' ');
}

// This is deliberately a small, fail-closed Swift lexer rather than a regex-only
// comment stripper. Required release markers must not be sourced from comments,
// multiline strings, raw strings, or string interpolation text.
function lexSwift(source, label) {
  if (source.includes(stringMarkerPrefix)) {
    fail(`${label} contains the reserved lexer marker prefix`);
  }

  let output = '';
  const strings = [];
  let index = 0;

  while (index < source.length) {
    if (source.startsWith('//', index)) {
      const end = source.indexOf('\n', index + 2);
      const limit = end === -1 ? source.length : end;
      output += masked(source.slice(index, limit));
      index = limit;
      continue;
    }

    if (source.startsWith('/*', index)) {
      const start = index;
      let depth = 1;
      index += 2;
      while (index < source.length && depth > 0) {
        if (source.startsWith('/*', index)) {
          depth += 1;
          index += 2;
        } else if (source.startsWith('*/', index)) {
          depth -= 1;
          index += 2;
        } else {
          index += 1;
        }
      }
      if (depth !== 0) fail(`${label} contains an unterminated nested block comment`);
      output += masked(source.slice(start, index));
      continue;
    }

    let hashCount = 0;
    while (source[index + hashCount] === '#') hashCount += 1;
    const quoteIndex = index + hashCount;
    if (source[quoteIndex] === '"') {
      const multiline = source.startsWith('"""', quoteIndex);
      const quoteCount = multiline ? 3 : 1;
      const contentStart = quoteIndex + quoteCount;
      const closingDelimiter = '"'.repeat(quoteCount) + '#'.repeat(hashCount);
      let cursor = contentStart;
      let closingIndex = -1;

      while (cursor < source.length) {
        if (source.startsWith(closingDelimiter, cursor)) {
          closingIndex = cursor;
          break;
        }
        // In non-raw strings, an escape consumes the next source character. This
        // also prevents an escaped quote from becoming a false closing delimiter.
        if (hashCount === 0 && source[cursor] === '\\') {
          cursor = Math.min(cursor + 2, source.length);
        } else {
          cursor += 1;
        }
      }

      if (closingIndex === -1) fail(`${label} contains an unterminated Swift string literal`);
      const end = closingIndex + closingDelimiter.length;
      const value = source.slice(contentStart, closingIndex);
      const literalIndex = strings.length;
      strings.push({ value, hashCount, multiline });
      output += `${stringMarkerPrefix}${literalIndex}__`;
      output += source.slice(index, end).replace(/[^\r\n]/g, '');
      index = end;
      continue;
    }

    output += source[index];
    index += 1;
  }

  return { code: output, strings };
}

function stripBalancedOuterParentheses(expression) {
  let value = expression.trim();
  while (value.startsWith('(') && value.endsWith(')')) {
    let depth = 0;
    let enclosesWholeExpression = true;
    for (let index = 0; index < value.length; index += 1) {
      if (value[index] === '(') depth += 1;
      if (value[index] === ')') depth -= 1;
      if (depth === 0 && index < value.length - 1) {
        enclosesWholeExpression = false;
        break;
      }
      if (depth < 0) return value;
    }
    if (!enclosesWholeExpression || depth !== 0) break;
    value = value.slice(1, -1).trim();
  }
  return value;
}

function splitConditional(expression, operator) {
  const pieces = [];
  let depth = 0;
  let start = 0;
  for (let index = 0; index < expression.length; index += 1) {
    if (expression[index] === '(') depth += 1;
    if (expression[index] === ')') depth -= 1;
    if (depth === 0 && expression.startsWith(operator, index)) {
      pieces.push(expression.slice(start, index));
      start = index + operator.length;
      index += operator.length - 1;
    }
  }
  if (pieces.length === 0) return null;
  pieces.push(expression.slice(start));
  return pieces;
}

function evaluateConditional(expression, definitions) {
  const value = stripBalancedOuterParentheses(expression);
  const disjunction = splitConditional(value, '||');
  if (disjunction) {
    const results = disjunction.map((part) => evaluateConditional(part, definitions));
    if (results.includes(true)) return true;
    if (results.every((result) => result === false)) return false;
    return null;
  }
  const conjunction = splitConditional(value, '&&');
  if (conjunction) {
    const results = conjunction.map((part) => evaluateConditional(part, definitions));
    if (results.includes(false)) return false;
    if (results.every((result) => result === true)) return true;
    return null;
  }
  if (value.startsWith('!')) {
    const result = evaluateConditional(value.slice(1), definitions);
    return result === null ? null : !result;
  }
  if (value === 'true') return true;
  if (value === 'false') return false;
  if (definitions.has(value)) return definitions.get(value);
  return null;
}

// Unknown platform/compiler predicates are not treated as release-active. That
// conservative choice prevents an unproven branch from supplying a safety marker.
function activeConditionalCode(code, definitions, label) {
  const lines = code.match(/[^\n]*(?:\n|$)/g).filter((line) => line.length > 0);
  const stack = [];
  let active = true;
  let output = '';

  for (const line of lines) {
    const directive = line.trim();
    let match = directive.match(/^#if\s+(.+)$/);
    if (match) {
      const result = evaluateConditional(match[1], definitions);
      const frame = {
        parentActive: active,
        branchTaken: result === true,
        uncertain: result === null,
        currentActive: active && result === true
      };
      stack.push(frame);
      active = frame.currentActive;
      output += masked(line);
      continue;
    }

    match = directive.match(/^#elseif\s+(.+)$/);
    if (match) {
      const frame = stack.at(-1);
      if (!frame) fail(`${label} contains #elseif without #if`);
      const result = evaluateConditional(match[1], definitions);
      if (!frame.parentActive || frame.branchTaken || frame.uncertain) {
        frame.currentActive = false;
      } else if (result === true) {
        frame.currentActive = true;
        frame.branchTaken = true;
      } else {
        frame.currentActive = false;
        if (result === null) frame.uncertain = true;
      }
      active = frame.currentActive;
      output += masked(line);
      continue;
    }

    if (/^#else\b/.test(directive)) {
      const frame = stack.at(-1);
      if (!frame) fail(`${label} contains #else without #if`);
      frame.currentActive = frame.parentActive && !frame.branchTaken && !frame.uncertain;
      frame.branchTaken ||= frame.currentActive;
      active = frame.currentActive;
      output += masked(line);
      continue;
    }

    if (/^#endif\b/.test(directive)) {
      const frame = stack.pop();
      if (!frame) fail(`${label} contains #endif without #if`);
      active = frame.parentActive;
      output += masked(line);
      continue;
    }

    output += active ? line : masked(line);
  }

  if (stack.length !== 0) fail(`${label} contains an unterminated conditional-compilation block`);
  return output;
}

function count(source, pattern) {
  return [...source.matchAll(pattern)].length;
}

const sendLexed = lexSwift(fs.readFileSync(process.argv[2], 'utf8'), 'send dependency container');
const registryLexed = lexSwift(fs.readFileSync(process.argv[3], 'utf8'), 'chain registry');
const builderLexed = lexSwift(fs.readFileSync(process.argv[4], 'utf8'), 'TON transaction builder');
const serviceLexed = lexSwift(fs.readFileSync(process.argv[5], 'utf8'), 'TON send service');
const keyLexed = lexSwift(fs.readFileSync(process.argv[6], 'utf8'), 'TON legacy identity');
const remoteLexed = lexSwift(fs.readFileSync(process.argv[7], 'utf8'), 'TON remote client');
const remote = remoteLexed.code;
const send = sendLexed.code;
const registry = registryLexed.code;
const builder = builderLexed.code;
const service = serviceLexed.code;
const releaseDefinitions = new Map([['DEBUG', false]]);
const debugDefinitions = new Map([['DEBUG', true]]);
const releaseSend = activeConditionalCode(send, releaseDefinitions, 'send dependency container');
const debugSend = activeConditionalCode(send, debugDefinitions, 'send dependency container');
const releaseRegistry = activeConditionalCode(registry, releaseDefinitions, 'chain registry');
const releaseService = activeConditionalCode(service, releaseDefinitions, 'TON send service');
const releaseKeys = activeConditionalCode(keyLexed.code, releaseDefinitions, 'TON legacy identity');

// The manifest above allows `true` only once all four pieces of evidence are recorded and reviewed.
const releaseEnabled = process.argv[8] === 'true';
const enabledPolicies = count(send, /static\s+let\s+production\s*=\s*TonProductionSendReleasePolicy\s*\(\s*isEnabled:\s*true\s*\)/g);
const activePolicies = [...releaseSend.matchAll(/static\s+let\s+production\s*=\s*TonProductionSendReleasePolicy\s*\(\s*isEnabled:\s*(true|false)\s*\)/g)];
if (activePolicies.length !== 1 || activePolicies[0][1] !== String(releaseEnabled)) {
  fail(`TON production policy must have exactly one active ${releaseEnabled} initializer`);
}
if (!releaseEnabled && enabledPolicies !== 0) {
  fail('TON production policy must not be enabled anywhere while evidence is missing');
}
if (count(releaseSend, /private\s+init\s*\(\s*isEnabled:\s*Bool\s*\)/g) !== 1) {
  fail('TON release-policy initializer must remain private');
}
if (count(send, /enabledForTests\s*=\s*TonProductionSendReleasePolicy\s*\(\s*isEnabled:\s*true\s*\)/g) !== 1) {
  fail('TON DEBUG-only test policy must exist exactly once');
}
if (count(debugSend, /enabledForTests\s*=\s*TonProductionSendReleasePolicy\s*\(\s*isEnabled:\s*true\s*\)/g) !== 1 ||
    count(releaseSend, /enabledForTests\s*=/g) !== 0) {
  fail('TON enabledForTests policy escaped the DEBUG block');
}
if (count(releaseSend, /releasePolicy:\s*\.production/g) < 1) {
  fail('production send container must bind the default release policy');
}
if (count(releaseSend, /tonProductionSendDisabled/g) < 3) {
  fail('production TON routing fail-closed guards drifted');
}

const canonicalOriginMatches = [...releaseRegistry.matchAll(
  /canonicalAuthenticatedOrigin\s*=\s*URL\s*\(\s*string:\s*__TON_SWIFT_STRING_LITERAL_(\d+)__\s*\)!/g
)];
if (canonicalOriginMatches.length !== 1 ||
    registryLexed.strings[Number(canonicalOriginMatches[0][1])]?.value !== 'https://tonapi.io') {
  fail('canonical authenticated TonAPI origin drifted');
}
const testnetOriginMatches = [...releaseRegistry.matchAll(
  /canonicalTestnetOrigin\s*=\s*URL\s*\(\s*string:\s*__TON_SWIFT_STRING_LITERAL_(\d+)__\s*\)!/g
)];
if (testnetOriginMatches.length !== 1 ||
    registryLexed.strings[Number(testnetOriginMatches[0][1])]?.value !== 'https://testnet.tonapi.io') {
  fail('canonical testnet TonAPI origin drifted');
}
if (count(releaseRegistry, /reviewedProductionSendOrigins\s*=\s*\[\s*canonicalAuthenticatedOrigin\s*,\s*canonicalTestnetOrigin\s*\]/g) !== 1) {
  fail('reviewed TonAPI send-origin allowlist drifted');
}

// User-authorized pre-4.2 native TON compatibility is a typed, key-bound path.
// It cannot enable the general universal-wallet policy or custom endpoints.
if (!/if\s+chainAsset\.chain\.isTonCompatibilityChain\s*,\s*TonChainSelection\.network\(for:\s*chainAsset\.chain\)\s*!=\s*\.testnet\s*,\s*!tonSendReleasePolicy\.isEnabled\s*,\s*wallet\.legacyTonAccount\s*==\s*nil\s*\{\s*throw\s+UniversalWalletSendRoutingError\.tonProductionSendDisabled/.test(releaseSend)) {
  fail('legacy TON entry guard must exclude unqualified accounts');
}
if (!/guard\s+network\s*==\s*\.testnet\s*\|\|\s*tonSendReleasePolicy\.isEnabled\s*\|\|\s*wallet\.legacyTonAccount\s*!=\s*nil\s+else\s*\{\s*throw\s+UniversalWalletSendRoutingError\.tonProductionSendDisabled/.test(releaseSend)) {
  fail('legacy TON factory guard must exclude unqualified accounts');
}
// The sole universal-wallet exception is native Toncoin on the reviewed testnet.
if (!/guard\s+let\s+network\s*=\s*TonChainSelection\.network\(for:\s*chainAsset\.chain\)\s+else\s*\{\s*throw\s+UniversalWalletSendRoutingError\.unsupported/.test(releaseSend) ||
    !/guard\s+factory\.serverURL\s*==\s*ChainRegistry\.resolveTonNode\(for:\s*chainAsset\.chain\)\?\.url\s*,\s*TonAPIClientFactory\.reviewedSendNetwork\(for:\s*factory\.serverURL\)\s*==\s*network\s+else\s*\{\s*throw/.test(releaseSend)) {
  fail('TON factory must bind the selected chain to its reviewed network');
}
if (!/if\s+request\.network\s*==\s*\.testnet\s*\{\s*try\s+requireNetworkOrigin\(\.testnet\)\s*\}\s*var\s+begun\s*=\s*try\s+await\s+pendingCoordinator\.begin\(identity\)/.test(releaseService)) {
  fail('TON testnet requires the reviewed testnet origin before journal access');
}
if (!/if\s+let\s+nativeAccount\s*=\s*legacyAccount\s*\{\s*guard\s+nativeAccount\.publicKey\s*==\s*request\.publicKey\s*,\s*try\s+TonSwift\.Address\.parse\(nativeAccount\.address\)\.toRaw\(\)\s*==\s*TonSwift\.Address\s*\.parse\(request\.senderAddress\)\.toRaw\(\)\s*else\s*\{\s*throw\s+TonSendServiceError\.productionSendDisabled/.test(releaseService)) {
  fail('legacy TON Release send must bind the exact native public key and address');
}
// Without a native account, the mainnet and every jetton wait for the switch.
if (!/throw\s+TonSendServiceError\.productionSendDisabled\s*\}\s*\}\s*else\s+if\s+request\.network\s*!=\s*\.testnet\s*\|\|\s*request\.asset\s*!=\s*\.nativeTon\s*\{\s*guard\s+TonProductionSendReleasePolicy\.production\.isEnabled\s+else\s*\{\s*throw\s+TonSendServiceError\.productionSendDisabled/.test(releaseService)) {
  fail('TON Release send without a native account must obey the production policy');
}
if (!/if\s+let\s+legacyAccount\s*\{\s*guard\s+let\s+key\s*=\s*credentials\.legacyNativePrivateKey\s+else\s*\{\s*throw\s+TonSendServiceError\.invalidAccount\s*\}\s*_\s*=\s*try\s+legacyAccount\.validatedPrivateKey\(key\)/.test(releaseService)) {
  fail('legacy TON send must validate the original native signing key');
}
const legacyContract = releaseKeys.match(/guard\s+contractVersion\s*==\s*__TON_SWIFT_STRING_LITERAL_(\d+)__\s*,\s*publicKey\.count\s*==\s*32/);
if (!legacyContract || keyLexed.strings[Number(legacyContract[1])]?.value !== 'v4R2' ||
    !/address\.workchain\s*==\s*0\s*,\s*address\.hash\.count\s*==\s*32\s*,\s*(?:try\s+address\.hash\s*==\s*TonAddressCodec\.v4R2AccountHash\(publicKey:\s*publicKey\)|address\.hash\s*==\s*\(try\s+TonAddressCodec\.v4R2AccountHash\(publicKey:\s*publicKey\)\))/.test(releaseKeys)) {
  fail('legacy TON identity must bind the released V4R2 contract and address');
}
if (!/guard\s+secret\.count\s*==\s*64\s+else\s*\{\s*throw\s+TonSendServiceError\.invalidAccount\s*\}\s*let\s+key\s*=\s*try\s+Curve25519\.Signing\.PrivateKey\(rawRepresentation:\s*secret\.prefix\(32\)\)\s*guard\s+key\.publicKey\.rawRepresentation\s*==\s*publicKey\s*,\s*secret\.suffix\(32\)\s*==\s*publicKey\s+else\s*\{\s*throw\s+TonSendServiceError\.invalidAccount/.test(releaseKeys)) {
  fail('legacy TON private key must match both seed-derived and stored public keys');
}
if (!/func\s+sendTonConnect\([\s\S]{0,700}try\s+requireNetworkOrigin\(request\.network\)[\s\S]{0,200}legacyAccount:\s*legacyAccount/.test(releaseService)) {
  fail('legacy TonConnect must bind its explicit network and native account');
}
if (!/!bytes\.isEmpty\s*&&\s*bytes\.count\s*<=\s*4096\s*&&\s*bytes\.allSatisfy/.test(releaseRegistry) ||
    !/\(0x21\s*\.\.\.\s*0x7E\)\.contains\(byte\)/.test(releaseRegistry)) {
  fail('TonAPI release credential validation contract drifted');
}
if (!/var\s+hasReviewedProductionSendCredential:\s*Bool\s*\{[\s\S]{0,180}usesAuthorization\s*&&\s*Self\.isReviewedProductionSendServerURL\(tonAPIURL\)[\s\S]{0,80}\}/.test(releaseRegistry)) {
  fail('TonAPI signed-operation credential/origin binding drifted');
}

if (count(builder, /static\s+func\s+buildForFeeEstimation\s*\(/g) !== 1) {
  fail('Wallet V4R2 unsigned fee-estimation builder drifted');
}
if (!/func\s+emulateUnsigned\s*\([\s\S]{0,500}emulateMessageToTrace\s*\([\s\S]{0,240}ignore_signature_check:\s*true/.test(remote)) {
  fail('TonAPI unsigned signature-bypass emulation seam drifted');
}
if (!/func\s+emulateSigned\s*\([\s\S]{0,500}requireTrustedSignedOperationEndpoint\(\)[\s\S]{0,240}emulateMessageToWallet\s*\(/.test(remote)) {
  fail('TonAPI signed Wallet V4R2 emulation seam drifted');
}
if (count(service, /!feeQuote\.covers\(signedFeeNanotons:\s*emulation\.totalFeeNanotons\)/g) !== 2 ||
    count(service, /throw\s+TonSendServiceError\.feeChangedAfterConfirmation\s*\(/g) !== 3) {
  fail('signed-emulation fee drift must fail closed at both initial and retry seams');
}
// A quote that ran out during a long review makes way only for one of the identical payment, wallet state and fee.
if (!/guard\s+renewed\.identity\s*==\s*identity\s*,\s*renewed\.intent\s*==\s*reviewed\.intent\s*,\s*renewed\.executionEffects\s*==\s*reviewed\.executionEffects\s+else\s*\{\s*throw[\s\S]{0,80}?\}\s*guard\s+renewed\.walletState\s*==\s*reviewed\.walletState\s+else\s*\{\s*throw[\s\S]{0,80}?\}\s*guard\s+reviewed\.covers\(signedFeeNanotons:\s*renewed\.feeNanotons\)\s+else\s*\{\s*throw/.test(service)) {
  fail('a renewed quote must match the reviewed payment, wallet state and fee');
}
// Rent moves the fee between the quote and the signature. One hundredth of the fee is the most it may add.
const quote = lexSwift(fs.readFileSync(process.argv[9], 'utf8'), 'TON fee quote').code;
const drift = [...quote.matchAll(/static\s+let\s+maximumFeeIncreaseDivisor:\s*UInt64\s*=\s*([0-9_]+)/g)];
if (drift.length !== 1 || Number(drift[0][1].replaceAll('_', '')) < 100 ||
    !/func\s+covers\(signedFeeNanotons:\s*UInt64\?\)\s*->\s*Bool\s*\{\s*guard\s+let\s+signedFeeNanotons\s*,\s*signedFeeNanotons\s*>\s*0\s+else\s*\{\s*return\s+false\s*\}\s*return\s+signedFeeNanotons\s*<=\s*feeNanotons\s*\|\|\s*signedFeeNanotons\s*-\s*feeNanotons\s*<=\s*feeNanotons\s*\/\s*Self\.maximumFeeIncreaseDivisor\s*\}/.test(quote)) {
  fail('signed-emulation fee may exceed its quote by at most one hundredth');
}
// An expired message makes way only for a proof from the chain, and never while it can be found.
if (!/TonRecordedMessageSettlement\.provesNotSent\([\s\S]{0,700}self\.remote\.reconcile\(message:\s*message[\s\S]{0,200}lookUp\s*==\s*\.notFound\s*else\s*\{\s*return\s+false\s*\}/.test(releaseService)) {
  fail('an expired TON message may be replaced only when the chain proves that it was not sent');
}
NODE

if [[ "$RELEASE_ENABLED" == true ]]; then
  require_fixed "$DOC" 'Status: **READY**.' "TON readiness status"
else
  require_fixed "$DOC" 'Status: **BLOCKED / fail closed**.' "blocked TON readiness status"
fi
require_fixed "$DOC" 'exact `totalFeeNanotons` parity between TonAPI unsigned emulation' "exact unsigned/signed fee parity requirement"
require_fixed "$DOC" 'reviewed and attested local-TVM or quote mechanism' "reviewed attested replacement requirement"
require_fixed "$DOC" 'the Release binary' "Release endpoint provisioning requirement"
require_fixed "$DOC" 'real funded mainnet Wallet V4R2 transfer' "funded mainnet requirement"
require_fixed "$DOC" 'finalized-chain absence' "finalized-chain absence requirement"
require_fixed "$DOC" 'explicit audited quarantine and recovery procedure' "audited quarantine requirement"
require_fixed "$DOC" 'Without that proof the record stays' "current fail-closed recovery behavior"

require_fixed "$RELEASE_CHECKLIST" \
  '`bash ./scripts/test-ton-production-send-readiness-audit.sh && bash ./scripts/audit-ton-production-send-readiness.sh`' \
  "release-checklist TON readiness command"
if [[ "$RELEASE_ENABLED" != true ]]; then
  require_fixed "$RELEASE_CHECKLIST" \
    '`config/ton-production-send-readiness.json` remains `blocked`' \
    "release-checklist machine-readable blocked status"
fi
require_fixed "$RELEASE_CHECKLIST" \
  'exact fee parity with the corresponding signed Wallet V4R2' \
  "release-checklist exact fee parity requirement"
require_fixed "$RELEASE_CHECKLIST" \
  'reviewed attested quote/local-TVM mechanism' \
  "release-checklist reviewed replacement requirement"
require_fixed "$RELEASE_CHECKLIST" \
  'exact binary-owned send origin, credentials, and registry provenance' \
  "release-checklist endpoint credential requirement"
require_fixed "$RELEASE_CHECKLIST" \
  'funded mainnet Wallet V4R2 transfer' \
  "release-checklist funded mainnet requirement"
require_fixed "$RELEASE_CHECKLIST" \
  'finalized-chain absence proof or explicit audited quarantine' \
  "release-checklist finalized-absence or quarantine requirement"

require_active_line "$RUN_PR" \
  'bash "$WORKSPACE_DIR/scripts/test-ton-production-send-readiness-audit.sh"' \
  "PR CI TON readiness adversarial self-test"
require_active_line "$RUN_PR" \
  'bash "$WORKSPACE_DIR/scripts/audit-ton-production-send-readiness.sh"' \
  "PR CI TON readiness audit"
require_active_line "$WORKFLOW" \
  'bash ./scripts/test-ton-production-send-readiness-audit.sh' \
  "GitHub CI TON readiness adversarial self-test"
require_active_line "$WORKFLOW" \
  'bash ./scripts/audit-ton-production-send-readiness.sh' \
  "GitHub CI TON readiness audit"

if [[ "$RELEASE_ENABLED" == true ]]; then state=enabled; else state=blocked; fi
echo "[ton-send-readiness][ios] $state contract passed ($actual_manifest_sha256)"
