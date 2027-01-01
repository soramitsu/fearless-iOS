# Fearless Wallet for macOS

A native SwiftUI wallet for macOS 14 Sonoma and later, built for the desktop:
a sidebar window with sortable tables and an inspector, a full menu bar with
keyboard shortcuts, a Settings window, a menu bar extra, Touch ID, and
auto-lock on sleep, screen lock and idle.

It shares the iOS app's open-source native modules in `../Native`
(IrohaCrypto, sr25519, the SSF runtime, extrinsic and keystore code), so a
recovery phrase gives the same addresses on the Mac as on iPhone, Android and
the browser extension.

Solana mainnet shows SOL and every SPL and Token-2022 token the account holds.
Tokens outside Fearless's own list are marked **Unverified**, and known copies and
scams are marked too. Every amount comes from a Solana node that proved it serves
mainnet. When the nodes do not list the token accounts, the app asks MoltNode and
then Jupiter for the accounts' addresses, which tells them the wallet's public
address, and checks each account with a node. If nobody lists them, the last known
amounts stay on screen marked **Not updated**, and SOL still loads.

Send any of them to a Solana wallet address. The app reads the token's rules from
the network before each payment. It refuses, with the reason, a token that cannot be
moved, is paused, runs another program on each transfer, or shows an amount that
differs from the one on the network. A token's own transfer fee is shown beside the
network fee, with what the recipient gets. A payment can draw from up to 16 token accounts for
the same mint. Max uses the largest spendable balances and excludes frozen funds.
Review shows one SOL network fee and any deposit needed to open the recipient’s
associated token account. A change to the source accounts or costs requires
another review. The wallet checks up to six other current token accounts per mint
for incoming activity in addition to the wallet and its associated account.

Phrase wallets use `m/44'/501'/0'/0'` and gain a Solana account
on unlock. You can also import a 32-byte Ed25519 seed or watch a public address.

To send test XOR on SORA Taira, enable **Settings → Show test networks**.
Use a phrase wallet and a Taira address. Check the amount and fee before
approving. If confirmation is delayed, check Activity before trying again.
Recovery-phrase wallets can also view XOR balances and activity on SORA
Minamoto Mainnet. The wallet checks the Torii network and XOR definition
before requesting account data. Minamoto receiving and direct sends remain
disabled.

Open **Polkaswap** in the sidebar to search the public Polkaswap whitelist for tokens registered on SORA 2 and swap pairs with available liquidity. The wallet compares exact-input quotes across registered DEXes. The price updates as you type. **Swap** shows the estimated return, guaranteed minimum on success, price impact, pool fee and estimated network fee in XOR before you approve. Watch-only wallets can see prices.

## Back up a wallet with a YubiKey or passphrase

During wallet creation, choose **Use Encrypted Backup**, name the wallet, then choose **Create Wallet and Back Up**. You can leave the recovery phrase hidden. For an existing signing wallet, choose **Settings → Wallets → Back Up Wallet…**.
Add each FIDO2 YubiKey you want to use, including a spare. USB security keys
must support the WebAuthn PRF extension and require macOS 26.4 or later.
You can also set a backup passphrase and save it in iCloud Keychain. Each
enrolled key and the passphrase can open the file independently.

Approve the export with your app password or Touch ID. Save the
`.fearlessmacbackup` file somewhere you can access from a replacement Mac.
On that Mac, choose **Encrypted Wallet Backup** when adding a wallet, select
the file and unlock it. Check the displayed addresses and finish importing.
To add a key to an existing backup, select **Add a spare YubiKey to this file**
before unlocking it and save the updated file. The iPhone app uses a separate
backup format.

## Connect and manage websites

Choose **Connect Website** in the sidebar or press **⌘K**. The same window
handles WalletConnect, TON Connect and Iroha Connect. Fearless detects the
protocol from the link or QR code. Use **Paste Link** for a copied pairing
link, or drop a single QR image onto the connection panel. If a screen
contains several pairing codes, select just the window with the one you want.

