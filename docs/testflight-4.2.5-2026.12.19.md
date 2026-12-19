# Fearless iOS 4.2.5 (2026.12.19)

Status: **local release candidate**. Not uploaded to App Store Connect. 2026.12.14 was
qualified locally but never uploaded, so the latest consumed 4.2.5 build is still
2026.11.25.

This build combines the TON release line (12d46d87e) with the December Solana, SORA and
contacts work.

## What's New

- Send a Solana token held in several token accounts as one payment. Max leaves out
  frozen balances.
- Use Toncoin on TON Mainnet and TON Testnet. Existing TON Connect sessions on a
  retired bridge use the current bridge.
- Amounts, network choices and history stay with the asset you opened.
- Network status on the wallet screen, plus contacts and network selection fixes.
- View XOR balance, activity and a receive address on SORA Minamoto Mainnet. Sending
  on Minamoto is not available yet.

## Unchanged release gates

- SORA (Iroha) production sends stay disabled (`releaseEnabled: false`, unavailable
  production signer, Nexus send gate closed). Minamoto is read-only.
- Universal-wallet TON mainnet sends stay behind `TonProductionSendReleasePolicy`.
- Passkey backup stays off.

## Local validation

- iOS: the full `fearlessTests` suite on an iOS 27.0 simulator with ad hoc signing passed
  at f8372232b: 13,864 tests, 13,791 passed, 73 skipped, 0 failures. Ten
  `IrohaToriiClientTests` cases missing from that run were restored afterwards and run
  separately on the final source.
- Mac 1.0.3: Swift package tests and a Debug app build passed.

Evidence, commits and hashes are under `build/reports/integration-20261219/apple/` in the
Fearless workspace.
