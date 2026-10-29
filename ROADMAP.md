## Atomic single-key storage observation — 29 October 2026

A prepared app-owned provider installs each observer and reads its initial storage
value in one Core Data context operation. Subsequent saves capture immutable values
on that context and enqueue them after the snapshot. This covers insert, update,
delete and a second observer without replaying stale pre-snapshot events. Removal
and weak ownership cancel queued callbacks, and startup/read errors terminate the
registration explicitly so a caller can retry with a fresh registration. The stash
provider and all pinned dependency sources remain unchanged.

The eight deterministic storage/real-era startup assertions are retained through
the real app factory, with fourteen additional lifecycle, failure and ordering
controls. The first baseline attempt did not execute any of the eight cases because
a test-only storage-module import was unavailable. Its failure evidence is retained;
that compile failure is not evidence of the suspected observation race. The fixture
uses the existing app Core Data alias. The second and third baselines each executed all eight cases with four passes
and four failures. Three failures directly expose lost or stale storage changes.
The service failure initially displayed an earlier caught decoder error in XCTest.
A separate stage-instrumented run confirmed catalog creation, service setup and
storage save complete before the actual request returns `requestTimedOut`. This
establishes the controlled service startup gap; the cause of the historical live
Kusama timeout is still unproved. Temporary diagnostic prints are removed by this
repair. All 22 repair tests and full local Debug/Release qualification must pass;
earlier release and coverage receipts do not qualify this prepared repair.

## Runtime readiness during local release qualification — 28 October 2026

A fresh provider now receives matching persisted metadata after reconnecting, so warm-cache startup cannot wait forever for an event that was skipped as unchanged. Cache reuse requires the same chain, spec version and transaction version; either version change fetches fresh metadata. A recreated-provider regression and both stale-version controls cover the boundary. The live mortality checks use bounded asynchronous waits and retain their original identities and runtime queries. The seven strict read-only live checks pass after the cache repair. Full Debug exposed a deletion-test synchronization race: a new observer can deliver cached data before its change subscription is active. The regression now attaches to the calculator’s already active storage provider and retains its deletion, stale-estimate and replacement assertions. Full Debug passed after that repair. Optimized Release exposed concurrent mutation in the test RPC fixture: request history and identifiers are now synchronized, with a concurrent-request regression while production query concurrency is unchanged. The obsolete-decoder controls also wait for change-subscription readiness through a second observer on the same provider before injecting replacement issuance, while retaining the held-decoder and final reward assertions. Full current-source local qualification remains pending; earlier receipts do not qualify this repair.

# Roadmap — Fearless Wallet iOS

This document mirrors the structure used in the Android repository’s roadmap and adapts it for iOS. The authoritative product roadmap and delivery plans are maintained in Aha! and on the public dev board.

## Local release revalidation — 2026-10-28

Chain-account balance, minimum, lock and catalogue callbacks now belong to a specific request generation. Wallet and asset changes invalidate old callbacks and subscriptions before publishing the new context; listener identity stays immutable, stale catalogue choices are cleared, and a balance callback for a different asset is rejected. Regression controls cover current delivery, stale success/error rejection, reentrant presenter callbacks and listener teardown.

The local subscription observer now honors initial-update filtering and reports unavailable runtime metadata. Receive/request QR generation ignores stale and cancelled callbacks, stops on close, releases its presenter, rounds Bokolo amounts correctly and refreshes percentage requests when the balance changes. All 47 subscription/receive regression cases passed on the combined candidate; the pre-fix failures and subsequent full-suite results remain separately source-bound.

The callback fix passed 52 focused cases and the complete local Debug (4,523 passed, 56 skipped) and optimized Release (4,465 passed, 55 skipped) suites. The subsequent whole-app lint pass exposed 94 errors. Existing models, service adapters and validation helpers have now been separated with unchanged serialization and validation rules; unsafe casts fail explicitly, and regression tests cover the extracted boundaries. SwiftLint reports zero errors with the unchanged rules; existing warnings remain reported separately.

