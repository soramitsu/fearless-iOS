# Repository Guidelines

<!-- wallet-context:start -->
> About this codebase  
> This repository contains the codebase for a cryptocurrency wallet compatible with the Polkadot ecosystem (and related networks).  
> It uses dependencies available in the iOS ecosystem (e.g., SoraFoundation, SoraKeystore) and has an Android counterpart in soramitsu/fearless-Android.
<!-- wallet-context:end -->

## Project Structure & Modules
- `fearless/`: App sources, split by features/modules.
- `fearlessTests/`, `fearlessIntegrationTests/`: Unit/integration tests.
- `fearless.xcworkspace`, `fearless.xcodeproj`: Xcode workspace/project files.
- `Pods/`, `Podfile`, `Podfile.lock`: CocoaPods dependencies.
- `Jenkinsfile`: CI pipeline configuration.
- Config files: `.swiftlint.yml`, `.swiftformat`, `.periphery.yml`.

## Build, Test, and Dev Commands
- Install dependencies: `scripts/ruby-bundle.sh install` then `scripts/ruby-bundle.sh exec pod install --deployment`
- Build (Debug, simulator):
  - `xcodebuild -workspace fearless.xcworkspace -scheme fearless -configuration Debug -destination 'platform=iOS Simulator,OS=latest,name=iPhone 15' build`
- Run unit tests (on simulator):
  - `xcodebuild -workspace fearless.xcworkspace -scheme fearless.tests -destination 'platform=iOS Simulator,OS=latest,name=iPhone 15' test`
- Lint/format:
  - `swiftlint` (uses `.swiftlint.yml`)
  - `swiftformat .` (uses `.swiftformat`)
  - CI matrix: `bash scripts/test-matrix.sh` runs tests for Debug and Release

Example destinations
- iPhone 15: `-destination 'platform=iOS Simulator,OS=latest,name=iPhone 15'`
- iPhone 14 Pro: `-destination 'platform=iOS Simulator,OS=latest,name=iPhone 14 Pro'`
- iPad Pro (11-inch) 4th gen: `-destination 'platform=iOS Simulator,OS=latest,name=iPad Pro (11-inch) (4th generation)'`

Tip: list available destinations with `xcodebuild -showsdks` and `xcrun simctl list devices`.

CI note
- Jenkins is configured to run tests on each build. For deterministic local parity, use `scripts/test-matrix.sh` before opening a PR.

## Coding Style & Naming
- Language: Swift; follow Swift API design guidelines.
- Formatting: SwiftFormat; linting with SwiftLint.
- Files: one main type per file; names in PascalCase; avoid long files.
- Packages/Modules: keep dependencies explicit; prefer dependency injection to singletons.
- Avoid force‑unwraps; handle errors explicitly with clear user messaging.

## Testing Guidelines
- Framework: XCTest; tests live in `fearlessTests/` and `fearlessIntegrationTests/`.
- Naming: mirror the class under test, e.g., `AccountRepositoryTests.swift`; test methods `testX_whenY_thenZ`.
- Coverage: maintain/raise coverage for changed code.
- New code policy: whenever you add a function, add at least one unit test covering it.
- UIKit layout and hit-testing changes (for example `MainTabBar`): run the tests on the newest iOS runtime and on one runtime older than iOS 26 (for example iOS 18.x), because the deployment target is iOS 15.0. Host test windows in the app's `UIWindowScene`; a scene-less `UIWindow` gets no UIKit layout or transition passes on iOS 18.

## Commit & Pull Requests
- Commits: concise, imperative subjects; reference issues (`#123`). Conventional Commit prefixes (`feat:`, `fix:`, `refactor:`) encouraged.
- Before PR: ensure build + tests pass locally; `swiftlint`/`swiftformat` are clean.
- PR checklist: clear description, linked issue, screenshots/video for UI, steps to test, risk/rollback notes.
- CI must be green (Jenkins or equivalent).

## Security & Configuration
- Never commit secrets or private keys. Use Keychain/secure storage at runtime; use CI secrets for pipelines.
- Do not alter seed handling, signing, or cryptography without maintainer approval.
- Runtime registries and chain/type sources must be aligned with the current Polkadot SDK release; coordinate updates with maintainers.
- Use `*.xcconfig` and environment variables for private values; avoid hardcoding secrets in `Info.plist`.
- Keep partner identifiers and buy-provider keys in environment variables or generated CI keys, not committed Swift source.

## Dependencies & Versioning
- Prefer conservative upgrades (patch/minor). Pin major bumps to separate PRs with clear testing notes.
- Summarize upstream changes (link release notes) and provide a rollback plan.
- If aligning to a Polkadot SDK release, ensure iOS utils/runtime dependencies are pinned accordingly (e.g., fearless-utils‑ios or equivalent).

