# Fearless iOS 4.2.5 (2026.12.19)

Status: **on TestFlight** since 23 December 2026, for the internal group and the public
beta group. Not submitted to the App Store. [2026.12.24](testflight-4.2.5-2026.12.24.md)
replaces it.

This build combines the TON release line (12d46d87e) with the December Solana, SORA and
contacts work, the payment and key-storage fixes of 20 to 23 December and support for
Iroha data model 5. Mac 1.0.3 (2026.12.19) comes from the same commit;
its build 2026.12.23 adds the fee of an account's first SORA Taira payment.

## What's New

- Send a Solana token held in several token accounts as one payment. Max leaves out
  frozen balances.
- Use Toncoin on TON Mainnet and TON Testnet. Existing TON Connect sessions on a
  retired bridge use the current bridge.
- Amounts, network choices and history stay with the asset you opened.
- Network status on the wallet screen, plus contacts and network selection fixes.
- When the result of a payment is unknown, the wallet checks with the network before it
  signs another one from the same account, and tells you if the earlier one may have gone
  through.
- A TON message signed for a website lasts at most five minutes.
- An Ethereum key file that does not hold the key of its account is refused on import.
- SORA Taira Testnet works again after its restart on 22 December 2026. Your Taira address
  is new; your words and other addresses are the same. An address from before the restart
  is refused as a recipient.
- View XOR balance, activity and a receive address on SORA Minamoto Mainnet. Sending
  on Minamoto is not available yet.

## Unchanged release gates

- SORA (Iroha) production sends stay disabled (`releaseEnabled: false`, unavailable
  production signer, Nexus send gate closed). Minamoto is read-only.
- Universal-wallet TON mainnet sends stay behind `TonProductionSendReleasePolicy`.
- Passkey backup stays off.

## Local validation

- iOS: the full `fearlessTests` suite on iOS 27.0 simulators with ad hoc signing passed at
  7e3325d8f: 14,222 tests, 14,129 passed, 93 skipped, none failed. Only Mac tests and this file change after that commit.
- Mac 1.0.3 at cf894f11b: 292 engine tests (17 of them opt-in and skipped), 738 interface
  tests, 31 core tests and the website connection tests passed.
- Not checked: a phone or tablet, and a live SORA payment on the restarted Taira network.
  The Mac app can send there; the iOS app cannot yet.

Evidence, commits and hashes are under `build/reports/integration-20261219/apple/`,
`build/reports/iroha-dm5-20261223/apple/` and `output/release-4.2.5-20261223/` in the Fearless
workspace.