Release acceptance requires passing full suites, the strict 448-case Core Data identity gate, simulator/device builds and artifact checks on the same source. Local receipts retain exact source and artifact hashes under `output/mobile-release-revalidation-20261028/ios/` (combined-candidate results in `lint-final/`). Production qualification still requires valid provider inputs, approved copied-phone fixtures and an available physical upgrade path; the approved Asset Hub staking implementation is undergoing full local qualification. No hosted CI is required.

## Local executable-line coverage — 2026-10-29

The local 80% whole-app coverage goal remains open. The latest accepted full Debug simulator checkpoint at `fd832c0b90999dba50e5ebffdc2caaa7725842df` passed 5,094 tests with 56 existing skips and covered 147,906/293,148 authored executable lines (50.45%). All feature and UI modules remain included; generated resource accessors are reported separately. Swift branch counters are unavailable in this toolchain.

The next bounded validator batch contains 137 state, factory and confirmation tests and 19 review regressions. Original failures are retained separately from corrections to test formatting expectations. Repairs cover payout-recipient display, existing-nomination capacity, delegation amount and fee validation, selected-target removal, commission/APR display, catalogue identity updates, and defensive capacity/index bounds. Focused verification is separate from full application qualification and does not count as a new whole-app coverage result. Continue meaningful native coverage toward 80% after full local requalification.

## Universal wallet restoration — 2026-10-13

Mnemonic creation, import, and missing-account enrollment now include Bitcoin mainnet and testnet, Solana, BIP39 TON, and Taira. The app derives these accounts from the existing wallet recovery phrase; it does not create another secret. Stored-seed adoption also persists the complete account set. If the runtime registry omits Bitcoin testnet, Solana, or TON, account details still exposes the restored address in a copy-only row without adding network endpoints.

Upgrade enrollment preserves existing chain aliases, independently imported keys, and native TON identities. Keychain recovery selects a phrase only when its derived public key matches the account. Network release settings are unchanged: Taira stays enabled, and Nexus stays offline with its address available to copy.

Regression coverage exercises both shared 12- and 24-word vectors through mnemonic import, model persistence, legacy enrollment, address resolution, and TON signing-key selection. Additional checks cover idempotency, independently imported accounts, native TON preservation, and concurrent stored-seed adoption.

## Full support for Polkadot SDK release: polkadot-stable2503

Why: Align the wallet with the latest stable Polkadot SDK, ensuring type/metadata compatibility and correct decoding/encoding across chains.

Scope: Substrate runtime alignment across Polkadot/Kusama/Westend/AssetHub and major parachains used by the app (per chain registry).

Acceptance criteria:
- App runs without SCALE decode errors on target chains.
- Balances, transfers, fees, and staking screens load and execute extrinsics successfully on Polkadot and Kusama.
- Chain sync stable: connections establish, runtime providers load, subscriptions update on version bumps.
- No regressions in unit/integration tests; lint/format checks green.
- If APIs changed (e.g., extrinsic names/signatures), code updated or guarded by capability checks.

Suggested steps:
1) Registry alignment:
   - Refresh chain/type registries consumed by the app to stable2503.
   - If registries are bundled JSONs in the app, replace them with stable2503‑aligned versions and verify diffs in PR.
   - If registries are provided by SSF libraries or remote endpoints, coordinate with maintainers to bump the dependency or adjust the configured URLs for Debug/QA builds and verify.
   - Capture the exact sources/versions used in the PR description.
2) Utils/runtime integration:
   - Pin or update iOS runtime/utils dependencies (e.g., SSFChainRegistry/SSFRuntimeCodingService or equivalents) to versions compatible with stable2503.
   - Verify that SCALE encoding/decoding and metadata parsing succeed on target chains in debug logs.
3) Build + checks:
   - `pod install`
   - `swiftformat . && swiftlint`
   - `xcodebuild -workspace fearless.xcworkspace -scheme fearless -configuration Debug -destination 'platform=iOS Simulator,OS=latest,name=iPhone 15' build`
   - `xcodebuild -workspace fearless.xcworkspace -scheme fearless -destination 'platform=iOS Simulator,OS=latest,name=iPhone 15' test`
