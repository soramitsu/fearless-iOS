# TON Production Send Readiness (iOS)

Status: **BLOCKED / fail closed**. This document and
`config/ton-production-send-readiness.json` record the evidence that is still
missing for general universal-wallet TON mainnet sends. The Release policy remains
`TonProductionSendReleasePolicy(isEnabled: false)`, with no environment,
remote-config, or runtime override.

## Required release evidence

The switch may be turned on only when all four items are recorded and a named
person has reviewed them:

1. **Wallet V4R2 fee parity.** For the identical Wallet V4R2 template, record
   exact `totalFeeNanotons` parity between TonAPI unsigned emulation at
   `/v2/traces/emulate?ignore_signature_check=true` and signed emulation at
   `/v2/wallet/emulate`. The only acceptable alternative is a separately
   reviewed and attested local-TVM or quote mechanism that does not trust an
   unsigned signature-bypass result as authorization.
2. **Endpoint and credential provisioning.** Attest that the Release binary's
   exact origin is `https://tonapi.io`, the registry resolves to that reviewed
   origin, and a nonempty visible-ASCII credential of at most 4096 bytes is
   provisioned through the reviewed release-secret path without committing or
   logging the credential.
3. **Funded mainnet transfer.** Record a real funded mainnet Wallet V4R2 transfer
   with unsigned emulation, signed emulation, broadcast, exact-hash on-chain
   reconciliation, exact fee verification, and recipient-credit verification.
   Unit tests, fixtures, testnet transactions, and screenshots alone do not
   satisfy this criterion.
4. **Expired bearer recovery.** Record that an expired message makes way for a
   new payment only after a finalized-chain absence proof, or by an
   explicit audited quarantine and recovery procedure. The first one is
   selected; it is described below.

## The fee that is shown

The network charges a sender the transaction's own fees and, on top of them,
the fee for carrying each message it sends out. TonAPI's `total_fees` holds only
the first part. The quote is the sum, which is what the balance falls by apart
from the amount.

The account also owes rent for every second since its last transaction, about
1 nanoton each 16 seconds for a Wallet V4R2. The signed message therefore costs
a little more than the quote that was confirmed. It may exceed the quote by at
most one hundredth of the network fee; anything more is refused before broadcast.
The amount, recipient, memo and token must still match exactly, and the wallet's
message must be delivered in the signed emulation, so the total fits the balance.

A quote lives for 30 seconds. When the review takes longer, the same payment is
quoted again before anything is signed. It goes on only if the payment, the
wallet's state and its effects are identical and the new fee is within the same
hundredth of the one that was shown.

## Memos and tokens

An empty memo field sends no comment. A memo is trimmed and holds at most 123
UTF-8 bytes, which is one cell. When TonAPI says that the recipient needs a memo
(`memo_required`), a payment without one is refused before anything is signed.
The review screen shows the memo. A `ton://transfer` link hands its memo to the
form, and a link that asks for anything the app can't send is refused.

A jetton payment attaches 0.064 TON whatever the token's decimals are, carries
the memo as the forward payload, and forwards 1 nanoton with it. What the token
contracts don't use comes back. Versions up to 4.2.7 attached 0.64 TON; a payment
that they stored is still read and settled.

## What becomes of an expired message

A signed message can land until its `valid_until`. While its outcome is unknown,
the record keeps the account from paying again. The record ends in one of these
ways:

- **The message is found on the chain.** The payment went through. The user is
  told, and nothing is paid again.
- **The chain proves that it was not sent.** The newest masterchain block is
  later than `valid_until` plus the settlement margin, the account's state is
  read pinned to that block, its sequence number is still the one the message
  used, and the exact message hash is unknown. The record makes way for the
  payment that the user is confirming now.
- **Nobody can say.** The sequence number moved without the message being found,
  or no such proof can be read. Without that proof the record stays, and the user
  is told that the earlier payment is unverified before anything new is signed.

