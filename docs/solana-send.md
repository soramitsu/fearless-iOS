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
   `SolanaRpcCIKeys.providerURL`). It is optional. It must be an `https` URL with a host
   that carries any key in its path, because the client drops query strings; scheme and host
   are case-insensitive and a fragment is dropped. Unset or empty means no provider, and the
   public nodes serve alone. A value the app would ignore (`http`, quotes, a query string,
   credentials, no host, not a URL) stops `scripts/ci/generate-ios-service-configuration.py`,
   and with it the build, with a message naming the variable but not its value, so a typo
   cannot silently leave a build on the public nodes. It is used for mainnet only;
2. a node the user selected for the network, if any;
3. the public nodes `https://api.mainnet-beta.solana.com`,
   `https://solana-rpc.publicnode.com` and `https://public.rpc.solanavibestation.com`.

Every node the wallet asks learns the wallet's address, because balance and token-account
reads name it; that includes public.rpc.solanavibestation.com, which is asked for token
accounts whenever the two nodes before it refuse them.

A provider URL carries its key, and `URLError` keeps the URL it failed on, so Send, Confirm,
the asset screen and `Logger.customError` log errors through `Error.logSafeDescription`, which
reduces a `URLError` to its code and replaces every other URL.

Checked on 2026-10-11 with read-only calls: both public nodes answer `getHealth`, balances,
rent, priority fees, account info and block height; publicnode refuses
`getTokenAccountsByOwner` ("Request blocked", HTTP 403), so token balances come from
api.mainnet-beta.solana.com unless a provider is configured. solana.drpc.org (free plan),
rpc.ankr.com (key required), mainnet.rpcpool.com (403) and OnFinality (rate limited without a
key) are not usable without an account and are not listed.

Checked on 2026-10-24: publicnode still refuses `getTokenAccountsByOwner` and mainnet-beta
rate limits it, so on the public nodes token balances did not load.
public.rpc.solanavibestation.com (mainnet genesis `5eykt…`, no key, any origin) serves it for
SPL Token and Token-2022, but answers only about two requests a second per address:
back-to-back calls get HTTP 429 with an HTML page, calls 600 ms apart all pass. The wallet
therefore keeps 650 ms between its requests to that node (`SolanaRpcEndpoints.requestSpacing`,
shared by every client in the app and counting the cluster check that precedes each request),
reads the two token programs one after the other, and after a 429 from it waits 1 s and asks
it once more before the read fails. A token read through it takes about 2.6 s.

Checked on 2026-12-31: of the nodes above only api.mainnet-beta.solana.com still answered
`getTokenAccountsByOwner`. "Who names the wallet's token accounts" below says what stands in for it.

The failover client:

- sends reads to the first node that is not backing off. HTTP 401/403/429/5xx and JSON-RPC
  server errors (-32000 and below, which includes publicnode's "Request blocked") back the
  node off for 30 s, doubling to 15 minutes, and the next node answers. Being offline does not
  count against a node. A request the wallet itself rejected (malformed address) is not
  repeated. When every node is backing off they are all asked anyway. A 429 is the node
  asking for a pause whatever its body (often an HTML page), never a bad answer; a node with a
  request spacing that answered 429 is asked once more after a 1 s pause;
- offers a signed transaction to each node in turn until one accepts it, always the same
  bytes, so a second node can only accept or refuse the same payment. A node that judged the
  transaction (below) ends the broadcast while no node may have relayed it; after a node that
  may have relayed it, the rest get the same bytes with preflight skipped;
- asks every node for signature statuses: a signature counts as seen as soon as one node has
  it and as unseen only when at least one node answered;
- treats a transaction as expired on a node only when that node shows the finalized block that
  issued its blockhash, calls the blockhash invalid at a later finalized bank and still has no
  trace of it, and reports every distinct host that proved it (lowercased, without a trailing
  dot, port or path, so two spellings or two paths of one host count once). A node that can't
  show that block (nodes prune blocks after hours to days, and older records name no slot to
  look at) but says the rest neither proves the expiry nor overrules a node that does. A node
  that still accepts the blockhash, has seen the transaction, or whose finalized bank is from
  before the quote vetoes the others; a landed status anywhere wins.

Tests: `SolanaRpcClientTests` (`testFailover*`, `testBroadcast*`,
`testSignatureStatusesTakeTheMostConfirmedAnswerOfAnyNode`,
`testResolveSignatureNeedsANodeThatProvesExpiryAndAnySightingWins`,
`testResolveSignature_countsEachHostThatProvesExpiryOnce`,
`testResolveSignature_whenANodePrunedTheBlock_thenItNeitherProvesNorVetoesTheExpiry`,
`testMainnetNodesAreTheProviderThenPublicJSONRPCNeverTheIndexer`,
`testOptionalProvider_whenAbsentOrUnusable_thenThePublicNodesServeAlone`,
`testUserSelectedNodeIsAskedFirst`,
`testTokenAccounts_whenThePublicNodesRefuseThem_thenTheyComeFromSolanaVibeStation`,
`testTokenAccounts_whenSolanaVibeStationAnswers429WithAnHTMLPage_thenBothProgramsStillLoad`,
`testSol_whenEveryTokenReadIsRefused_thenSolIsStillReadAtOnce`,
`testPacer_spacesRequestsToARateLimitedNodeOnly`), `SolanaRpcBalanceSyncTests`,
`AccountInfoRemoteServiceTests.testFetchAccountInfosMapsSolanaNativeAndTokenBalancesWithoutSubstrateStorage`,
and on the local validator `testRateLimitingFirstNode_thenReadsAndTheBroadcastUseTheSecond`,
`testNodeThatBlocksTokenLookups_thenBalancesComeFromTheNextNode`.

## Who names the wallet's token accounts

`SolanaTokenListing` asks, in this order:

1. the nodes above, with `getTokenAccountsByOwner` for both token programs;
2. MoltNode, `https://moltnode.ag/solana`: no key, 2,000 requests a day for each address;
3. Jupiter, `https://api.jup.ag/ultra/v1/holdings/<owner>`: no key, one request every two
   seconds. It leaves out NFT-style tokens.

The two services supply **account addresses only**. Owner, mint, program and amount come from
a node that proved the mainnet genesis hash (`getMultipleAccounts`), and nothing is simulated,
signed for or broadcast through a service. A listed address that the node does not confirm as
this wallet's token account makes the whole list fail. A service that refuses is asked last
for a while and never dropped; one that names a pause (`Retry-After`) gets it. A list is used
for two minutes, and the amounts are read from a node each time.

publicnode answers HTTP 403 to a `getMultipleAccounts` that names more than ten accounts
(checked on 2026-12-31; mainnet-beta takes the protocol's 100). `SolanaRpcEndpoints.accountsPerRequest`
holds that limit. A wallet's accounts are read in parts of that size, all of them from the
same node: when it stops halfway, the next node is asked for everything. The mint, sources
and destination of a payment must come from one answer, so publicnode is not asked about a
payment from more than eight token accounts. If no other node answers, the send screen says
so and proposes a smaller amount; nothing is signed.

What Jupiter leaves out is not taken for zero: a token that the wallet held is read directly
before its amount changes, and an empty answer counts as "not read". When nobody lists the
accounts, the wallet reads the ones it held before and the associated accounts for USDC and
USDT. An amount found that way is shown; a missing one never turns a held token into zero.
Token payments work the same way, so they don't depend on a list.

Both services learn the wallet's address, as every node does.

Tests: `SolanaTokenListingTests`. `testLiveServicesNameTheAccountsThatANodeConfirms` asks the
real services and runs only with `SOLANA_LIVE_CHECK=1`.

## Balances

`SolanaRpcBalanceSync` reads `getBalance` and the wallet's SPL Token and Token-2022 accounts. Wrapped SOL is not counted twice and an account another owner holds is
not this wallet's balance. A failed SOL read throws, so the portfolio keeps the last known
balance (`RemoteLastKnownBalanceStore`) and never shows zero for an outage. SOL does not wait
on the token accounts: when nobody lists them, the portfolio read (`portfolioBalances`) still
returns the new SOL balance with the amounts found in known accounts, and says that the list
was not read (`tokenBalancesUnavailable`). A partial list (one token program read,
the other not) is not used. What each screen does with that:

- The wallet overview writes only the balances that were read to the ones last known and fails
  the network's scan. It then shows the fresh amounts and every other token balance it last knew (never
  zero, never written over), the network shows "Balance update failed", and its staleness
  keeps counting from the last complete scan.
- Send and Confirm read the one balance they may spend. For SOL only the SOL read must
  succeed. For a token the accounts it is paid from must be read now, from the list or, when
  nobody lists them, from their known addresses. If neither works the read fails: Send shows
  no amount for the token, neither an older one nor zero, and Max offers nothing; Confirm
  keeps its button loading. Transfers read the accounts in the same way and stop if they cannot. The asset screen reads the same way and shows the overview's
  balance when it has one.

SPL tokens are detected assets: unverified, so hidden until reviewed, as on the other
platforms.

Tests: `SolanaRpcBalanceSyncTests`
(`testPortfolioRead_whenOneTokenProgramCannotBeRead_thenSolLoadsAndNoPartialTokenListIsReported`),
`SolanaRpcClientTests.testPortfolioBalances_whenNoNodeServesTokenAccounts_thenSolStillLoads`,
`AccountInfoRemoteServiceTests`
(`testFetchAccountInfos_whenSolanaTokenAccountsCannotBeRead_thenTheScanFailsWithFreshSolAndTheTokensLastKnown`,
`testDiscoveryScan_whenSolanaTokenAccountsCannotBeRead_thenTheNetworkSaysItsBalancesWereNotUpdated`,
`testRefusedSolanaTokenLookups_thenTheOverviewKeepsTokensAndSendNeverSeesAnOlderTokenAmount`),
`SendDependencyErrorSurfacingTests.testSendScreen_whenTheBalanceCannotBeRead_thenNoAmountIsShown`,
and on the local validator
`testEveryNodeBlocksTokenLookups_thenThePortfolioStillShowsSolAndKeepsTokensUnread`.

## History

The wallet requests finalized signatures and parsed transactions through the same
genesis-checked RPC clients as balance reads. A SOL page queries the wallet. A token page
checks the mint program and queries the wallet and its associated token account. When
the provider supports owner lookups, it also checks up to six other current token accounts
for that mint, sorted by address. This finds deposits whose transaction omits the wallet.
Closed or additional accounts can still be absent. Each page returns up to four transfers.
It scans up to eight signatures when recent transactions are unrelated and retains each
feed's position. More can advance an empty page without losing earlier rows. The reads
disclose these addresses to the selected RPC providers.

The app shows single system transfers and SPL transfers with verified owner, mint,
program and precision. Both the checked and legacy transfer forms require matching balance
changes for successful transfers. A Token-2022 recipient sees the net amount credited after
withholding. The app checks the requested signature and slot, excludes rent and omits
ambiguous program operations such as swaps. Missing transaction bodies can be skipped
without discarding other verified rows. Solscan remains available for empty or unavailable
history. Explicit indexer clients still have to verify their service network.

Tests include `SolanaHistoryOperationFactoryTests` and both token cases in
`SolanaLocalChainE2ETests`.

Send and Confirm read the SOL balance as well when sending a token, because the fee (and any
token account the transfer opens) is paid in SOL.

## Recipients

On the Send screen a Solana recipient must be a base58 key of 32 bytes
(`AddressChainDefiner.validateUniversalAddress`); the wallet's own address is recognised as
such. Anything else is "Invalid address for the selected network" before Continue opens
Confirm.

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
`UniversalWalletAccountAddressResolverTests.testSolanaRecipientValidationAcceptsSolanaKeysAndDetectsOwnAddress`,
and on the local validator
`testSplSend_opensTheRecipientsTokenAccountOnceAndRefusesTokenAccountRecipients` and
`testSendAndConfirmScreens_pastedRecipientAndTypedAmount_payOnceOnTheValidator`, which pastes
the recipient and types the amount into the app's own Send screen, confirms on its Confirm
screen and checks that the validator moved the balance once.

## Rent

Solana refuses a transfer that opens an account with less than the rent-exempt minimum, or
that leaves the sender with more than zero but less than that minimum. The wallet reads the
minimum from the node (`getMinimumBalanceForRentExemption(0)`; 890,880 lamports on the test
validator, 650,240 on mainnet on 2026-10-11) and refuses both before signing, with the amount
in the message ("Amount too small for a new account", "Leave more SOL or send it all").
"Max" leaves nothing and is accepted. A token transfer to a holder without a token account
also pays that account's rent (165 bytes); the quoted fee includes it, because it leaves the
wallet's SOL, and the confirm screen shows it on its own row, "Recipient account setup", marked
"Included in the network fee" (`SolanaTransferService.estimateFeeQuote`,
`SolanaTransferFeeBreakdownListener`). The row is absent when no account is opened.

Tests (deposit row): `SolanaSendServiceTests.testFeeQuoteNamesTheRecipientTokenAccountDepositSeparately`,
`WalletSendConfirmNetworkRowTests.testRecipientAccountDepositHasItsOwnRowOnlyWhenTheTransferOpensAnAccount`.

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
| Each additional source account in the same payment | +12,000 |

The unit price is the 75th percentile of `getRecentPrioritizationFees` for the accounts the
transfer writes. The price ranges from 1,000 to 2,000,000 micro-lamports per unit.
For a budget over 100,000 units the upper bound falls to keep the priority fee at or below
0.0002 SOL. The quote is kept for two minutes per recipient, asset and set of sources. A transaction that ran out of
units would fail in simulation, before anything is sent.

Tests: `SolanaTransferTransactionBuilderTests` (`testNativeTransferWithComputeBudgetPutsLimitThenPriceBeforeTheTransfer`,
`testTokenSendWithComputeBudgetKeepsTheBudgetProgramReadonlyAndFirst`,
`testPriorityFeeIsRoundedUpToWholeLamports`, `testPriorityFeeFollowsRecentFeesWithinBounds`),
and on the local validator `testSolSend_paysTheQuotedFeeWithItsPriorityFeeAndTheExactAmount`
(the validator charges exactly the quoted 5,002 lamports).

## Tokens

The wallet sends SOL, classic SPL tokens and the Token-2022 tokens in the table below. Both
the quote and the send check the mint, all sources and associated destination in one confirmed RPC snapshot.
The mint must be initialized and match the selected program and precision; without extensions
it is exactly 82 bytes long. Accounts must be initialized and match the mint and owner. The
extensions are read from the mint's own bytes before every payment (`SolanaToken2022Policy`):

| Extension of the mint | Payment |
|---|---|
| `metadataPointer`, `tokenMetadata`, `groupPointer`, `tokenGroup`, `groupMemberPointer`, `tokenGroupMember`, `mintCloseAuthority`, `permanentDelegate`, `confidentialTransferMint` | sent |
| `transferFeeConfig` | sent while the older and the newer fee are both 0 |
| `confidentialTransferFeeConfig` | sent next to a transfer fee of 0 |
| `transferHook` | sent while no program is set |
| `pausableConfig` | sent while the token is not paused |
| `defaultAccountState` | sent if new accounts start initialized, or the recipient's account exists and is not frozen |
| `nonTransferable`, `interestBearingConfig`, `scaledUiAmountConfig`, a hook with a program, anything else | refused, with the reason |

An account may carry `immutableOwner`, `transferFeeAmount`, `transferHookAccount`,
`pausableAccount`, `cpiGuard`, `confidentialTransferAccount` and `memoTransfer`. A recipient
account that requires memos, or that takes no ordinary payments
(`allowNonConfidentialCredits` false), is refused. The sender's own memo setting doesn't
matter. Bytes that don't add up are refused. Tests: `SolanaToken2022PolicyTests`.

The wallet prefers the associated token account if it covers the payment. Otherwise it
uses the largest eligible balances first, up to 16 accounts for one mint. Frozen balances
remain visible. A single transaction includes one checked transfer per source and at most
one idempotent instruction to open the recipient’s account. The recipient receives one
payment and the sender pays one network fee. Rent is quoted for 165 bytes on classic SPL
or 170 bytes on Token-2022 when an account needs to be opened, plus 12 bytes for a transfer
fee, 5 for a hook and 4 for a pausable token.

A payment using several accounts needs a current quote. Changing a source, amount,
recipient, network fee or rent requires another review. The wallet checks the
[legacy transaction size limit](https://solana.com/docs/core/transactions) before signing.
If the payment needs more accounts than one transaction supports, try a smaller amount.

The local Solana fixture includes three token accounts per mint. The two token tests
send to both new and existing accounts, check SOL and token balances and read finalized
sender and recipient history.

## A broadcast whose outcome is unknown (double-pay guard)

Every transfer is simulated (with signature verification) before it is sent. Before the
signed transaction leaves the device it is recorded in `SolanaPendingBroadcastStore`: the
signature, the signed transaction, its last valid block height, when it was signed, the
network's genesis hash and the slot its blockhash was quoted at. The record is kept twice, in
a journal file per wallet and network (`solana-pending-v1`) and in `UserDefaults` (key
`solana.pending_broadcast:<walletId>:<chainId>`); either one holds. It is public data once
broadcast and holds no key material. If the record cannot be written, nothing is broadcast.

Each node's answer to the broadcast is classified (`SolanaBroadcastAttemptOutcome`):

- **not sent**: no connection, DNS or TLS failure, HTTP 401/403/404/405/413/429 before the
  node read it, or a node that cannot take a transaction (-32601 no such method; -32004,
  -32005, -32014, -32016 behind or missing state). The next node is asked;
- **refused**: the node judged the transaction before relaying it (-32002 preflight failure,
  -32003 signature failure, -32600 or -32602 invalid request or bytes, -32700 undecodable).
  No other node is asked: every node would judge the same bytes the same way;
- **ambiguous**: a timeout, a dropped connection, a 5xx, an unreadable reply, or any other
  JSON-RPC error (-32603 internal error, the -32000 to -32099 server range, gateway quota and
  auth codes, anything unexpected). The node may have relayed it, so the next nodes get the
  same bytes with preflight skipped: a simulation would only see the copy on its way.

If no node may have forwarded a first attempt, the record is removed and the user is told the
transfer was not sent and why. Otherwise the wallet polls signature statuses for up to 30
seconds:

- confirmed without an error → sent;
- confirmed with an error → "The transfer failed": the amount did not move, the fee was paid;
- the blockhash expired with no trace, proved by two distinct hosts, for a record signed less
  than six hours ago → "This transfer wasn't sent", the record is removed;
- the same, but proved by one host only → the transfer is reported as still pending, with
  **Copy transaction ID** and no invitation to pay again. The record stays, and its bytes are
  not sent again, because they can't land. A node whose backend lacks the slot's history
  answers nothing for a transaction that landed, so one host cannot prove that nothing left
  the wallet; a second host can, as long as it keeps the history;
- expired, for a record that is six hours old or older, or whose signing time is unusable →
  "This transfer could not be verified": nothing is sent, and the user is asked to check the
  balance and look the transaction up on Solscan before sending again. The record is released
  once the user has seen that (below).
  Nodes keep only hours to days of history (about 9 h on mainnet-beta, 22 h on Vibe Station,
  50 h or more on publicnode), so no number of hosts can prove an old record's expiry. One node
  that has no trace and calls the blockhash invalid is enough here, whether or not it can show
  the block, provided that no other node objects;
- still unknown → "Transfer status is unknown" with **Retry sending** (the same signed bytes,
  the same signature, so it can land at most once) and **Copy transaction ID**. A node that
  accepted it but has not confirmed it yet is reported as sent, and the record stays until it
  lands or expires.

What became of a payment that may have gone through counts as told only when the user has seen
it: the receipt is on screen, with the app in front and unlocked, or the sheet about it was closed
(`acknowledgeSubmittedTransfer`). Only then is the record of a payment that landed or can't be
verified released, or that of an accepted one marked as told. A result that comes when the
user has pressed Home or gone back changes nothing in the record, and neither does ending the
wait early: the next transfer tells it and stops once. An acknowledgement that is lost costs one
more such stop, never a second payment. A payment that never left, was refused or failed on the
chain needs no acknowledgement: nothing is paid twice when it is forgotten. While a transfer is
being sent, the screen can't be swiped away.

While a record exists, `submit` signs nothing new for that account, in whichever wallet the
payment was recorded: a phrase imported twice gives two wallets with one account. It first
asks the nodes what happened:

- landed → the user is told the earlier transfer was sent (unless they had seen that already)
  and nothing new is sent;
- expired, proved by two hosts within six hours → the record is cleared and the new transfer
  goes ahead (or, if the user had been told it was sent, they are told it did not go through);
- proved by one host within six hours → the new transfer stops and the earlier one is still
  pending;
- expired and six hours old or older → the new transfer stops with "Your earlier transfer could
  not be verified" (check the balance and Solscan), and once that was seen, confirming again
  sends it;
- otherwise "An earlier transfer is still in progress".

A Solana transaction can only land until its blockhash expires (about 150 blocks, roughly a
minute), so with two reachable nodes a record resolves within minutes, and with one after six
hours. Age alone releases nothing: a node has to say that it has no trace and that the
blockhash is invalid. While a node still accepts the blockhash (the phone's clock may have been
wrong when the payment was signed), has seen the transaction, or no node answers, the record
holds at any age, and so does a transaction with a durable nonce, which never expires. A lookup
that fails is never taken as "not sent".

The one exception is a record that names no genesis hash, or another network's. No node here
can be asked about it, and its bytes are never sent. For six hours it holds the account
("Saved transfer needs review"); after that its blockhash has run out on every network and the
record is released with the same warning as an old expired one. Only test builds from before
15 October 2026 could write one.

A record that cannot be decoded stays where it is and blocks new Solana transfers: from its own
wallet, and from every wallet with the account that its bytes name. One transfer per account
and network is in flight at a time.

Tests: `SolanaRecipientSafetyTests` (`testAmbiguousBroadcastResolvedBySignatureStatus`,
`testExpiredBlockhashWithoutSignatureReportsNotSent`,
`testExpiry_whenOneHostProvesItButTheTransferLanded_thenItIsNotPaidAgain`,
`testExpiry_whenANodeTookTheTransferAndOneHostProvesIt_thenItIsNotReportedAsSent`,
`testRetry_whenOneHostProvesTheExpiry_thenNothingIsSentAgainAndTheRecordStays`,
`testPriorRecord_whenOneHostProvesItsExpiry_thenOnlyAnOldRecordIsReleased`,
`testPriorRecord_whenASecondHostProvesItsExpiry_thenTheNextTransferGoesAhead`,
`testPriorRecord_whenTwoHostsProveItsExpiry_thenOnlyARecentRecordIsNotSent`,
`testPriorRecord_whenEveryNodePrunedItsBlock_thenAnOldOneIsReleasedAndTheNextConfirmPaysOnce`,
`testPriorRecord_whenOneNodeProvesItsExpiryAndOthersPrunedItsBlock_thenAnOldOneIsReleased`,
`testPriorRecord_whenANodePrunedItsBlockWhileTwoProveItsExpiry_thenItIsSettled`,
`testPriorRecord_withoutTheSlotOfItsBlock_thenAnOldOneIsReleased`,
`testPriorRecord_ofAnUnknownOrAnotherCluster_thenAnOldOneIsReleasedWithoutAskingANode`,
`testPriorRecord_whenItMayStillLand_thenItHoldsAtAnyAge`,
`testRetry_whenTheRecordIsPastAnyProof_thenNothingIsSentAndTheRecordIsReleased`,
`testRetry_whenNoNodeShowsTheBlockOfARecentRecord_thenTheSameBytesAreSent`,
`testAccountInTwoWallets_whenOneTransferIsUnresolved_thenTheOtherWalletSendsNothing`,
`testAccountInTwoWallets_whenBothSendAtOnce_thenOneIsSent`,
`testUnknownOutcome_thenNextTransferIsRefusedBeforeSigning`,
`testRetryResendsTheSameBytesAndLandsOnce`, `testRetryRefusal_thenTheChainDecides`,
`testFirstAttemptRefusedOrUnreachable_thenNotSentAndRecordCleared`,
`testFirstSubmission_whenEveryNodeMayHaveRelayedIt_thenTheOutcomeIsUnknownAndTheRecordStays`,
`testFirstSubmission_whenTheFirstNodeJudgesIt_thenRejectedAndNoOtherNodeIsAsked`,
`testRecordThatCannotBeWritten_thenNothingIsBroadcast`,
`testAcceptedButUnconfirmed_thenReportedSentAndCheckedBeforeTheNextTransfer`,
`testUnknownOutcomeThatLandedLater_thenUserIsTold`,
`testSentTransfer_whenTheScreenIsLeftWhileItWaits_thenTheNextConfirmSaysSoAndSendsNothing`,
`testLandedTransfer_whenItsReceiptNeverAppears_thenTheNextConfirmSaysSoAndSendsNothing`,
`testSeenTransfer_whenItLands_thenTheNextOneIsNotStopped`,
`testPriorTransfer_whenItsSheetWasNotSeen_thenItIsToldAgainAndNothingIsSent`,
`testLandedButFailedOnChain_thenReportedAsFailedNotSent`,
`testLookupFailure_thenPriorTransferStaysUnresolved`, the pending-record tests), the Solana
sheet tests in `SendDependencyErrorSurfacingTests`, and on the local validator
`testLostBroadcastReply_thenTheSignatureStatusSettlesItWithOnePayment`,
`testUnreachableBroadcast_thenUnknownOutcome_nothingNewIsSigned_andRetryLandsOnce`,
`testUnreachableBroadcast_whenTheBlockhashExpires_thenTheNextTransferIsTheOnlyPayment`.

## User-facing strings

These Solana messages are in the eight localizations the app ships (en, id, ja, pt-PT, ru,
tr, vi, zh-Hans): every `solana.transfer.*` key, `send.unavailable.solana_paused.*`, the
`send.unavailable.*` keys a Solana transfer can reach (`network.title`, `asset.message`,
`account.*`, `not_prepared.*`) and `wallet.transaction.history.solana.explorer.message`. The
code keeps the English text as the fallback (`NSLocalizedString(value:)`, decision D14). The
other `send.unavailable.*` keys (`bitcoin_paused.*`, `ton_wallet.*`, `iroha.message`) are not
Solana copy and are still English-only fallbacks, and the shipped tables are not otherwise
complete (pt-PT has fewer keys than en).

The table follows the locale the way iOS matches a preferred language to the app's
localizations (`Bundle.localizationBundle(for:)`, `Bundle.preferredLocalizations`): `en_US`
reads en, `zh_CN`, `zh-CN`, `zh-SG` and `zh-Hans-CN` read zh-Hans, `pt-BR` reads pt-PT, `in`
reads id, and a language the app does not ship reads English, never the device language.

Tests: `SolanaLocalizationCoverageTests` (every listed key in every shipped language with the
English placeholders, the refusals and the paused-send sheet in the selected language, and
`testLocalesReadTheShippedTableIOSWouldPick`).

## Before the staged rollout

A small funded mainnet canary per platform remains a team task in the release checklist; no
automated test sends on mainnet or a public testnet.
