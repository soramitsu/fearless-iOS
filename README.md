### Fearless Wallet iOS
[![Apple Store](https://img.shields.io/badge/Apple%20Store-iOS-Silver?logo=apple)](https://apps.apple.com/us/app/fearless-wallet/id1537251089)

![logo](/docs/fearlesswallet_promo.png)

## About
Fearless Wallet is a mobile wallet designed for the decentralized future on the Kusama and Polkadot network, with support on iOS and Android platforms. The best user experience, fast performance, and secure storage for your accounts. Development of Fearless Wallet is supported by Kusama Treasury grant.

[![](https://img.shields.io/twitter/follow/FearlessWallet?label=Follow&style=social)](https://twitter.com/FearlessWallet)

## Roadmap
Fearless Wallet roadmap is available for everyone: [roadmap link](https://soramitsucoltd.aha.io/shared/97bc3006ee3c1baa0598863615cf8d14)

For repository-specific details, see `ROADMAP.md`.

## Agents Guide
Guidelines for automation and agent contributions: see `AGENTS.md`.

SPM/SSF stability notes and scripts: see `docs/SSFStability.md`.

## Dev Status
An app-owned single-key storage observation repair is prepared for local review. It
registers the observer and reads its first value atomically on the Core Data writer
context, then delivers ordered immutable snapshots and changes. The stash provider
and pinned SDK sources are unchanged. The deterministic startup baseline and new
lifecycle/error controls must pass before full Debug/Release requalification; this
prepared change does not establish a new release or coverage result.

Track features development: [board link](https://soramitsucoltd.aha.io/shared/343e5db57d53398e3f26d0048158c4a2)

## Testing

Run `bash scripts/test-matrix.sh` for the complete unit and integration scheme in
Debug and Release. It selects an available simulator; to specify one, pass
`fearless.tests 'platform=iOS Simulator,id=<UDID>'`. The script verifies reviewed
SDK sources before each configuration and rebuilds only this checkout's package
state when binary-artifact paths are stale. Builds use two jobs by default
(`FEARLESS_XCODE_BUILD_JOBS` overrides this), with simulator test execution serial.

Live network integration cases have their own existing opt-in and availability
checks. Report skipped tests separately from executed tests.

## Dependency security pins

Ruby tooling requires Ruby 3.2+ and Bundler 2.5.23. Select a supported Ruby in
`PATH`, then install the frozen CocoaPods bundle:

```sh
gem install --user-install bundler -v 2.5.23 --no-document
bash scripts/bundle.sh pods install --jobs 2
bash scripts/bundle.sh pods exec pod install
```

The root Gemfile pins ActiveSupport 7.2.3.1 for its number-helper and SafeBuffer
security fixes. macOS system Ruby 2.6 is no longer supported. Local and CI setup
use this bundle instead of global CocoaPods. The separate Fastlane bundle and
release wrapper use Fastlane 2.241.1 with patched rubyzip 3.4.0; see
`fastlane/README.md` for setup. Bootstrap agents need the same Ruby/Bundler.

`Packages/FearlessDependencies/Package.swift` explicitly pins patched Swift Crypto
and SwiftNIO releases, including NIO HTTP/2 and NIO SSL. These require a Swift 6.1+
Xcode toolchain; validation uses Xcode 27. Update those constraints
and regenerate `Package.resolved` through SwiftPM. Keep the workspace and project
lockfiles identical and resolve the standalone aggregator package as well:

```sh
xcodebuild -resolvePackageDependencies -workspace fearless.xcworkspace -scheme fearless.tests -clonedSourcePackagesDirPath SourcePackages
cp fearless.xcworkspace/xcshareddata/swiftpm/Package.resolved fearless.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
swift package --package-path Packages/FearlessDependencies resolve
bash scripts/deps/check-dependency-contracts.sh
```

After any dependency change, run the full test matrix. Rolling back a security
update reintroduces the affected versions; preserve the new pins while reverting
unrelated compatibility changes where possible.

## Configuration
Partner and release identifiers are supplied by environment variables or CI key
generation, not committed source. For public local builds, unset values resolve
to empty strings and the affected buy-provider flows are unavailable.

Moonpay:
- `MOONPAY_PRODUCTION_SECRET`
- `MOONPAY_TEST_SECRET`
- `MOONPAY_PUBLIC_KEY`

## License

Fearless Wallet iOS is available under the Apache 2.0 license. See the LICENSE file for more info.


## Validation and scheduler regressions

`DataValidationRunnerTests` covers warning acknowledgement, restarted runs, reentrant completion and retained state. Asynchronous validators must retain the supplied `DataValidatingDelegate` in their confirmation action until that action is confirmed or dismissed. Current transfer, staking and WalletConnect warning presenters do this. The runner holds its pending continuation weakly to avoid a retain cycle; the retained confirmation action keeps a temporary runner alive. Discarding the action releases that runner without completing validation. Each supplied continuation can acknowledge only its own warning once, and restarting validation invalidates previous actions. The runner's direct acknowledgement method forwards only to a currently retained pending continuation.

`SchedulerTests` covers cancellation and replacement after callback delivery has been queued, callback queue selection, callback lifetime, and delegates that synchronously cancel or schedule the next notification. Callback delivery occurs outside the scheduler lock and is checked against the active notification.

Run these suites locally with `-only-testing:fearlessTests/DataValidationRunnerTests -only-testing:fearlessTests/SchedulerTests` on the `fearless.tests` scheme. For Release simulator validation, use `ENABLE_TESTABILITY=YES EXCLUDED_ARCHS=x86_64` as in `scripts/test-matrix.sh`. These focused regressions do not replace the full native suite or device/release qualification.

### Event observer lifecycle regression coverage

`EventCenterTests` covers weak registration and queued-delivery ownership, selective removal, remove/re-add isolation, duplicate registration, event ordering, queue selection, reentrant callbacks and unregistering during deinitialization. Each registration now has its own invalidation token: once the asynchronous removal is processed, pending delivery for that registration is discarded. A callback that has already begun delivery may finish. Callback execution occurs outside the token lock, so observers can remove themselves or publish another event. Pending registration and delivery do not extend an observer's lifetime.

### File persistence and duration regression coverage

`FileRepositoryFailureTests` checks failed destinations, producer errors, cancellation, replacement of longer content, empty files, copy conflicts and missing-file behavior. Writes now use throwing atomic Foundation writes so a failed save cannot report success. `TimeFormatterTests` checks minute/hour boundaries and large elapsed durations; minute calculation uses the original seconds and retains minutes beyond an hour. Local simulator validation also includes the existing `FileManagerTests`.

### Local whole-app coverage

Run the complete `fearless.tests` scheme with `-enableCodeCoverage YES`. For local simulator Keychain tests, use ad-hoc signing (`CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Automatic PROVISIONING_PROFILE_SPECIFIER=`); disabling signing omits the entitlement required by the real Keychain. Keep the existing Release arm64 destination and derived-data path when reusing a warm local build. `-collect-test-diagnostics never` avoids lengthy automatic system-diagnostic collection during expected regression failures while retaining XCTest results and coverage.

Export coverage with `xcrun xccov view --report --json <result.xcresult>` and pass it to `python3 scripts/report-app-coverage.py <xccov.json> --output <report.json>`. The default 80% executable-line gate includes every app-authored module, including UI. It separates only `R.generated.swift`, retains the full raw app-target total, and inventories source files without coverage mappings. Supply `--compiler-source-list <arm64/fearless.SwiftFileList>` to distinguish declaration-only compiled files from files absent from the target. Swift branch counters are not exposed by this toolchain; the report does not invent a branch percentage. Validate the reporting boundary with `python3 scripts/test-report-app-coverage.py`.

The local coverage campaign remains open. The latest accepted full Debug simulator suite at source `fd832c0b90999dba50e5ebffdc2caaa7725842df` passed 5,094 tests with 56 existing skips and measured 147,906 / 293,148 app-authored executable lines (50.45%). The raw app target, including generated resource accessors, measured 153,415 / 308,390 lines (49.75%). The source-bound report is retained under `output/mobile-release-revalidation-20261028/ios/post-drafts-fixture-revalidation/qualification-fd832c0b9099/coverage-full-debug/`; this remains below the requested 80% target.

The validator coverage batch adds 137 state, factory and confirmation tests plus 19 targeted regressions for payout labels, nomination capacity, exposure prerequisites, and stale selection bounds. Its bounded repairs preserve the payout recipient, validate the intended delegation amount, refresh fees for a first empty delegator snapshot, remove selected targets consistently, and correct commission/APR display. Focused red/green evidence is retained separately under `output/coverage-80-2026-10-26/`; these focused runs do not replace the full-app coverage checkpoint.

The expansion exercises screen localization and rebinding, staking state transitions and payout retention, countdown boundaries, validator rows, alert layout reuse, and analytics history/date/selection handling. Regressions now prevent negative-index chart crashes, NaN empty averages, server-order-dependent rewards and stake, omitted calendar boundary data, and empty stake amounts silently becoming zero.

The latest controller and catalog regressions cover bond/unbond/rebond input ownership, selection and fee localization, focused-field keyboard visibility, contact replacement and stale table callbacks, and Polkamarkt snapshot cancellation and fallback failures. All 44 new cases pass in the full simulator suite.
