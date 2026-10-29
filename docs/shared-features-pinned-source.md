# Pinned shared-features source

The wallet's dependency source is bound by `config/shared-features-source.json`.
The current local, unpublished SDK commit is
`50687e84f04004f189d189675989ad76b666581f`, based on reviewed upstream source
`4323032511ee788b178aa3f9ed05e2518ee21c74`. Its only change is the Starscream pin.
The transport contract selects local, unpublished commit
`28f5a6250dfde86e55d894fe184c846820003e2b`, based on
`c26d9665fc44fd55aa1170427b1aef007a944fd7`, to omit default ports from generated
WebSocket Host headers while preserving explicit overrides and nondefault ports.

Schema 1 retains the existing upstream PR URL contract. Schema 2 binds a local
review manifest under `docs/dependency-reviews/` by SHA-256. That manifest names
the exact candidate and baseline commits/trees, a retained canonical Git patch,
an independent source review, and local validation evidence. Every referenced
artifact must be a regular file below that directory with the expected digest;
symlinks and path traversal are rejected. Full checkout verification also checks
baseline ancestry/tree and compares the committed diff with the reviewed patch.
Pin-only verification checks identities and retained evidence, not checkout bytes.
The evidence files record their actual scope; passing dependency checks does not
claim that wallet integration tests or distribution acceptance have passed.

PR #84 (stacked on #83 and #82) and Starscream PR #5 describe the respective
baseline source. They are not reviews of these unpublished child commits. PR #81
targets a different API/storage line and cannot replace this pin without separate
wallet migration qualification. All eleven carried compatibility deltas remain.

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

Local setup, the test matrix, and the Xcode build phase all run this read-only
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
independent review, local build/test validation, final wallet source, native symbol
coverage and store-delivered upgrade acceptance are separate required gates.

For unpublished commits, retain local Git bundles and use a fresh, isolated
package cache populated from those exact commits. The repository URLs in both
resolver files remain the canonical upstream identities; any local transport
mapping used to obtain the objects must be recorded separately. Do not replace
pins with filesystem package identities or patch existing resolved checkouts.
Both app resolver files and the SDK's `Package.swift` determine the app graph;
the SDK repository's historical top-level `Package.resolved` is unchanged.
