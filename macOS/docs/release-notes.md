# Fearless for macOS release notes

## 1.0.3 (2026.12.23)

Status: local release candidate, not submitted to the Mac App Store. It replaces build 2026.12.19 on TestFlight, which could
not make the first payment of a new SORA Taira account.

- Send USDC and USDT on Solana. A payment can draw from up to 16 token accounts of the
  same token. Max leaves out frozen balances.
- Send test XOR on SORA Taira. SORA Minamoto XOR balances and activity stay view-only. The first
  payment of an account costs 0.01715 XOR, because it also writes the account's key to the ledger.
- Connect websites over WalletConnect, TON Connect and Iroha Connect from one
  **Connect Website** window, and manage them under **Connected websites**.
- Recover older wrapped SegWit Bitcoin with **Find older Bitcoin…**.
- When the answer to a payment is lost, the wallet checks with the network before it signs another
  one from the same account, and tells you when the earlier payment may have gone through.

## 1.0.2 (2026.12.16)

- TON Mainnet and TON Testnet, with amount guards and activity, assets and balances
  scoped to visible accounts.
