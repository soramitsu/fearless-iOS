# Fearless iOS 4.2.5 (2026.12.25)

Status: **local release candidate**. Not uploaded to App Store Connect. It replaces
[2026.12.24](testflight-4.2.5-2026.12.24.md), which testers have, and keeps everything in it.

## What's New since 2026.12.24

- After an unlock, every wallet with a stored recovery phrase gets the accounts it lacks,
  TON included. Before, only the selected wallet did, and only within a minute of the unlock.
  Existing accounts and separately imported TON wallets are never replaced.
- Tapping TonConnect in a wallet without a TON account asks for the PIN or biometrics, adds the
  account and opens TonConnect. A wallet with no stored phrase is offered phrase entry or the
  wallet list. One made from an Ethereum key alone is told that TON cannot be added.
- A balance that arrives while the stored balances load at launch is kept. Before, the older
  stored amount could replace it until the balance next changed.
- SORA Taira Testnet uses the ledger that `taira.sora.org` serves, with data model 4. Build
  2026.12.24 expects the ledger of the 22 December reset and refuses it. The Taira address is the
  one from before that reset.

The release gates are the same as in 2026.12.24.

## Local validation

- The full `fearlessTests` suite on iOS 27.0 simulators with ad hoc signing passed at
  c89313d84: 14,250 tests, 14,157 passed, 93 skipped, none failed. After that commit come the
  build number, the release scripts that carry it, the notes and the Taira ledger. The tests of
  Iroha accounts, addresses and connections run again for that change.
- The new launch-balance test fails without the balance fix and passes with it.
- Not checked: the new TonConnect messages and the added accounts in the running app, a phone
  or tablet, and the update from 2026.12.24 to this build.

Evidence and hashes are under `output/ton-enroll-20261224/` and
`output/release-4.2.5-20261225/` in the Fearless workspace.
