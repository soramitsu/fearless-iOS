# Solana send in 4.2.0 (IOSUX-4)

Solana ships as an app-owned network with send enabled, like Bitcoin. A remote veto
(`solana_send_enabled: false`, see `remote-feature-switches.md`) can stop it; nothing remote
can switch it on. This page records what the wallet does in the cases that decide whether a
user can lose funds or pay twice. Every statement here is covered by a test named below.

## The network and the account

The shared chain registry does not publish Solana, so the wallet merges its own mainnet row
(`UniversalWalletRegistry.solanaMainnetChainModel`: chain id `solana:mainnet`, SOL with 9
decimals, priced by the CoinGecko id `solana`) into the downloaded registry at runtime, as it
does for Bitcoin. Solana is a universal-wallet network, so the chain registry never opens a
Substrate connection to it.

A mnemonic wallet gets the Solana account its phrase derives at `m/44'/501'/0'/0'`, the
address Phantom, the extension and Android show for the same phrase. On the first launch of
4.2.0, `ServiceCoordinator` adds it to wallets that do not have one, together with the other
app-owned networks (`UniversalWalletAccountProvisioning.addingMissingAppOwnedAccounts`). Only
the public key is written; no secret is created, changed or copied, and signing uses the
wallet's existing root phrase. A Solana account the wallet already has (one carried over from
another device, possibly from another phrase) is kept as it is and is never a conflict: no
earlier iOS release created a Solana account, so there is nothing to compare it with and
replacing it could hide funds. A malformed row is kept too; the derived account sits beside
it and is the one shown. Raw-seed and JSON wallets have no phrase to derive from and are
offered the existing "Wallet phrase required" flow.

Tests: `UniversalWalletAccountAddressResolverTests.testUpgradeFrom404MnemonicWallet_addsTheSolanaAccountThePhraseDerivesAndNothingElse`
(the keystore exactly as App Store 4.0.4 wrote it), `testExistingSolanaAccountIsNeverReplacedOrTreatedAsAConflict`,
`testMalformedSolanaRowStaysAndTheDerivedAccountIsTheOneShown`,
`testSolanaProductionChainIsAnAppOwnedMainnetOnJSONRPC`, `ChainAssetListTests.testStoredSeedAdoptionMergesAccountsIntoNewerWalletPayload`,
`UniversalWalletV2VectorsTests` (derivation vectors).

## Endpoints and failover

Nothing on mainnet depends on the SORA Solana indexer `si.soramitsu.io`, which serves Solana
testnet and has no `/service-info`. Balances, rent, fees, blockhashes, simulation, broadcast
and signature lookups all use Solana JSON-RPC through `SolanaFailoverRpcClient`, in this
order (`SolanaRpcEndpoints`):

1. the build's own provider, if CI sets `FL_SOLANA_RPC_URL` (generated into
   `SolanaRpcCIKeys.providerURL`). It must be an `https` URL that carries any key in its
   path, because the client drops query strings; anything else is ignored. It is used for
   mainnet only;
2. a node the user selected for the network, if any;
3. the public nodes `https://api.mainnet-beta.solana.com` and
   `https://solana-rpc.publicnode.com`.

Checked on 2026-10-11 with read-only calls: both public nodes answer `getHealth`, balances,
rent, priority fees, account info and block height; publicnode refuses
`getTokenAccountsByOwner` ("Request blocked", HTTP 403), so token balances come from
api.mainnet-beta.solana.com unless a provider is configured. solana.drpc.org (free plan),
rpc.ankr.com (key required), mainnet.rpcpool.com (403) and OnFinality (rate limited without a
key) are not usable without an account and are not listed. **Release recommendation:** set
`FL_SOLANA_RPC_URL` to a keyed mainnet provider for the release build; without it the public
nodes are used and token balances depend on one public node's rate limits.

The failover client:

