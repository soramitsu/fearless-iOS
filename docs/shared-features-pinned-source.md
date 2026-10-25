# Pinned shared-features source

The wallet's dependency source is bound by `config/shared-features-source.json`.
The current pin is reviewed commit `c9592e0690e5700e7dfeccccdf536ded6e1c9474`
from [PR #89](https://github.com/soramitsu/shared-features-spm/pull/89), merged
with PR #87 (native dependencies) and PR #85 (Bokolo QR removal and source-built
Ed25519/BLAKE2) into `feature/neon-fix-fearless`. It retains the merged PR #88/#84/#83/#82 changes for XCM encoding,
read-only XCM, guarded RPC, keystore framing and wallet compatibility.
The guarded transport remains bound by `config/starscream-source.json` to
Starscream PR #5 at `c26d9665fc44fd55aa1170427b1aef007a944fd7`.
PR #81 targets a different API/storage line and cannot replace this pin without
separate wallet migration qualification.

The current SDK repairs final-component NMap decoding and chain/types-sync
completion handling. Its Ed25519 signer passes a complete expanded key and uses
a defined nonce prefix, while preserving public keys and 32-byte serialized
scalars. The app tests signing through persisted mnemonic, seed and keystore
imports. The existing malformed-backup framing and password-failure behavior
remain covered by the backup and keystore tests.

Bokolo merchant QR decoding and its MPQRCoreSDK binary have been removed; normal
Bokolo token transfers keep their xorless transfer path. Ed25519 and BLAKE2 now
compile from pinned C sources into the app, so the dSYM helper expects only the
remaining sr25519lib stub. Native sr25519 archive provenance is recorded in
`docs/sr25519-native-provenance.md`; its reviewed upgrade is unchanged from SDK
`7dc1460c113f38f7f47012ebc8d6adceb3ad8cb9`.

To roll back, revert this app adoption as a unit, including flow cleanup,
dependency guards, dSYM expectations and all pin sites. The previous release
commit is `2e2cd0a47361208cec762a89cd3658dc567d360f`, pinned to SDK
`293b3cb5cd8ab276cbd041093cf6a195d7be3ed6` and tree
`14f3a15c7e3c044dda3df8ec163164c7d3b339ea`. Restoring only the old SDK pin would
leave the QR API and native-framework expectations inconsistent.

`scripts/deps/verify-shared-features-source.py` checks both resolver files, the
Xcode project and FearlessUtilsCompat against that source contract. Both resolver
files must also select the exact Starscream revision; a missing transport contract
or ambiguous JSON field fails verification. After package resolution it verifies
both actual checkouts and the shared SDK's transport dependency declaration. For
each checkout it checks HEAD, Git tree, staged changes, each file's exact Git blob
identity and executable mode, symbolic links, missing files, and additional files
including ignored files. It uses only the explicit `SOURCE_PACKAGES_DIR`, or the
workspace's `SourcePackages` default, and never falls back to another checkout.
An existing stale/modified checkout must be preserved and replaced by a freshly
resolved candidate; no build helper will repair it in place.

CI, local setup, the test matrix, and the Xcode build phase all run this read-only
verification. The four historical patch helper entry points are compatibility
wrappers for the verifier. Pin enforcement verifies instead of rewriting pins.
There is no exception that permits a dirty dependency in a production build.

For an isolated cache, pass both
`-clonedSourcePackagesDirPath /absolute/path/to/SourcePackages` and
`SOURCE_PACKAGES_DIR=/absolute/path/to/SourcePackages` to `xcodebuild` so its build
phase verifies the checkout actually compiled. Readiness commands use that same
`SOURCE_PACKAGES_DIR` environment variable.

Run:

```sh
python3 scripts/deps/test-shared-features-source.py
bash scripts/deps/test-shared-features-delta-report.sh
SOURCE_PACKAGES_DIR=/absolute/path/to/SourcePackages \
  bash scripts/deps/audit-shared-features-delta-report.sh --require-ready
```

`removalReadiness=ready` means resolved dependency patching has been removed and
the actual candidate source matches its pin. `releaseQualified` stays false:
independent review, protected-branch CI, final wallet source, native symbol
coverage and store-delivered upgrade acceptance are separate required gates.
