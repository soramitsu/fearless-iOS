# WalletConnect in Fearless for iOS

Fearless speaks WalletConnect v2 with its own client, `Packages/FearlessWalletConnect`. It replaced Reown's
`reown-swift` 1.8.0 (`WalletConnectSign`, `ReownWalletKit` and the rest), which is under the WalletConnect Community
License and is not open source, together with what came with it: Reown's prebuilt `yttrium` Rust binaries,
`WalletConnect/QRCode`, `swift-qrcode-generator`, `SwiftImageReadWrite` and Coinbase's `wallet-mobile-sdk`. The client
uses only Apple's system frameworks (Foundation, CryptoKit, Security, Combine), so it adds no package.

The app plays the wallet role: dApps pair with Fearless by its pairing link, propose sessions, and send requests. The
client does exactly that. A session in which Fearless is the controller is a wallet session; the client refuses
requests in any other, and namespace updates or extensions from the dApp.

## Pairing and signing in the app

- **Pairing.** A `wc:` QR code from the scanner or the gallery, a `wc:` link, or `fearless://wc?uri=<wc: URI>`
  (`WalletConnectURLHandler`). A link that opens the app waits until WalletConnect starts after the unlock; a link that
  cannot pair gets a notice. A `wc:` link without a key only brings the wallet forward.
- **What is signed.** EVM `personal_sign`, `eth_signTypedData` and `eth_signTypedData_v4` (the legacy array form is
  declined), `eth_signTransaction` and `eth_sendTransaction`, and Polkadot `polkadot_signMessage` and
  `polkadot_signTransaction`. Before the confirmation opens, the request is
  bound to an account the session approved, checked against its network, and decoded: an EVM transaction is quoted
  by the wallet, a Substrate call must encode back to the dApp's bytes for the chain's runtime, and messages are
  signed inside polkadot-js's `<Bytes>` envelope.
- **Confirmation.** It shows the network, the recipient, the amount and the fee (for messages, the text), the wallet
  and account, the app, and the site the request came from as WalletConnect Verify reports it: on a domain mismatch
  the site Verify saw, and "Domain not verified" with a warning when Verify could not check it. Apps Verify flags as
  scams are declined before anything opens.