4) Runtime smoke tests (manual):
   - Verify initial network connections and metadata load (debug logs).
   - Balances show assets and fiat values.
   - Send: compute fee and submit a small transfer on Westend/Kusama (test account).
   - Staking: validators/nominators decode without crashes.
5) Address API deltas:
   - Update runtime‑extrinsic assumptions and storage paths; add capability checks as needed.
6) Update defaults (optional):
   - If stable2503 becomes default, update configuration and docs with the new registry sources.
7) Document:
   - Add notes on the exact registry sources/versions and verification results in the PR description and update this roadmap if needed.

Verification matrix (execute manually):
- Polkadot: balances load, transfer fee computed, send succeeds on test account.
- Kusama: as above; staking validator list loads.
- AssetHub: asset enumeration works; transfers succeed to another account.
- Westend: basic transfer path for low‑risk checks.

## iOS Backlog (illustrative)
- [ ] WalletConnect: improve session reconnection reliability and error surfacing.
- [ ] EVM chains: handle gas estimation failures gracefully; improve fee UI for L2s.
- [ ] Staking: optimize validators list loading and caching on slow networks.
- [ ] Localization: audit new/changed strings across all `.lproj`; fill gaps.
- [ ] Performance: reduce cold start time; trim excessive logging in Release.
- [ ] Fearless Utils (upstream hygiene):
  - Align podspec with modern toolchains (iOS 13+, drop armv7). No functional changes.
  - Add optional SwiftPM manifest to enable SPM consumption (side‑by‑side with CocoaPods).
  - Verify IrohaCrypto consumption consistency across app and utils (prefer single source to avoid duplicate modules).
  - Ensure CI builds on Xcode 16/18 with iPhoneOS SDK 18.x (no armv7, correct module visibility).
  - Target: open PR to soramitsu/fearless-utils-iOS with minimal, non‑breaking changes; coordinate release tagging.

## Xcode & App Store Compliance
- Keep Xcode and Swift toolchain aligned with supported App Store requirements.
- Update deployment targets and signing settings as needed; verify Release builds on CI.
- Ensure third‑party libraries and binary artifacts meet App Store policies.
 - CI hygiene for iOS 18 SDK:
   - Deduplicate SwiftPM packages (e.g., Web3) to a single source to avoid resolver conflicts.
   - Patch or bump modules with brittle module.modulemap (e.g., IrohaCrypto via shared‑features‑spm) and upstream fixes.
   - Make private keys/pods optional in PR builds (e.g., gate FearlessKeys by env and limit to Release).

## Sources of Truth
- Product roadmap (Aha!): https://soramitsucoltd.aha.io/shared/97bc3006ee3c1baa0598863615cf8d14
- Dev status board: https://soramitsucoltd.aha.io/shared/343e5db57d53398e3f26d0048158c4a2
- Issues: https://github.com/soramitsu/fearless-iOS/issues
- README: ./README.md
- Contributing: ./CONTRIBUTING.md

For the most accurate and up‑to‑date details, always refer to the Aha! roadmap and dev board links above.

### Asset Hub staking migration (local validation in progress, 28 October 2026)

Explicitly approved protocol work is underway in an isolated checkout. Genesis-bound DOT/KSM/WND routing, relay-clock era timing, modern ledger decoding, and observed reward estimates are implemented with focused regression controls. Account-specific withdrawal periods, finalized historical payout pages (including former validators), modern slash warnings, and metadata-validated signed extensions are implemented. All three independent immortal/mortal signing payload and envelope vectors pass. The first expanded focused cohort passed 151 tests with zero failures/skips. Six of seven live checks passed; Westend exposed missing catalogue types, now addressed with a known-genesis metadata fallback and a cold-runtime regression. Account-switch network-period controls and the final live run are still being validated; complete release qualification remains pending, and this checkpoint is not a release candidate. Development catalogue duplicates are coalesced only when complete canonical JSON records match; conflicting duplicates remain rejected. Baseline 231 local Release retained 4,544 passes, 55 skips, and zero failures.
