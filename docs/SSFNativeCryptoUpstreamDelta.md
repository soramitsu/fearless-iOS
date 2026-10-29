# SSF Native Crypto Upstream Delta

The current local, unpublished SDK candidate is
`50687e84f04004f189d189675989ad76b666581f`, based on
`4323032511ee788b178aa3f9ed05e2518ee21c74`. Its only new SDK change selects the
reviewed local Starscream Host-header repair; native crypto source is unchanged.
`config/shared-features-source.json` binds the commit/tree and local evidence under
`docs/dependency-reviews/`. The baseline includes the compatibility source from
[shared-features-spm PR #82](https://github.com/soramitsu/shared-features-spm/pull/82)
and subsequent reviewed changes. Those upstream PRs are baseline provenance,
not publication or review of the current local child commit.
Build paths verify every dependency file, including ignored/untracked additions;
the former patch entry points perform the same read-only verification. Passing
source checks does not constitute production approval. Independent review, local
build/test validation and final wallet/distribution acceptance remain required.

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
