# Swift dependency pin refresh — 23 October 2026

All three committed SwiftPM resolutions now use the same updated versions and
immutable revisions. Package families remain unchanged.

| Package | Previous | Updated |
| --- | --- | --- |
| swift-crypto | 4.3.0 | 4.5.2 |
| swift-nio | 2.100.0 | 2.101.0 |
| swift-nio-http2 | 1.40.0 | 1.45.0 |
| swift-nio-ssl | 2.36.0 | 2.37.2 |

These remove the exact-commit advisory matches for X-Wing encapsulated-key
length validation, RSA key parsing, WebSocket frame handling, HTTP/2 header
validation and certificate name parsing. A matching package advisory does not
establish that every affected server/parser API is reachable from this wallet.

SoraKeystore still uses the content of tag `1.0.2`, now locked directly to its
peeled commit `121f5a82bf8d999b5954019ea06811c0922c08c4`. CocoaPods regenerated
the lockfile, and a subsequent `pod install --deployment` verified no changes.
The published shared-features source revision remains unchanged by this patch.

Validation commands:

```sh
bundle exec pod install --deployment
bash scripts/deps/check-dependency-contracts.sh
bash scripts/audit-public-artifacts.sh
xcodebuild -resolvePackageDependencies -workspace fearless.xcworkspace \
  -scheme fearless -clonedSourcePackagesDirPath build/SourcePackages \
  -onlyUsePackageVersionsFromResolvedFile
SOURCE_PACKAGES_DIR="$PWD/build/SourcePackages" xcodebuild \
  -workspace fearless.xcworkspace -scheme fearless -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -clonedSourcePackagesDirPath build/SourcePackages \
  -derivedDataPath build/DerivedData -onlyUsePackageVersionsFromResolvedFile \
  -jobs 2 ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
```

On the legacy system Ruby bundle, preloading `logger` (`RUBYOPT=-rlogger`) may
be needed before CocoaPods. The separate Ruby build-tool advisory findings
require a supported toolchain migration; this Swift pin patch does not resolve
them. CocoaPods versions also lack OSV ecosystem coverage, so a clean Swift
advisory scan is not a whole-toolchain or release certification.

## Subsequent integration

The follow-up library integration updates shared-features to the reviewed
sr25519 dependency fix. Ruby tooling is now qualified under the maintained
bundle documented in [ruby-toolchain.md](ruby-toolchain.md); the legacy Ruby
paragraph above records the initial pin-only change and no longer describes
the current setup. Use `scripts/ruby-bundle.sh exec pod install --deployment`.
