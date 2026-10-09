# Registry snapshots

`chains_v13_20261009.json` is a byte copy of
`https://raw.githubusercontent.com/soramitsu/shared-features-utils/master/chains/v13/chains.json`
(the registry `ApplicationConfig.chainsSourceUrl` reads in release builds) fetched on 2026-10-09.

- sha256: `fa6f0e23cd87dfb3e5536980591dd22ae30e49bf59d04dc2a0b31fc53237ea66`
- 116 chains

Do not edit snapshots in place. Add a new dated file instead, so tests that pin a snapshot keep their meaning.
This folder is an Xcode folder reference: files added here are bundled into `fearlessTests` under
`Registry/` without editing `project.pbxproj`.