## Preferred Tasks for Agents
- Keep build green: fix warnings, flaky tests, and broken CI when root cause is clear.
- Code hygiene: remove dead code; improve naming; tighten access control.
- Tooling: enforce SwiftLint/SwiftFormat; update configs when safe.
- Tests: add missing unit tests around changed code; stabilize integration tests.
- Docs: keep README/ROADMAP/this guide accurate; small updates are welcome.

## Out of Scope (without prior approval)
- Feature/UI/UX changes.
- Protocol, staking, or on‑chain logic changes.
- Wallet/account management, seeds, encryption, or secure storage changes.
- Adding telemetry/analytics.

## Communication & Escalation
- Use GitHub issues/PRs for decisions and traceability.
- See `CONTRIBUTING.md` for community channels and expectations.
- When in doubt, open an issue and wait for maintainer guidance.

## Sources of Truth
- Roadmap (Aha!): https://soramitsucoltd.aha.io/shared/97bc3006ee3c1baa0598863615cf8d14
- Dev status board: https://soramitsucoltd.aha.io/shared/343e5db57d53398e3f26d0048158c4a2
- Issues: https://github.com/soramitsu/fearless-iOS/issues
- Contributing: ./CONTRIBUTING.md
- Roadmap (repo): ./ROADMAP.md

---

By following these guidelines, agents help keep Fearless Wallet iOS healthy, predictable, and aligned with the published roadmap while minimizing risk to users.

## Build & Archive — End‑to‑End Checklist

The project mixes CocoaPods and Swift Package Manager. Follow these steps in order.

1) Prerequisites (local dev)
- Xcode 15.4+ (Xcode 18 SDK supported; CI pins 15.x when available for SPM/IrohaCrypto stability)
- Ruby: the maintained version in `.ruby-version`; Bundler 4.0.23. See `docs/ruby-toolchain.md`.
- SwiftFormat, SwiftLint (optional for local): `brew install swiftformat swiftlint`

2) Install Pods (always open the workspace)
- From repo root: `scripts/ruby-bundle.sh install` then `scripts/ruby-bundle.sh exec pod install --deployment`
- Open: `open fearless.xcworkspace`

3) Resolve SPM packages
- CLI: `xcodebuild -resolvePackageDependencies -workspace fearless.xcworkspace -scheme fearless`
- Xcode GUI: File → Packages → Reset Package Caches → Resolve Package Versions (if needed)

4) Build & test on Simulator (no signing)
- Build: `xcodebuild -workspace fearless.xcworkspace -scheme fearless -configuration Debug -destination 'platform=iOS Simulator,OS=latest,name=iPhone 15' build`
- Tests: `bash scripts/test-matrix.sh` (runs Debug + Release simulator tests using `fearless.tests` by default)

5) Archive (two options)
- Development archive (local testing without Distribution certs):
  - In Xcode target ‘fearless’ → Signing & Capabilities (Dev config): set Automatic + Apple Development + your team/profile.
  - Then: `xcodebuild -workspace fearless.xcworkspace -scheme fearless -configuration Dev -destination 'generic/platform=iOS' -archivePath "$PWD/build/fearless.xcarchive" clean archive`
- Ad‑hoc archive (CI/Release parity):
  - Requirements on the machine: Apple Distribution certificate for team `YLWWUD25VZ` + ad‑hoc profile `fearlesswallet-dev-adhoc` installed.
  - Project Dev config must be Manual + Apple Distribution + `jp.co.soramitsu.fearlesswallet.dev` + `PROVISIONING_PROFILE_SPECIFIER=fearlesswallet-dev-adhoc`.

6) Service keys (no private pods)
- Every dependency is public; `pod install` and package resolution need no GitHub token.
- Service keys come only from the generated, ignored `CIKeys.generated.swift`. The "Inject keys" build phase renders it from `fearless/CIKeys.stencil` with `scripts/ci/generate-ios-service-configuration.py`, which maps each template argument to one reviewed environment variable (`ARGUMENT_ENVIRONMENT`). Unset variables become empty strings, so local and PR builds need no secrets; the affected services are then unavailable.
- The build phases read the ignored `fearless/env-vars.sh` when it exists; CI can export the same variables instead. Release CI and the owner's `fearless/env-vars.sh` must provide `FL_NOMIS_CLIENT_ID` and `FL_NOMIS_API_KEY` (Nomis account scoring) in addition to the existing variables. `scripts/ci/audit-ios-release-service-configuration.py` fails the Release archive when a required setting is missing.
- The "Inject Google Keys" phase takes the Google sign-in client ID and URL scheme from `GOOGLE_CLIENT_ID` and `GOOGLE_URL_SCHEME` (older names: `FEARLESS_GOOGLE_TOKEN`, `FEARLESS_GOOGLE_URL_SCHEME`, `google_client_id`, `google_url_scheme`) in the same environment.
- A machine set up with the retired private-pod helper can delete its `.env.private` and remove the token the helper stored: `printf 'protocol=https\nhost=github.com\nusername=x-access-token\n\n' | git credential reject`. `scripts/ci/fix-git-url-rewrite.sh` removes token-bearing git URL rewrites that older scripts wrote.

