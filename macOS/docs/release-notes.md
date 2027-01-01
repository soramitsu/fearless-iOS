# Fearless for macOS release notes

## 1.0.4 (2027.1.1)

Status: local release candidate. Not signed, uploaded or submitted.

- See every SPL and Token-2022 token your Solana account holds. Tokens that Fearless has not
  verified say so. If a lookup fails, the last known amount stays and says it was not updated.
- Wallets with many Solana tokens load, and website swaps can be reviewed, while the first Solana
  node is down.
- Send any SPL or Token-2022 token you hold. Review shows the token's own transfer fee, if it has
  one, and the deposit for a recipient who does not have an account for the token yet.
- See, receive and send TON tokens (jettons) such as USD₮.
- Add a comment (memo) to a TON payment. Activity shows the comments of your payments.
- A Toncoin payment no longer stops with "The TON payment or fee changed" when only the rent for
  the wallet's storage grew while you read the review.

## 1.0.3 (2026.12.26)

Status: release candidate for the Mac App Store. It replaces builds 2026.12.19 and 2026.12.23 on TestFlight, which expect the
SORA Taira ledger of the 22 December reset and refuse the one that `taira.sora.org` serves.

- Open Polkaswap from the sidebar, choose the tokens and check the quoted rate before you swap.
- When a TON website reopens a locked wallet, unlock it to see the request. If the connection has expired, reconnect from the website.
- Send USDC and USDT on Solana. A payment can draw from up to 16 token accounts of the
  same token. Max leaves out frozen balances.
- Send test XOR on SORA Taira. SORA Minamoto XOR balances and activity stay view-only.
- Approve a website's connection, signature or transaction with one press of Touch ID. The app
  password stays available under **Use Password**. When the wallet is locked, a website's request
  brings the lock screen forward first. A request cannot be approved in its first moment on screen,
  so a click that was meant for the one before approves nothing.
- Review and sign a TONSwap bridge transfer from SORA Taira to TON Testnet over Iroha Connect. Other
  bridge routes are refused.
- A website that asks to request transactions gets that permission unless you clear it. You still
  review and approve every transaction.
- Connect websites over WalletConnect, TON Connect and Iroha Connect from one
  **Connect Website** window, and manage them under **Connected websites**.
- Recover older wrapped SegWit Bitcoin with **Find older Bitcoin…**.
- When the answer to a payment is lost, the wallet checks with the network before it signs another
  one from the same account, and tells you when the earlier payment may have gone through.

## 1.0.2 (2026.12.16)

- TON Mainnet and TON Testnet, with amount guards and activity, assets and balances
  scoped to visible accounts.
