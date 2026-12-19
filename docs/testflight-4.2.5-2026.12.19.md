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

## Unchanged release gates

- SORA (Iroha) production sends stay disabled (`releaseEnabled: false`). SORA Minamoto
  stays hidden unless an account was explicitly imported.
- Universal-wallet TON mainnet sends stay behind `TonProductionSendReleasePolicy`.
- Passkey backup stays off.