7) IrohaCrypto + SPM stability (Xcode 16/18)
- The reviewed `shared-features-spm` source is pinned by `config/shared-features-source.json`. `scripts/deps/enforce-ssf-pin.sh` verifies that revision in CI, local setup, and tests; it never rewrites resolved packages.
- Dependency-contract validation is centralized in:
  - `scripts/deps/check-dependency-contracts.sh`
- Native crypto stability uses these verify-only compatibility entry points and the package-state audit:
  - `scripts/deps/prepare-native-crypto-checkout.sh`
  - `scripts/deps/apply-native-crypto-package-contract.sh`
  - `scripts/deps/apply-native-crypto-modulemap-contract.sh`
  - `scripts/deps/verify-native-crypto-package-state.sh`
- The reviewed compatibility deltas are in the pinned upstream source. `scripts/spm-shared-features-fixes.sh` verifies that source and must not patch a resolved checkout.

8) Web3 duplication
- The project uses `soramitsu/web3-swift@7.7.7`. Do not add another Web3 source; duplicate packages will cause resolver failure.

## CI Build Requirements (Jenkins)

- Agents must provide Ruby 4.0.7 (or maintained Ruby 3.4) and Bundler 4.0.23. Bootstrap installs the frozen bundle and fails if the reviewed tooling is unavailable; it never falls back to global CocoaPods.
- Environment variables:
  - `DEVELOPER_DIR` (optional): Jenkinsfile auto‑pins to Xcode 15.x if present for SPM stability; otherwise default Xcode is used.
  - `MOONPAY_PUBLIC_KEY`: Moonpay partner public key generated into CI keys for trusted builds.
  - Service keys: the variables named in `ARGUMENT_ENVIRONMENT` in `scripts/ci/generate-ios-service-configuration.py`. Release builds must provide `FL_NOMIS_CLIENT_ID` and `FL_NOMIS_API_KEY` in addition to the existing variables.
- Secrets in PRs:
  - PR builds need no secrets and no GitHub token: there are no private pods, and unset service variables generate empty settings.
- Steps performed before archive:
  - Clean SPM caches; resolve packages if the workspace exists.
  - Run the verified frozen Ruby bundle and `pod install --deployment`.
  - Prepare the native crypto checkout against the repo-owned contract when required by the resolved package state.
- Fastlane lane archives Dev as Ad‑hoc with mapping:
  - `jp.co.soramitsu.fearlesswallet.dev` → `fearlesswallet-dev-adhoc`
  - Ensure the Apple Distribution cert for `YLWWUD25VZ` is installed on the CI keychain.

## Common Build Failures & Fixes

- “No profile … matching ‘fearlesswallet-dev-adhoc’”: install the ad‑hoc profile (and Distribution certificate) on the machine, or switch PR builds to Development signing.
- “umbrella header … IrohaCrypto-umbrella.h not found”: use the pinned `shared-features-spm` revision and run the dedicated native crypto contract scripts / verifier.
- “multiple similar targets ‘Web3’ …”: dedupe to `soramitsu/web3-swift@7.7.7` only.
- “[ios-release-service-configuration] FAIL: <field>: missing required setting”: provide the variable that `ARGUMENT_ENVIRONMENT` in `scripts/ci/generate-ios-service-configuration.py` maps to that field (for example `FL_NOMIS_API_KEY` for `NomisApiKeys.nomisApiKey`) in CI or `fearless/env-vars.sh`.
- “Ambiguous type ‘MetaAccountModel’ / ‘ChainAccountResponse’ in tests”: tests include `fearlessTests/Helper/TestTypeAliases.swift` to resolve ambiguity to app models. If you add conflicting SDK types, keep this shim or qualify uses (`fearless.MetaAccountModel`).
- “JSONRPCEngine conformance missing in tests”: `fearlessTests/Common/Services/ChainRegistry/MockConnection.swift` provides a test engine conforming to the current `JSONRPCEngine` protocol. If the protocol changes upstream, adjust this file accordingly.

## Troubleshooting Raw Archive Output

- To bypass xcpretty and see the actual error:
  - `set -o pipefail; xcodebuild -workspace fearless.xcworkspace -scheme fearless -configuration Dev -destination 'generic/platform=iOS' -archivePath "$PWD/build/fearless.xcarchive" clean archive | tee build/archive.raw.log`
  - Then: `tail -n 300 build/archive.raw.log`