- sends reads to the first node that is not backing off. HTTP 401/403/429/5xx and JSON-RPC
  server errors (-32000 and below, which includes publicnode's "Request blocked") back the
  node off for 30 s, doubling to 15 minutes, and the next node answers. Being offline does not
  count against a node. A request the wallet itself rejected (malformed address) is not
  repeated. When every node is backing off they are all asked anyway;
- offers a signed transaction to each node in turn until one accepts it, always the same
  bytes, so a second node can only accept or refuse the same payment;
- asks every node for signature statuses: a signature counts as seen as soon as one node has
  it and as unseen only when at least one node answered;
- treats a transaction as expired only when one node has finalized past its last valid block
  height and still has no trace of it.

History has no mainnet indexer: the transaction history screen says "Transaction history for
this network is not supported yet" instead of an error, and the receipt after a send shows the
signature, which the unknown-outcome sheets also let the user copy.

Tests: `SolanaRpcClientTests` (`testFailover*`, `testBroadcast*`,
`testSignatureStatusesTakeTheMostConfirmedAnswerOfAnyNode`,
`testResolveSignatureNeedsANodeThatProvesExpiryAndAnySightingWins`,
`testMainnetNodesAreTheProviderThenPublicJSONRPCNeverTheIndexer`,
`testUserSelectedNodeIsAskedFirst`), `SolanaRpcBalanceSyncTests`,
`AccountInfoRemoteServiceTests.testFetchAccountInfosMapsSolanaNativeAndTokenBalancesWithoutSubstrateStorage`,
and on the local validator `testRateLimitingFirstNode_thenReadsAndTheBroadcastUseTheSecond`,
`testNodeThatBlocksTokenLookups_thenBalancesComeFromTheNextNode`.

## Balances

`SolanaRpcBalanceSync` reads `getBalance` and `getTokenAccountsByOwner` for the SPL Token and
Token-2022 programs. Wrapped SOL is not counted twice and an account another owner holds is
not this wallet's balance. A failed read throws, so the portfolio keeps the last known
balance (`RemoteLastKnownBalanceStore`) and never shows zero for an outage. SPL tokens are
detected assets: unverified, so hidden until reviewed, as on the other platforms.

Send and Confirm read the SOL balance as well when sending a token, because the fee (and any
token account the transfer opens) is paid in SOL.

## Recipients

Before anything is signed, `SolanaRecipientValidator` checks the recipient against the chain:

| Recipient | SOL | SPL token |
|---|---|---|
| A wallet address (on the ed25519 curve, not owned by a token program, not a program), whether or not it has received anything yet | sent | sent; its associated token account is created if needed |
| An off-curve system account (a multisig vault at a program-derived address) | sent | refused: "This is a token account, not a wallet" |
| A token account (an associated token account is off curve; a keypair token account is owned by Token or Token-2022) | refused | refused |
| A program (executable account) | refused: "This is a program, not a wallet" | refused |
| Not a 32-byte base58 key | refused: "This isn't a Solana address" | refused |

Sending tokens to a token account would create a second token account owned by the first,
and nobody holds a key for it: the tokens would be lost. Every refusal says "Nothing was
sent" and asks the user for the recipient's Solana wallet address. The Send screen shows the
reason as soon as the fee quote finds it, once per address.

Tests: `SolanaRecipientSafetyTests` (`testOffCurveRecipientRejectedForTokenSend`, using the
USDC associated token account of `HAgk14…` that `solana find-program-derived-address`
derives; `testTokenProgramOwnedRecipientRejected`; `testProgramRecipientRejected`;
`testRegularWalletRecipientAccepted`; `testOffCurveSystemAccountAcceptedForSolOnly`;
`testTokenSendToTokenAccount_thenNothingIsSignedOrSent`),
`SendDependencyErrorSurfacingTests.testSendScreen_whenTheFeeQuoteFindsATokenAccount_thenExplainsOncePerAddress`,
and on the local validator
`testSplSend_opensTheRecipientsTokenAccountOnceAndRefusesTokenAccountRecipients`.

## Rent

Solana refuses a transfer that opens an account with less than the rent-exempt minimum, or
that leaves the sender with more than zero but less than that minimum. The wallet reads the
minimum from the node (`getMinimumBalanceForRentExemption(0)`; 890,880 lamports on the test
validator, 650,240 on mainnet on 2026-10-11) and refuses both before signing, with the amount
in the message ("Amount too small for a new account", "Leave more SOL or send it all").
"Max" leaves nothing and is accepted. A token transfer to a holder without a token account
also pays that account's rent (165 bytes); the quoted fee includes it, because it leaves the
wallet's SOL.

Tests: `SolanaRecipientSafetyTests.testNativeSendBelowRentToNewAccountRejectedWithSpecificError`,
`testSenderRemainderBelowRentRejected`, `testRentRulesAtTheirBoundaries`,
`SolanaSendServiceTests.testSolanaTransferServiceEstimatesFeeAndSendsStandardSPLToken`, and on
the local validator `testRentRules_refuseBeforeSigningWithTheValidatorsOwnMinimum`.

## Fee

The fee is `getFeeForMessage` of the exact message that is signed: the base fee per signature
plus a priority fee. The priority fee is set with ComputeBudget instructions (unit limit, then
unit price, before the transfer):

| Transfer | Unit limit |
|---|---|
| SOL | 2,000 |
| SPL token to an existing token account | 40,000 |
| SPL token that opens the recipient's token account | 100,000 |

The unit price is the 75th percentile of `getRecentPrioritizationFees` for the accounts the
transfer writes, at least 1,000 and at most 2,000,000 micro-lamports per unit, so the largest
transfer's priority fee is at most 0.0002 SOL. The quote is kept for two minutes per recipient
and asset, so the transfer pays the fee the user reviewed. A transaction that ran out of
units would fail in simulation, before anything is sent.

Tests: `SolanaTransferTransactionBuilderTests` (`testNativeTransferWithComputeBudgetPutsLimitThenPriceBeforeTheTransfer`,
`testTokenSendWithComputeBudgetKeepsTheBudgetProgramReadonlyAndFirst`,
`testPriorityFeeIsRoundedUpToWholeLamports`, `testPriorityFeeFollowsRecentFeesWithinBounds`),
and on the local validator `testSolSend_paysTheQuotedFeeWithItsPriorityFeeAndTheExactAmount`
(the validator charges exactly the quoted 5,002 lamports).

## Tokens

SOL and standard SPL Token transfers are supported (`TransferChecked`, with an idempotent
associated-token-account create when the recipient has none). A token held under Token-2022
is refused with "This token can't be sent yet … It stays in your wallet, and you can still
receive it", because its extensions (transfer fees, hooks) need review screens this version
does not have. The source is the wallet's associated token account for the mint, or else the
account holding the most of it; a transfer larger than one account holds is refused ("Not
enough tokens").

## A broadcast whose outcome is unknown (double-pay guard)

Every transfer is simulated (with signature verification) before it is sent. Before the
signed transaction leaves the device it is recorded in `SolanaPendingBroadcastStore`
(`UserDefaults`, key `solana.pending_broadcast:<walletId>:<chainId>`): signature, signed
transaction and its last valid block height. It is public data once broadcast and holds no key
material. If the record cannot be written, nothing is broadcast.

Each node's answer to the broadcast is classified (`SolanaBroadcastAttemptOutcome`):

- **not sent**: no connection, DNS or TLS failure, or HTTP 401/403/404/405/413/429 before the
  node read it;
- **refused**: the node read it and refused it (-32002 preflight failure, -32003 signature
  failure, -32005 node behind, malformed request);
- **ambiguous**: a timeout, a dropped connection, a 5xx, an unreadable reply.

If no node may have forwarded a first attempt, the record is removed and the user is told the
transfer was not sent and why. Otherwise the wallet polls signature statuses for up to 30
seconds:

- confirmed without an error → sent;
- confirmed with an error → "The transfer failed": the amount did not move, the fee was paid;
- the blockhash expired with no trace on a node that has finalized past it → "This transfer
  wasn't sent", the record is removed;
- still unknown → "Transfer status is unknown" with **Retry sending** (the same signed bytes,
  the same signature, so it can land at most once) and **Copy transaction ID**. A node that
  accepted it but has not confirmed it yet is reported as sent, and the record stays until it
  lands or expires.

While a record exists, `submit` signs nothing new. It first asks the nodes what happened:
landed → the user is told the earlier transfer was sent (if they were told its outcome was
unknown) and nothing new is sent; expired → the record is cleared and the new transfer goes
ahead (or, if the user had been told it was sent, they are told it did not go through);
otherwise "An earlier transfer is still in progress". A Solana transaction can only land until
its blockhash expires (about 150 blocks, roughly a minute), so a record resolves within
minutes; nothing is forgotten on a timer. A lookup that fails is never taken as "not sent". A
record that cannot be decoded is moved aside (`solana.pending_broadcast.unreadable:…`) and
does not lock the wallet's Solana. One transfer per wallet and network is in flight at a time.

Tests: `SolanaRecipientSafetyTests` (`testAmbiguousBroadcastResolvedBySignatureStatus`,
`testExpiredBlockhashWithoutSignatureReportsNotSent`,
`testUnknownOutcome_thenNextTransferIsRefusedBeforeSigning`,
`testRetryResendsTheSameBytesAndLandsOnce`, `testRetryRefusal_thenTheChainDecides`,
`testFirstAttemptRefusedOrUnreachable_thenNotSentAndRecordCleared`,
`testRecordThatCannotBeWritten_thenNothingIsBroadcast`,
`testAcceptedButUnconfirmed_thenReportedSentAndCheckedBeforeTheNextTransfer`,
`testUnknownOutcomeThatLandedLater_thenUserIsTold`,
`testLandedButFailedOnChain_thenReportedAsFailedNotSent`,
`testLookupFailure_thenPriorTransferStaysUnresolved`, the pending-record tests), the Solana
sheet tests in `SendDependencyErrorSurfacingTests`, and on the local validator
`testLostBroadcastReply_thenTheSignatureStatusSettlesItWithOnePayment`,
`testUnreachableBroadcast_thenUnknownOutcome_nothingNewIsSigned_andRetryLandsOnce`,
`testUnreachableBroadcast_whenTheBlockhashExpires_thenTheNextTransferIsTheOnlyPayment`.

## New user-facing strings

All new copy uses `NSLocalizedString(value:)` English fallbacks (decision D14); the keys are
`solana.transfer.*` in `SolanaRecipientValidator.swift` and `WalletSendConfirmPresenter.swift`.
They belong in the translation sweep for every shipped locale, including `akk` and `egy`.

## Before the staged rollout

A small funded mainnet canary per platform remains a team task in the release checklist; no
automated test sends on mainnet or a public testnet.