Review the website, wallet and network before allowing access. If another
request arrives during review, finish the current one first. **Connected
websites** lists active connections with their networks and addresses. Choose
**Disconnect** next to the site to end that connection.

## Receive and send Toncoin and TON tokens

Choose **TON Mainnet** or **TON Testnet** in a recovery-phrase wallet. Receive shows
a non-bounceable V4R2 address with the test-only flag on testnet. Check the network
before sharing it. The two networks have separate balances and activity. Only mainnet
TON contributes to the fiat total.

For a native payment, paste a checksummed address and review the simulated fee.
A new wallet needs a non-bounceable address. Add a comment (memo) when the recipient
gives you one. The app does not send without it when the recipient's account says that
it needs one. Everyone can read comments on the blockchain.

TON Mainnet also shows the TON tokens (jettons) the account holds, with their balances
and activity. Tokens that TonAPI does not list as verified are marked. A token payment
carries 0.1 TON, or 0.05 TON when the wallet has less, and most of it comes back. The
app reads from the token's master contract where the wallet's tokens are held, and
simulates every payment before you approve it.

TonAPI (tonapi.io) supplies TON data. The app asks ti.soramitsu.io first for balances
as soon as that service proves that it serves TON mainnet. Activity links open the
corresponding Tonviewer network.

## Connect a TON website

