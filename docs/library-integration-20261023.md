# Reviewed native library integration — 23 October 2026

The app now pins shared-features source revision
`7dc1460c113f38f7f47012ebc8d6adceb3ad8cb9`, tree
`84133bde7d4a0de18508d213b7d75966ece7d0cb`, in the Xcode project,
FearlessUtilsCompat manifest, both consuming SwiftPM lockfiles and the source
contract. [Source PR 87](https://github.com/soramitsu/shared-features-spm/pull/87)
contains the single reviewed dependency update on top of PR 85's published
source-provenance changes.

The revision updates Schnorrkel/dalek/rand and cbindgen and includes the rebuilt
sr25519 device/simulator archives. Public C symbols, failure enum values and
legacy key derivation are preserved. The immutable source verifier still hashes
every tracked file and rejects modifications or additional files. The new
`sr25519-patched-native-dependencies` carried delta is part of the contract.
There is no post-resolution patching or dependency verification bypass.

The initial local build used a task-local object cache before publication. A
separate empty repository then fetched the published revision directly from
GitHub and verified its tree and archive hashes. The consuming arm64 simulator
app build passed against that exact tree. All 31 selected wallet tests passed
on iOS 27.0 (iPhone 17 Pro simulator): one Ethereum address test, 12 signing
wrapper tests, 10 sr25519 known-answer tests and eight keystore export tests,
with no failures or skips. The build-time source guard verified 1,269 exact
SDK and transport files, and a post-test verification also passed.

With a custom package directory, pass
`SOURCE_PACKAGES_DIR` to the build phase verifier as well as Xcode:

```sh
SOURCE_PACKAGES_DIR="$PWD/build/SourcePackages" xcodebuild \
  -workspace fearless.xcworkspace -scheme fearless -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  -clonedSourcePackagesDirPath "$PWD/build/SourcePackages" \
  -derivedDataPath "$PWD/build/DerivedData" \
  -onlyUsePackageVersionsFromResolvedFile \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build
```

The separate in-progress EDSigner nonce-derivation repair is not part of this
source revision. Source publication and simulator qualification do not claim a
signed store release or physical-device validation.
