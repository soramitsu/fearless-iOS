# SSF Native Crypto Upstream Delta

The iPad crash-fix candidate pins source revision
`70fe499d2e78592b1c61d17d563b5041591abf67`, a direct child of the previously
pinned `4323032511ee788b178aa3f9ed05e2518ee21c74`.
`config/shared-features-source.json` binds its commit and tree. Build paths verify
every dependency file against that source, including ignored/untracked additions;
the former patch entry points still perform read-only verification.

The new commit removes the shared mutable extrinsic-extension alias cache and
locks the extrinsic diagnostic logger's shared state. It preserves extension
matching and SCALE encoding. Nine SDK regression tests are mirrored verbatim in
`fearlessTests/Common/ExtrinsicCheckTests.swift`; captured-runtime payload tests
also cover Westend v12/v14 and all three Asset Hubs.

Publication status (29 October 2026): the new commit is local and has not been
pushed because GitHub access to `soramitsu/shared-features-spm` is unavailable.
The contract's existing PR #84 URL records the inherited dependency provenance;
it does **not** represent review or publication of this new crash fix. The local
source branch is `codex/extrinsic-cache-race`. A Git bundle, source hashes,
sanitizer reproduction/fix logs, and app validation receipts are retained under
`build/reports/ipad-native-20261029/crash-fix/` in the Fearless workspace.
Publish this exact commit and update the review URL before distributing a release.
Local testing consumes the exact committed source via the existing SwiftPM Git
cache; no resolved source files are patched.

This project does not use hosted CI. Release acceptance requires the local
build/test and artifact-integrity results for the final combined release source,
plus the wallet upgrade and distribution checks. A passing local crash-fix test
is not approval to publish a production build.

The historical native crypto package-state contract below was previously carried
locally for this base revision:

- Revision:
  - `3ad0fe928333c9ac28972e3669ca733c6972f060`

## Required upstream changes

### 1. `Sources/IrohaCrypto/include/module.modulemap`

Expected contents:

```modulemap
framework module IrohaCrypto {
    umbrella "."

    export *
    module * { export * }
}
```

Reason:
- avoids the umbrella-header path-resolution failure seen under the current Xcode/SwiftPM dependency scanner

### 2. `Sources/IrohaCrypto/include/IrohaCrypto-umbrella.h`

Expected contents:

```objc
// Temporary umbrella header to satisfy IrohaCrypto module.modulemap
#import <Foundation/Foundation.h>
```

### 3. `Sources/IrohaCrypto/IrohaCrypto-umbrella.h`

Expected contents:

```objc
// Temporary umbrella header to satisfy IrohaCrypto module.modulemap
#import <Foundation/Foundation.h>
```

Reason:
- current toolchains may look for the umbrella header from either the include directory or the parent source directory

### 4. `Package.swift` `IrohaCrypto` target

Expected linker settings block:

```swift
            linkerSettings: [
                .linkedFramework("sorawallet")
            ]
```

Reason:
- the three crypto XCFrameworks are static archives wrapped as frameworks and should not be embedded into the app bundle
- only the dynamic `sorawallet` framework still needs an explicit link directive here

## Repo-owned contract sources

These repo files are the canonical local source of truth:

- `scripts/deps/templates/IrohaCrypto.module.modulemap`
- `scripts/deps/templates/IrohaCrypto-umbrella.h`
- `scripts/deps/templates/IrohaCrypto.linker-settings.swiftfrag`
- `scripts/deps/export-native-crypto-upstream-delta.sh`

## Exporting the delta

To produce a portable directory of the current upstream delta:

```bash
bash scripts/deps/export-native-crypto-upstream-delta.sh
```

This writes:

- `build/native-crypto-upstream-delta/Sources/IrohaCrypto/include/module.modulemap`
- `build/native-crypto-upstream-delta/Sources/IrohaCrypto/include/IrohaCrypto-umbrella.h`
- `build/native-crypto-upstream-delta/Sources/IrohaCrypto/IrohaCrypto-umbrella.h`
- `build/native-crypto-upstream-delta/IrohaCrypto.linker-settings.swiftfrag`

That output is intended to be the handoff artifact for upstreaming or vendoring the remaining `shared-features-spm` native crypto delta.

For release review and upstream handoff, generate the full shared-features bundle:

```bash
bash scripts/deps/export-shared-features-upstream-delta.sh
```

This writes `build/shared-features-upstream-delta` with the machine-readable
`shared-features-delta-report.json`, the native crypto export, a deterministic
`handoff-manifest.json`, and a README that lists every carried delta and removal
blocker.

## Exit condition for Milestone 3

Milestone 3 is complete when the pinned `shared-features-spm` source already contains this delta and the repo no longer needs to mutate the resolved checkout after package resolution.
