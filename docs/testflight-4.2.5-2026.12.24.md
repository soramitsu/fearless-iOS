# Fearless iOS 4.2.5 (2026.12.24)

Status: **on TestFlight** since 24 December 2026, for the internal group and the public
beta group. Not submitted to the App Store. It replaced
[2026.12.19](testflight-4.2.5-2026.12.19.md) and keeps everything in it.
[2026.12.25](testflight-4.2.5-2026.12.25.md) replaces it.

## What's New since 2026.12.19

- The import page no longer shows black boxes behind the phrase field and the Advanced row.
- The node list, the add-node page and the warning sheet have the app's navy background
  instead of pure black.
- The staged code for native SORA payments allows for the key that an account's first Taira
  transaction writes. The app still cannot send there, so no screen changes.

The release gates are the same as in 2026.12.19.

## Local validation

- The full `fearlessTests` suite on iOS 27.0 simulators with ad hoc signing passed at
  b34064d9a: 14,225 tests, 14,132 passed, 93 skipped, none failed. Only the build number,
  the release scripts that carry it and the notes change after that commit.
- On a simulator, 2026.12.19 installed over the public 4.2.4 kept the PIN, the recovery phrase
  and 54 of 55 addresses. Taira's is new, as expected since the network's restart.
- Not checked: a phone or tablet, and the update from 2026.12.19 to this build.

Evidence and hashes are under `build/reports/first-fee-20261223/` and
`output/release-4.2.5-20261224/` in the Fearless workspace.