An unreachable service, an error or an unknown account state is never a proof.
The phone's clock alone is never a proof. The record is in the Keychain, so all
of this survives a restart.

## Making the funded transfer with the switch off

No special build is needed. A wallet restored from a native 24-word TON phrase has
a `legacyTonAccount`, and that wallet may send on the mainnet in every Release
build. Its payment runs through the same quote, Wallet V4R2 message, signed
emulation, broadcast and look-up as a payment of a phrase wallet; only the
derivation of the key differs, and that is covered by the derivation vectors.

1. Make a new TON wallet with a 24-word phrase in another app, with version V4R2,
   and put a small amount in it. Use a wallet that holds nothing else.
2. Restore it in a Release build that contains the fix for delivered messages
   (`TonLiveAnswerTests`). Versions up to 4.2.7 refuse every real emulation.
3. Send 0.01 TON with a memo, then a small jetton payment, to addresses you own.
4. Keep the message hash that the app shows, the quoted fee, both balances before
   and after, and the time. The transaction and the recipient's credit are then
   read from the chain by that hash and recorded in `docs/evidence`.

Before the switch reaches users, repeat step 3 from a wallet made in the app, in a
signed test build whose only difference is the switch. The audit rejects that
source on purpose, so it stays on a local branch and is never uploaded as a
release.

## Enforced blocker

Run the executable contract directly:

```bash
bash ./scripts/test-ton-production-send-readiness-audit.sh
bash ./scripts/audit-ton-production-send-readiness.sh
```

The audit pins the manifest digest and validates its exact schema. Each criterion
names a file in `docs/evidence` with its digest and date; a criterion without
evidence, or whose file changed, is not satisfied. The Release policy must equal
`releaseEnabled`, and `releaseEnabled` can be true only when all four are recorded
and reviewed. The audit also checks the exact authenticated TonAPI origins, the
legacy account checks and the testnet exception.

Turning the switch on is one small change of its own: record the evidence and the
reviewer in the manifest, set `status`, `releaseEnabled` and
`productionInitializer`, set the policy literal in `SendDependencyContainer.swift`,
change the status line of this document, and pin the new manifest digest in the
audit.

## Native Toncoin on testnet

A universal wallet can send native Toncoin on the app-owned TON Testnet
only. The selected chain, recipient address, fee quote, reviewed TonAPI
origin and pending transfer must agree on the network. The service checks
the testnet endpoint before reading the pending journal or signing.
A legacy account still has to match the sender and original signing key.
TON Connect obeys the same switch: a wallet made from a recovery phrase connects
and proves its derived V4R2 account, and sends for a website on the testnet only
while the switch is off.
The testnet exception does not cover Jettons or establish mainnet readiness.

## Released native-wallet compatibility

Build `4.2.0 (2026.9.6)` retains the user-authorized pre-4.2 native TON, Jetton and TonConnect functions. This is a separate typed legacy-account path; it does not enable `TonProductionSendReleasePolicy.production` or claim the missing funded-mainnet evidence above. The original V4R2 address must match the retained public key, and the original 64-byte native secret must match both its seed-derived public key and its stored suffix. Release send also binds that identity to the exact request sender/public key, requires the reviewed fee quote, and retains signed-message journaling and recovery.

The only reviewed signed-operation origins are exactly `https://tonapi.io` and `https://testnet.tonapi.io`. Released TonConnect requests preserve their explicit mainnet/testnet network through quote, authorization, signing and journal recovery. No registry node or arbitrary HTTPS origin receives a credential or signed operation. The audit's adversarial fixtures reject an extra origin, missing testnet compatibility, an insecure or disguised testnet origin, unqualified account routing, mismatched contract/address/private key, and removed network binding. General enablement remains blocked by the manifest. Local compatibility evidence is recorded in `legacy-upgrade-audit-20260906.md` (526 app cases and 41 SDK cases); no live transfer is claimed.