- **What the confirmation explains, and what it warns about.**
  - EVM calls it decodes: `transfer`, `transferFrom` (with the owner), `approve`, `increaseAllowance` (the spender;
    the maximum is "Unlimited") and `setApprovalForAll` (who may move every item of the collection, or that the access
    is removed). For a contract that is not a token the wallet knows, the number of `transfer`, `transferFrom` and
    `approve` is "Amount or item ID": ERC-20 tokens and ERC-721 collections share these calls. An address word with
    high bits set or a bool other than 0 or 1 is not decoded.
  - Any other call data: a warning, the contract (never called a recipient), the 4-byte function selector and the raw
    data (the first 256 bytes and its length; the raw-data view has it all). Bytes after a decoded call's arguments
    get a warning and the raw data too.
  - Typed data is shown the way it is hashed: only the fields the types declare, the domain as parsed for the hash.
    Every declared value is first parsed strictly and written back in one form (`WalletConnectTypedDataValues`), and
    only that form is hashed and shown: `uintN`/`intN` as a decimal without leading zeros, `0x` hex or a JSON integer,
    within the type's bit width (negatives only for `intN`), shown and hashed as decimal; `address` as `0x` and 40
    hex digits; `bool` as a JSON bool (or 1 and 0); `bytes` as even-length `0x` hex; `bytesN` as at most N bytes,
    shown right-padded as hashed; `string` as a JSON string. Anything else is declined: the ABI encoder would read
    `"-1"` for a `uint256` as 2^256 - 1, `"ff"` as 255 and `"1e18"` as hex, and hash a malformed address as other bytes.
    EIP-2612, DAI and Permit2 permits are read only when the primary type is defined exactly as the standard defines
    it (compared as the EIP-712 type string), so keys the types do not declare cannot change what is shown. A permit
    shows the spender, the amount (DAI's `allowed: true` is unlimited) and how long it lasts, then every signed field;
    an amount it cannot read exactly (a fraction, a JSON number past 64 bits) is "Can't be read" with a warning. Other
    typed data gets a warning and every signed field in declared order. The token contract and name come from the
    domain only when `EIP712Domain` declares them. Keys the types do not declare are not shown and get a warning that
    the app sent data that is not signed. A value whose shape differs from its declared type (a struct that is not an
    object, an array that is not an array) is declined: the hash would read it differently from how it is shown. A
    domain that carries a `chainId` its `EIP712Domain` type does not declare is declined, since the signature would
    not name the network shown; a domain without a chain id gets a warning that the signature is valid on any network.
  - Substrate calls other than `Balances` transfers: a warning, the call, a summary of every call it carries, and its
    arguments as the runtime decodes them. The summary has one line per call and account with its count and total:
    calls that move funds or act for another account first, the rarer ones first, then the larger amounts, so one
    unusual call cannot hide behind many ordinary ones. In the arguments, calls inside `Utility.batch*`, `Proxy.*`
    and other calls that carry calls are numbered with their own arguments, multi-address accounts in the chain's
    format, and `Balances` amounts in the chain's asset.
  - Nothing is cut. Typed data with more than 500 fields or nested deeper than 10 levels, and a Substrate call that
    carries more than 100 calls or whose text would pass 60,000 characters or 24 levels, is declined before the
    confirmation opens. Only a single value longer than 512 characters (a remark, a runtime blob) shows its start and
    its length.
- **The PIN.** Sign asks for the PIN or trusted biometrics through `SubmissionAuthorizer`, as every fund-moving and
  staking submission does; without a PIN nothing is signed.
- **The app lock.** The idle and background lock puts its PIN screen on the app's own window, never on the request
  window above it, which hides until the app is unlocked. A request sheet hidden with its window stays open.
- **A request the dApp stops waiting for.** The confirmation checks that the request is still pending before the PIN
  and again before anything is signed or sent, and the client answers only pending requests. A request or proposal
  that expires, or whose session ends, leaves the queue; one on screen closes and says nothing was sent, unless it is
  signing (its own checks stop it). An `eth_sendTransaction` already sent to the network shows its hash even if the
  dApp stopped waiting in that moment.
- **Limits.** At most 5 requests per session, 5 proposals and 20 flows in all wait or show at once; more are declined
  at once, so one dApp cannot crowd out the others. At most 3 pairing links wait for the unlock. Requests are told
  apart by session and id.
- **Links that would take over a topic.** A pairing link whose topic is a live session's, or another pairing's with a
  different key, is refused (`topicInUse`): its key would replace theirs.
- **Forgetting a wallet and logging out.** Forgetting a wallet ends every session that granted one of its accounts, in
  any namespace or chain, compared by account id. Logging out ends every session and every pairing: all of them are
  forgotten on the device first, in one write, even before WalletConnect has started; then every dApp is told at
  once, best effort. None comes back on a later start, and earlier SDKs' records of them go too.
- **Polkadot chains** match a request only on the exact CAIP-13 reference, the first 32 hex characters of the genesis
  hash; a shorter reference matches nothing.
- **Remote vetoes.** `evm_dapp_signing_enabled` and `polkadot_dapp_signing_enabled` in the remote feature toggles can
  pause signing per network (`ton_dapp_signing_enabled` does the same for TON Connect). An absent key keeps signing
  on; only an explicit `false` pauses it, and the pause is remembered until an explicit `true`. A paused request is
  declined and the user is told nothing was signed; the confirmation checks again before and after the PIN.

## Files

| File | What it does |
| --- | --- |
| `Crypto/WalletConnectCrypto.swift` | X25519 key agreement, HKDF-SHA256 session keys, SHA-256 topics, ChaCha20-Poly1305 envelopes (type 0; type 1 is read, never opened) |
| `Crypto/RelayAuth.swift` | The relay's sign-in: an EdDSA JWT, valid for 24 hours, issued by the client's Ed25519 identity as a did:key |
| `Relay/RelayConnection.swift`, `Relay/RelayTransport.swift` | The relay over `URLSessionWebSocketTask`: subscribe, batch subscribe, publish, the batch message fetch, acknowledging each delivery, keep-alive pings, reconnecting with back-off |
| `Sign/WalletConnectClient*.swift` | Pairing, proposals, approval and refusal, settlement, requests and answers, ping, disconnection, expiry |
| `Sign/SignProtocol.swift` | Each method's relay tag and lifetime, and the protocol's error codes |
| `Sign/PeerMessageReader.swift` | Reads what dApps send; anything malformed or oversized is refused |
| `Verify/VerifyClient.swift` | The Verify service: the dApp's origin from a signed ES256 attestation, or the service's answer by message hash |
| `Storage/*.swift`, `Migration/LegacyWalletConnectImporter.swift` | The client's record and keys, and the import of what the earlier SDKs saved |
| `JSON/*.swift`, `JSONRPC/JSONRPC.swift` | A strict JSON reader that keeps numbers exact, and JSON-RPC messages |
| `Model/*.swift`, `Pairing/WalletConnectURI.swift` | Sessions, proposals, requests, CAIP-2/CAIP-10 ids, namespaces, pairing links |

## On the wire

The client follows the published protocol and the WalletConnect SDK most dApps ship:

- Relay methods `irn_subscribe`, `irn_batchSubscribe`, `irn_unsubscribe`, `irn_publish`, `irn_batchFetchMessages`, and
  `irn_subscription`, which it acknowledges before handling, because the relay redelivers what is not acknowledged.
- The relay URL carries `auth` (the JWT, its audience the relay URL), `projectId`, `ua` and `bundleId`; the relay
  checks `bundleId` against the project's allowed iOS apps, as it did for Reown.
- Envelopes are padded base64 of `0x00 | nonce(12) | ciphertext | tag(16)`; the padding may be missing on the way in.
- Relay tags and lifetimes (seconds): proposal 1100/1101 and refusal 1120, 300; settlement 1102/1103, 300; update
  1104/1105 and extend 1106/1107, 86400; request 1108/1109, 900; event 1110/1111, 300; delete 1112/1113 and ping
  1114/1115, 86400; pairing delete 1000/1001, 86400; pairing ping 1002/1003, 30; an unknown `wc_` method 0, 86400.

The relay holds a message published to a topic nobody else listens to, and gives it to the first client that
subscribes. That is how a proposal published before the wallet scans the link still reaches it. Each held message is
delivered once; the client handles each message once, however often it arrives (by the SHA-256 of the envelope, and
by request id).

The relay connection closes when the app goes to the background. On return the client reconnects with a new sign-in
token and fetches what the relay held meanwhile; a request a dApp sent while Fearless was in the background arrives
then.

Not offered: one-click authentication (`wc_sessionAuthenticate`; dApps fall back to their proposal), link mode, push
notifications, and the dApp role.

## Storage and upgrades

The client keeps one record, `jp.co.soramitsu.fearless.walletconnect.state.v1`, in the WalletConnect app group's user
defaults (sessions, pairings, pending proposals and requests; no keys), and one keychain item, service
`jp.co.soramitsu.fearless.walletconnect`, account `secrets.v1`, in the app group's access group, readable after the
first unlock and never leaving the device (the relay identity and each topic's key). Keys are written before the
record that names them; a session whose key is missing is dropped on start.

On start the client carries over what the earlier SDKs saved and it does not know yet:

- Fearless 3.0.5 - 4.1.0 ran WalletConnectSwiftV2: records in the standard user defaults
  (`com.walletconnect.sdk.sessionSequences.<topic>`, `com.walletconnect.sdk.pairingSequences.<topic>`,
  `com.walletconnect.iridium.client_id.public`) and keys as generic passwords, service `com.walletconnect.sdk`, in the
  app's default keychain access group.
- Fearless 4.2.0 and 4.2.1 up to build 2026.11.6 ran Reown 1.8.0, which moved the same records into the app group's
  user defaults and keychain access group.

Build 2026.11.7 of 4.2.1 had no WalletConnect and deleted those records once per install
(`RetiredWalletConnectDataCleanup`). That clean-up is gone again; on a device that ran 2026.11.7 there is nothing left
to carry over, and its dApps pair again.

It imports live wallet sessions whose key is there and matches the topic (the SHA-256 of the key), live pairings whose
key is there (a pairing's topic is chosen at random by some SDKs, so it is not checked against the key), and the relay
identity, so the relay treats the new client as the one that subscribed. It leaves the earlier records in place,
so an earlier build still finds them, and it removes an imported session's records and keys when the session ends, so
a downgrade cannot bring an ended session back. Expired sessions are not imported; the Connections screen's reconnect
record (`WalletConnectLegacyStorageMigrator`) still lists sessions from before the app group that did not carry over.
Proposals and requests in flight are not imported.

### Signing after an upgrade

An active session can stay connected for ping and disconnect while signing is blocked. Before signing,
the wallet checks every granted method and network against the original proposal. If one grant cannot
be verified, the Connections list and details show **Reconnect required** for the whole session.
Disconnect it and reconnect from the dApp to review a new proposal.

Both required and optional namespace maps must be present in storage. Either can be explicitly empty.
Older iOS versions omitted empty optional maps, so even a legitimate required-only connection from those
versions can require reconnection. An unversioned family entry spanning multiple chains or a combined
signing grant that no single proposal entry supports also requires reconnection. Exact independent
single-chain grants remain eligible when the original history is complete.

New proposals and validated settlements record their scope version locally, outside peer metadata. Their
permissions can cover multiple chains with identical methods and events, and can include selected optional
permissions on the same chain. Every signing request still needs the exact approved method, account and
chain. The wallet checks pending request scope before user authorization, again before signing, and before
delivering a successful response.

## Validation

- `swift test` in `Packages/FearlessWalletConnect` runs the package's tests on macOS: the cryptography against RFC 7748
  and WalletConnect relay-auth vectors, the JSON reader, pairing links, namespaces, Verify, the whole wallet role
  against an in-memory relay that follows the live relay's delivery rules, and the import of both earlier layouts.
- `fearlessTests/ApplicationLayer/WalletConnect/WalletConnectLegacyStorageContinuityTests.swift` runs the real
  `WalletConnectServiceImpl.setup()` in the app over the exact records those releases wrote, in the real app group and
  keychain.
- Two checks use the WalletConnect SDK most dApps ship, installed outside this repository (it is never a dependency):
  - `scripts/walletconnect/reference-vectors.mjs` writes cryptography vectors computed by `@walletconnect/utils`;
    `ReferenceVectorTests` compares keys, topics, message hashes, byte-identical envelopes, did:key identities and JWT
    headers and claims with them.
  - `scripts/walletconnect/reference-dapp.mjs` runs `@walletconnect/sign-client` as a dApp on the live relay, and
    `LiveRelayInteropTests` runs the wallet against it: approval, an answered and a refused request, pings both ways,
    the wallet's disconnection, and a refused second proposal.
  - `scripts/walletconnect/reference-dapp-sign.mjs` asks for real `personal_sign`, `eth_signTypedData_v4` and
    `polkadot_signMessage` signatures and checks them with `ox` and `@noble/curves`; `WalletConnectLiveSigningTests`
    (`FEARLESS_WC_SIGN_LIVE=1`) answers with the app's own preparation and signer.

```bash
cd Packages/FearlessWalletConnect && swift test
```

```bash
WALLETCONNECT_REFERENCE_SDK=<dir> node scripts/walletconnect/reference-vectors.mjs /tmp/wc-vectors.json 400
```

```bash
cd Packages/FearlessWalletConnect && FEARLESS_WC_VECTORS=/tmp/wc-vectors.json swift test --filter ReferenceVectorTests
```

For the live check, start the dApp first and then the wallet test with the same exchange directory and project id:

```bash
WALLETCONNECT_REFERENCE_SDK=<dir> WALLETCONNECT_PROJECT_ID=<id> FEARLESS_WC_EXCHANGE=<empty dir> node scripts/walletconnect/reference-dapp.mjs
```

```bash
cd Packages/FearlessWalletConnect && FEARLESS_WC_LIVE=1 WALLETCONNECT_PROJECT_ID=<id> FEARLESS_WC_EXCHANGE=<same dir> swift test --filter LiveRelayInteropTests
```

`WALLETCONNECT_RELAY_URL` picks the relay for both sides (default `wss://relay.walletconnect.com`; the app uses
`wss://relay.walletconnect.org`).

### Reconnect a session with incomplete permissions

The simulator test `WalletConnectLiveSigningTests/testReconnectAfterUnverifiedHistory` uses the production wallet
service, grant builder, request preparer and signer with an in-memory test account. It restores two disposable
connections after stopping the client. The first loses its optional proposal record. The second has an unversioned
multi-network permission list. The dApp sends a message request while each client is stopped. The restored wallet
must reject both requests before confirmation, answer pings and let the user disconnect. The dApp then requests a
fresh Ethereum message-only connection, checks that the old methods and networks are absent and verifies the signature.

Use an empty private temporary directory for `FEARLESS_WC_EXCHANGE` and remove it after the run. The pairing links in
it are sensitive. Set `WALLETCONNECT_REFERENCE_SDK` to the external installation of `@walletconnect/sign-client`
and `ox`. Set `WALLETCONNECT_PROJECT_ID` for both peers. Start
`node scripts/walletconnect/reference-dapp-reconnect.mjs`, then run the simulator test with
`TEST_RUNNER_FEARLESS_WC_RECONNECT_LIVE=1`, `TEST_RUNNER_FEARLESS_WC_EXCHANGE` and
`TEST_RUNNER_WALLETCONNECT_PROJECT_ID`. Both peers default to `wss://relay.walletconnect.org`. This check uses
synthetic history on live sessions. The separate upgrade harness below requires the earlier application.

### Reown upgrade

The upgrade check runs the real earlier SDK. `scripts/walletconnect/reference-dapp-upgrade.mjs` pairs a dApp with a
Reown 1.8.0 build (4.2.1 build 2026.11.6, `f56e51828`) on a fresh simulator, keeps its session, and sends a request
while no wallet runs. Then the current build is installed over the same app data and
`WalletConnectReownUpgradeLiveTests` (skipped unless `FEARLESS_WC_UPGRADE_LIVE=1`; it reads `FEARLESS_WC_EXCHANGE` and
`WALLETCONNECT_PROJECT_ID` through `TEST_RUNNER_` variables) checks that the session carried over with the relay
identity, that the held request is refused with code 5101 before confirmation because optional history is missing,
that pings work both ways, and that ending the session
removes Reown's record of it. The Reown side needs a scratch test in a checkout of that build that pairs, approves and
flushes the defaults before the test runner ends the app; the project id reaches that build as
`FL_WALLET_CONNECT_PROJECT_ID` in `fearless/env-vars.sh`.