On TONSWAP Testnet, choose **Connect Wallet → Fearless Wallet for Mac**. If the
browser asks, allow it to open Fearless. The wallet shows **Testnet** automatically.
The same picker also displays a QR code for the connection. [Open TONSWAP Testnet](https://test.tonswap.org/)

In Telegram on this Mac, open a Mini App’s **Connect Wallet** picker and choose
**Fearless Wallet for Mac** when available. If Telegram opens a handoff page,
choose **Open Fearless Wallet**, review the requesting domain in Fearless, then
return to the same Mini App. If its picker does not list Fearless yet, use its
general TON Connect QR code. The shared listing is [under review](https://github.com/ton-connect/wallets-list/pull/373).

To use a QR code, open **Connect Website** in the Mac sidebar. Choose **Scan Screen…**
and select the browser window or display, choose **Open QR Image…** for a saved
screenshot, or paste the pairing link. Fearless reads the image on your Mac.

Review the website domain, network and TON address before choosing **Allow Connection**.
When the website specifies a network, Fearless shows it. Otherwise choose **Mainnet**
(the default) or **Testnet**. Fearless shows the matching V4R2 address for your
recovery-phrase wallet and remembers the network for each connection. If the site
requests a sign-in proof, choose **Sign In and Connect** and use your app password
or Touch ID. Manage and disconnect sites in the same window.

Fearless Wallet for Mac identifies itself as `fearless-macos`. For a website
transaction, review the sender, recipient, amount, simulated effects, estimated
fee and any contract payload or deployment data. **Send Transaction** requires
your app password or Touch ID. The wallet sends one reviewed message at a time.
Choose **Decline Transaction** to cancel.

A connected website can bring Fearless forward for its request with
`fearless-tc://?id=<session>&ret=back`. If the wallet is locked, unlock it and the
request appears. If Fearless no longer knows that session, it asks you to disconnect
on the website and connect again.

Other dApps can offer Fearless directly when their wallet list includes the Mac
entry and their picker supports desktop-only wallets. For a dApp offering a
general TON Connect QR code, open it in Fearless and approve the domain and
network shown. [Registry submission](https://github.com/ton-connect/wallets-list/pull/373) · [Desktop picker fix](https://github.com/ton-connect/sdk/pull/626)

Websites can open the installed app from a user-clicked link. In the TON Connect SDK,
use the following connection source, then present the returned link to the user:

```js
const link = connector.connect({
  universalLink: 'fearless-tc://',
  bridgeUrl: 'https://bridge.tonapi.io/bridge'
})
```

The standard `tc://` scheme uses the Mac's registered handler. For a generic QR,
the dApp must listen on the shared bridge above. The official wallet picker uses
the [TON wallet registry](https://github.com/ton-blockchain/wallets-list). Sites can
provide their own Fearless link independently of that listing.

## Connect an Iroha website

Choose **Iroha Connect** on a website using **Minamoto Mainnet** (`https://minamoto.sora.org`)
or **Taira Testnet** (`https://taira.sora.org`). Its **Open Wallet**
link can launch Fearless on the Mac through `irohaconnect://connect` or
`iroha://connect`. Websites should link to the wallet URI for the session
registered with Torii. To target Fearless directly, set the Iroha Connect web
widget’s `launch-protocol="fearless"`. This opens `fearless://connect` with
the same session parameters. To use a QR code, open **Connect Website** in the Fearless
sidebar and choose **Scan Screen** or **Open QR Image**. You can also paste
the wallet URI there.

Review the website and network, choose a recovery phrase wallet, and approve with the app
password or Touch ID. The link selects the network, which Fearless verifies against the
corresponding Torii node. Fearless shares the network’s I105 address (`sora…` for
Minamoto or `test…` for Taira) and a signed proof of account control. The session grants no transaction or message signing
permissions. Use **Disconnect** in the same window to end the session.

## Connect a website with WalletConnect

From the website’s **Connect Wallet** menu, choose **WalletConnect**. If the website offers **Open Fearless Wallet**, select it to open the installed Mac app. For a QR code or pairing link, open **Connect Website** in the Fearless sidebar and choose one of these options.

- **Scan Screen…** reads a single frame of the display or window you select in the macOS picker.
- **Open QR Image…** reads a saved QR image locally.
- Paste the website’s pairing link in the field and choose **Continue**.

Unlock the wallet, review the website, networks and addresses, then choose **Allow Connection**. On Ethereum, BNB Smart Chain, Polygon and Sepolia, a website can request account access, readable messages, EVM transactions and Permit2 single-token allowances. Reconnect an older session to grant newly requested methods.

When a website requests several optional EVM networks, use **Ethereum-compatible networks** to share only the network shown on its swap screen. For example, choose **Sepolia** when testing a Sepolia swap. Each transaction review displays the network that the website actually requested.

For EVM transactions, review the destination contract, native value and maximum network fee. Token approvals show the spender and allowance. Recognized router calls show the input, output limit and recipient encoded in the call. You can expand the full calldata. A Permit2 signature has a separate review showing the spending limit, spender and expiry. **Sign and Submit** sends the reviewed transaction through the selected network node. **Sign** gives the signed transaction to the website for later submission. Each signature requires your password or Touch ID.

Fearless supports
mainnet spot swaps through Jupiter, Raydium and Orca Whirlpools, as well as
text signatures and native SOL transfers. In Jupiter choose **Connect → View More
Wallets → QR**. In Orca and Raydium choose **WalletConnect** in the wallet picker.

For a supported swap, Fearless shows the on-chain route, the maximum input and
minimum output with their token mints, the network fee and any account rent
deposit. Each approval requires your password or Touch ID. **Sign** returns
the signed transaction to the site. **Sign and Submit** sends it to Solana.
A batch lists each transaction before you approve. Routes containing instructions
the wallet cannot explain are declined. Disconnect sites from **Connect Website**.


### Browser integration

A website can open Fearless from a user click using its WalletConnect v2 pairing URI.

```js
openFearlessLink.href = `fearless://wc?uri=${encodeURIComponent(pairingUri)}`
```

Use `fearless://` to reopen the wallet for an existing session. A plain `wc:` link opens the Mac’s preferred WalletConnect handler. For websites using an AppKit wallet picker, the desktop native link in the wallet listing is `fearless://`. Appearance in that picker depends on the website’s configuration and the published listing. [WalletConnect Explorer submission guide](https://docs.walletconnect.com/wallets/ios/cloud/explorer-submission)

## Bitcoin

BTC mainnet is available in Portfolio and Assets for wallets created or restored
from a recovery phrase. Unlocking an existing phrase wallet adds its Bitcoin
account. The app uses BIP84 account 0 and scans both its receive and change
addresses. Receive offers the next unused address and Send spends confirmed,
mature outputs after fee review and wallet approval. Activity includes indexed
payments and tracks locally submitted transactions. When an indexer loses a
submission reply, Fearless can retry the same signed transaction after unlock.

To include older P2SH-wrapped SegWit coins, open Bitcoin in Assets, choose **Find older
Bitcoin…** and approve with the app password or Touch ID. This scans account zero on the
BIP49 receive and change branches until you stop recovery or lock the vault. Public
indexers may link the additional addresses. New deposits and change stay on BIP84.
A payment can combine both kinds of coins after a fresh fee review.

The Mac uses the public Blockstream and mempool.space Esplora endpoints for
Bitcoin. When one does not answer, the other is asked first for two minutes.
mempool.space refuses a client after about 21 quick requests, fewer than a wallet
needs, so while Blockstream is down it serves payments and single lookups, and the
last known balance stays on screen marked **Not updated**. Balance and history requests send individual public addresses.
Recovery phrases and private keys stay in the wallet engine.

## Build and run

Requirements: Xcode 26.4 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
cd macOS
xcodegen
open FearlessMac.xcodeproj
```

For website connections, set the Fearless WalletConnect project ID in
`macOS/Config/WalletConnect.local.xcconfig` as
`FL_WALLET_CONNECT_PROJECT_ID = <your project ID>`. The file is gitignored.
Release builds check that the identifier is configured. A build can also pass
`FL_WALLET_CONNECT_PROJECT_ID` directly as an Xcode build setting.

Command line:

```bash
macOS/scripts/verify.sh            # package tests + app build, logs under macOS/build/reports
macOS/scripts/verify.sh --ui-tests # also runs the XCUITest launch tests
```

The Mac connection tests include a file-based Keychain round trip. Run this
test in the logged-in macOS profile. Redirecting `HOME` or `CFFIXED_USER_HOME`
to an empty folder can cause a Keychain prompt or an interaction error. Use
`--scratch-path` to isolate build files. The test uses a unique service name
and dummy bytes, deletes the item and verifies that it is gone. Run it alone
with the following command.

```bash
swift test --package-path macOS/Packages/FearlessMacConnect --no-parallel \
  --filter SolanaConnectTransportTests.testAdHocMacPersistsTopicSecretsInTheSelectedProfileKeychain
```

To exercise a live TON sign-in and disconnect with a disposable wallet, run the SDK
peer in one terminal with `@tonconnect/sdk` and `@ton/core` installed. Run the UI test
in a second terminal. Both commands below run from the repository root.

```bash
node macOS/scripts/ton-connect-sdk-peer.cjs /tmp/fearless-ton-sdk-link
TEST_RUNNER_FEARLESS_TON_SDK_LINK_FILE=/tmp/fearless-ton-sdk-link xcodebuild \
  -project macOS/FearlessMac.xcodeproj -scheme FearlessMac -destination 'platform=macOS' \
  -only-testing:FearlessMacUITests/FearlessMacLaunchTests/testTonProofWithLiveSDKPeer test
```

Run the interface alone with sample data (no network, no keys):

```bash
swift run --package-path macOS/Packages/FearlessMacUI FearlessMacDemo
```

## Layout

| Path | What |
| --- | --- |
| `App/` | App target: composition root, Info.plist, entitlements, icon |
| `Packages/WalletCore` | Contract between UI and engine: models and service protocols |
| `Packages/FearlessMacEngine` | Wallet engine over `../Native`: vault, keys, chains, balances, transfers |
| `Packages/FearlessMacUI` | Design system, screens, preview data, demo and snapshot tools |
| `UITests/` | XCUITest launch tests against a throwaway wallet store |
| `docs/` | Architecture, engine notes, UI notes |

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the security model and
the rules each part follows.

## Signing

Debug builds are signed to run locally. Touch ID unlock needs the
data-protection keychain, which needs a build signed with the team's
provisioning profile. YubiKey backup also requires the team-signed build with
the `webcredentials:fearlesswallet.io` associated domain. An ad-hoc Debug build
can exercise export and restore with a manually entered backup passphrase.
