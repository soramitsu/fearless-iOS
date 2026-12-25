# Fearless Wallet for macOS: interface notes

The interface lives in `macOS/Packages/FearlessMacUI`. It talks to the wallet
only through `WalletCore.WalletServices` and never imports the engine.

## Package

| Target | What it is |
| --- | --- |
| `DesignSystem` | Brand colours, Figtree, brand marks, chain and token icons, reusable components, the Shikiban figures (seal, sync dial, loader) |
| `WalletUI` | Screens, view models, navigation, commands and scenes. Entry point: `FearlessScenes(services:)` |
| `WalletPreviewSupport` | In-memory implementation of every WalletCore protocol with sample data. Not linked into the app |
| `WalletUIPreviews` | Xcode canvas previews of the main screens |
| `FearlessMacDemo` | Runs the interface over the preview services, without the engine |
| `FearlessMacSnapshots` | Renders every screen to PNG in light and dark |
| `WalletUITests` | Swift Testing tests of the view models over the preview services |

```bash
cd macOS/Packages/FearlessMacUI
swift build --scratch-path .build-fable
swift test --scratch-path .build-fable
swift run --scratch-path .build-fable FearlessMacDemo [--scenario first-run|locked|empty|balance-failure|transfer-fails|long-history] [--slow] [--touch-id]
swift run --scratch-path .build-fable FearlessMacSnapshots <folder> [--only portfolio,send-review] [--sizes 1280x820] [--appearance dark] -AppleLanguages "(en)" -AppleLocale en_US
```

The demo has flags for unattended checks: `--no-activate` (do not take
focus), `--dump-menus` (build every menu and print its items and
shortcuts), `--exercise-settings` (choose View-menu items that change
preferences, then print a heartbeat), `--menu-bar-test` (turn the menu bar
extra on and off), `--main-thread-stacks` (print the main thread's stack a
few times).

The demo prints its sample app password at launch. Everything in the preview
package is public test material: Substrate's development accounts (Alice, Bob,
Charlie), the first accounts of the Hardhat test mnemonic, and BIP-39 test
vectors as "generated" phrases. None of it may hold funds.

## Screen map

```
Window "Fearless Wallet" (one window, min 900 × 600, default 1180 × 760)
├─ Launching            crest on the brand surface until the vault reports its state
├─ Onboarding           vault uninitialized, or unlocked with no wallet
│  ├─ Welcome           crest, wordmark, Create / I already have a wallet (phrase, seed, JSON, watch-only)
│  ├─ App password      strength meter, confirmation, guidance
│  ├─ Touch ID          offered only when the engine reports it available
│  ├─ New phrase        12 or 24 words, hidden until Reveal, Copy (concealed, 60 s), no save to file
│  ├─ Check backup      3 positions for 12 words, 4 for longer phrases; or Back Up Later
│  ├─ Import phrase     12–24 fields, autocomplete, paste of a whole phrase, Advanced, address preview
│  ├─ Import seed / JSON (file importer and drag and drop) / Watch-only
│  └─ Name and confirm  addresses the wallet will have, then it is stored; a phrase whose
│                       ///password earlier extensions read differently lists each Polkadot
│                       account ("All Fearless apps" first and preselected)
├─ Lock                 password, Touch ID when enabled (asked for once per lock when the
│                       window is key; never in snapshots), Forgot password → typed ERASE.
│                       The one automatic offer is spent only when a prompt starts: losing
│                       focus or opening the erase sheet while availability loads keeps it
└─ Main                 NavigationSplitView
   ├─ Sidebar           wallet switcher (menu), Portfolio, Assets, Activity, Polkaswap, Networks, sync dial, Lock
   ├─ Portfolio         backup banner, total with 24 h change, allocation, top holdings, networks, recent activity
   ├─ Assets            sortable table (Asset, Network, Price, 24h, Balance, Value) + inspector
   ├─ Activity          sortable table (Date, Type, Asset, Amount, From / To, Status) + inspector,
   │                    Load Older in a bottom bar while older pages exist
   ├─ Polkaswap         SORA 2 swap page (live price, token lists), confirmation, transaction status
   ├─ Networks          table of networks with sync state + inspector with the node editor
   └─ Sheets            Send (form → review → progress: final, failed or "sent, confirmation pending"),
                        Receive, Add Wallet, Back Up (words, plus key type, paths and password rule when the wallet needs them;
                        when paper cannot record the Polkadot path exactly, a warning and Export JSON Backup instead)
Settings (⌘,)           General · Security · Wallets · Networks
Menu bar extra          total, copy address, Receive, Open, Lock (off by default)
Acknowledgements        Help ▸ Acknowledgements: font licence, icon credits
About                   standard About panel
```

## Keyboard shortcuts

| Shortcut | Action | Menu |
| --- | --- | --- |
| ⌘N | New Wallet | File |
| ⇧⌘N | Import Wallet | File |
| ⇧⌘S | Send | Wallet |
| ⇧⌘R | Receive | Wallet |
| ⌘R | Refresh balances and activity | Wallet |
| ⇧⌘C | Copy Address (the selected asset's network in Assets, otherwise the wallet's first network) | Wallet |
| ⌘1 … ⌘9 | Switch to wallet 1 … 9 | Wallet |
| ⌃⌘L | Lock Fearless | Wallet |
| ⇧⌘H | Hide Balances | View |
| ⌃⌘S | Show or hide the sidebar | View |
| ⌃⌘I | Show or hide the inspector | View |
| ⌥⌘1 … ⌥⌘5 | Portfolio, Assets, Activity, Networks, Polkaswap | View |
| ⌘F | Search | Edit |
| ⌘, | Settings | App |
| ⏎ / ⎋ | Default / cancel button of a step or sheet | |
| Tab, Space, ⏎ in the phrase grid | Accept the first suggestion or move to the next word | |

View also has Show Testnets and Hide Zero Balances as checkable items.
Context menus on asset and activity rows: Copy Address, Copy Transaction Hash,
Send, Receive, Show in Explorer, Hide Asset. Double-click opens the inspector.

## Design decisions

**Native first, brand as accent.** Sidebar, toolbar, tables, inspector,
Settings, sheets, menus and focus rings are the system's. The brand shows in
four places: the accent colour, the crest, the full-window brand surfaces
(welcome, lock, launch) and the Shikiban figures.

**Colour.** `BrandPalette` holds the kit's fixed colours for brand surfaces.
`BrandColor` holds the colours of ordinary content; each follows light, dark
and Increase Contrast. The kit's bright accents (cyan for gains, gold for
final) fail contrast on a white window, so light appearance uses darker
steps of the same hues. Pink is used for primary actions and active
navigation only. The primary button is the system's prominent button tinted
`#D6006A` (white label 5.2:1).

**Type.** Headings and brand moments use Figtree (bundled, OFL 1.1, licence
shown in Help ▸ Acknowledgements). Body text, controls and every number use
the system font, so tables align and the app reads as a Mac app. The kit's
display face Sora ships only as WOFF2 and is not bundled.

**Brand surfaces are always dark.** Welcome, lock and launch use ink with the
icon's sunrise glow and the asanoha lattice, in light appearance too; the
window's appearance is switched to dark for them so the title bar matches.
The setup steps after the welcome sit beside a dark brand panel and use the
system appearance, like a Mac setup assistant.

**Portfolio.** The total sits on a brand card (lit rim, registration marks,
lattice, gold crest). Allocation is a thin segmented bar above a list that
gives each part's share and value, not a donut: parts are compared on one
line and read as text. Colours are a fixed categorical palette checked with
a palette validator in both appearances; a colour belongs to an asset or
network (catalog order), not to its rank, and anything past the seventh slot
is drawn as "Other". Top holdings are ranked bars on one baseline in one hue.

**Send is a sheet, not a window.** A transfer belongs to one wallet. A sheet
ties it to that wallet's window, keeps the wallet from being switched or
locked-and-swapped underneath it, allows exactly one transfer in flight per
window, and is where Mac users expect a short modal task. The sheet keeps
one size through form, review and progress so nothing jumps. Receive is a
sheet for the same reason; the address is also in the asset inspector.

**The seal.** After approval the sheet shows the kit's seal on an ink plate:
rings on approval, one side of the upward triangle for each of signed, sent
and included, the full figure in gold when final, a cyan comet on the stroke
it is waiting for, ember and a fall when it fails. A stage is lit only when
`TransferProgress` reports it. The Mac has one stage more than the kit's
table (final), which draws the kit's ignite.

**Three endings, three looks.** `finalized` is the gold figure. `failed`
(the network's definite verdict) turns the figure ember and breaks it.
`outcomeUnknown` (sent, but the confirmation never came) keeps the strokes
that happened in a neutral lilac with the missing stroke as a dashed trace,
says "Sent. Confirmation pending", marks the unconfirmed stages with a
question mark, and offers Copy Hash and Open Explorer with the advice to
check before sending again. A stream that ends without any verdict is shown
the same way. The seal is never gold or ember for something the app does
not know.

**History in pages.** Activity loads the newest page (100 entries) and
shows a bottom bar under the table, like a Mac list's footer: how far back
the list goes ("Showing activity since …") and a Load Older button that
appends the next page. Loading is explicit, not triggered by scrolling: the
table sorts by any column, so its last row is not always the oldest, and a
narrow filter would otherwise page through a whole history on its own.
Filters, search and sorting apply to every loaded page. Refresh (⌘R, a
sent transfer, a settings change) starts from the newest page again, and a
page that arrives after a refresh or a wallet switch is dropped. A network
that fails on an older page gets its own banner whose Retry loads the next
page again; a failure on the newest page keeps the Retry that refreshes.
When the last page has loaded the bar says "All activity is shown."
A refresh that fails while entries are shown keeps them and their place
for Load Older, and says so in a banner above the table with its own
Retry; the table's error state is only for a failure with nothing loaded.
Networks without a history feed get one calm note that names them ("…:
Activity lists only transfers sent from this Mac."), testnets only while
they are shown, and no Retry: asking again would not change the answer.

**Sync dial.** Balances are fetched per network (one `balances` call per
chain, in parallel), so the dial can show real answers out of real totals
and a failing network is reported inline without delaying the others.

**Scenes are created without side effects.** SwiftUI calls
`FearlessScenes.init` every time the app's body is re-evaluated. The app
model (which reads UserDefaults) is therefore built once, lazily, by a
`SceneModelStore` kept in `@State`; settings setters do nothing when the
value is unchanged; and the one preference the scene list reads (the menu
bar extra) is observed apart from the others. Building the model in `init`
caused an endless scene-update cycle on the first settings write: the app
died seconds after a first launch. `WindowChrome` only adjusts the title
bar; light and dark are left to `preferredColorScheme`.

**Accent colour.** Sidebar selection, default buttons and focus rings use
the system accent. The app target should define `AccentColor` in its asset
catalog (light `#D6006A`, dark `#FF4FA3`); a user who picked their own
accent in System Settings keeps it. The demo and the snapshot tool have no
bundle, so they ask for the system's pink accent for their own process.

**Icons stay visible.** A chain's glyph is white on the catalog's colour;
when that colour is pale (relative luminance above 0.6) the glyph is drawn
in ink instead, and every disc keeps a hairline edge, so no catalog colour
can make an icon disappear in either appearance.

**Menu bar extra is off by default.** Menu bar space is the user's, and a
visible wallet icon tells onlookers something. Settings ▸ General turns it
on. It never shows amounts while locked and follows privacy mode.

**Secrets.** The interface never writes a secret to UserDefaults (a test
checks the stored keys). Phrases are hidden until Reveal, hide again when
the window is not key, ask macOS to keep the window out of screenshots and
screen sharing while visible (`NSWindow.sharingType = .none`; best effort,
not every recorder honours it), and are copied as concealed
pasteboard items that are cleared after 60 seconds if unchanged. Recovery
words and derivation paths are typed into `SecretTextField`, an AppKit field
with a field editor of its own and AppKit's text services off (the shared
field editor of other fields is untouched): words take Roman-script input
sources only, paths take any input source and reach derivation byte for
byte. A shown raw seed is plain text beside its `SecureField`, a shown path
with a `///password` is copied only with its concealed copy button, and the
import steps ask macOS to keep their window out of screen capture (best
effort; not every recorder honours it) and tell the user to stop sharing. Locking
drops wallets, balances, history, open sheets and typed passwords at once,
before the vault confirms.

**A late approval publishes nothing.** Revealing a phrase and exporting a
keystore wait for the vault (a password check, a Touch ID prompt). The
sheet can be cancelled, locked away, pointed at another wallet or replaced
by another sheet meanwhile. `WalletsSettingsModel` counts those events; an
approval that returns under a later count is stale, and its phrase,
keystore or error is dropped without being stored or shown. The app model
ends a sheet's secrets however the sheet goes, including when a menu
command opens another sheet over it. A save panel left open cannot save a
later export under its own file name.

**The backup password is confirmed byte for byte.** The JSON keystore is
sealed with the export password's exact UTF-8 bytes (scrypt), and opens only
with them. Swift's `==` calls two spellings of one accented letter equal (ä
as one code point, or a + ◌̈), so the export sheet compares the password and
its confirmation with `ExactText.same` and says they must match exactly
otherwise. A keystore, being approved or ready to save, belongs to the
account and the exact bytes the sheet held when approval began: other bytes
in either field, or another account, disown the approval and drop a ready
keystore (wiped), so a keystore sealed with earlier bytes is never "ready"
and a save panel opened for it saves nothing. Writing the same bytes back
(a field ending its editing) keeps it.

**Paper is not always enough.** Derivation reads the Polkadot path byte for
byte, and a restore from paper types what the paper shows. Only printable
ASCII (U+0021–U+007E) is sure to come back as the same bytes: one spelling on
every keyboard, read alike by every password rule. Anything else may not:
an accent has a precomposed and a decomposed spelling (`//café///é` read by
NFKD does not open from a decomposed retyping), a space does not show how
many there are, and a control or zero-width character does not show at all.
The Ethereum `///password` is a BIP-39 passphrase read as NFKD, which folds
accents but keeps a zero-width character, so the same rule applies to it.
So the backup sheet asks for a written copy of the settings only when both
paths are printable ASCII (`PaperBackup`). Otherwise it gives one warning,
naming the account (or both) that the words and settings may not restore,
and one action, Export JSON Backup, which opens the encrypted export of that
account (the Polkadot one when both are at risk; the sheet can switch) in
the same sheet. The engine's `Fix102EngineRetypingTests` derive each refused
case from its retyped path and show that no import candidate opens it.

**The fee is always in view.** A fee can be paid in a token the user has
hidden in Settings (ETH under a USDC transfer). Send looks the fee token up
among its rows and, failing that, in the whole catalog. A transfer whose fee
cannot be shown cannot be reviewed or approved; the form says so.

**Snapshots use the window server's picture.** The brief asked for
`bitmapImageRepForCachingDisplay` / `cacheDisplay`. On this macOS the
sidebar, inspector and toolbar live in system material layers that
`cacheDisplay` does not draw (they come out blank), so the tool captures its
own off-screen window with `CGWindowListCreateImage` (no permission needed
for the process's own windows) and keeps `cacheDisplay` as the fallback.
Sheets are captured as panels and composited over the dimmed main window.
Windows are placed far outside every display; nothing appears on screen.

## Accessibility

- Amounts: `AmountText` and `FiatText` read the full value with its symbol,
  or "hidden" in privacy mode. Gains and losses carry an arrow and a sign,
  never colour alone. Status pills carry an icon and a word.
- Addresses are read in groups of four characters, spelled out; the tooltip
  holds the whole address. The review step shows the whole recipient address.
- Every control has a label and, where it helps, a `.help` tooltip with its
  shortcut. Decorative marks are hidden from VoiceOver; the crest is labelled
  "Fearless".
- Keyboard: every step has a default and a cancel button; the phrase grid
  moves with Tab, Space and Return; tables, sidebar and menus are the
  system's and keep their keyboard behaviour.
- Reduce Motion: the seal, the dial and the loader show their state without
  moving; the backdrop glows stand still; presses do not scale; the
  wrong-password shake is replaced by the message.
- Increase Contrast: `BrandColor` has dedicated steps; cards and pills gain
  solid borders.
- Reduce Transparency: the toast and choice cards become opaque.
- Hidden phrase words are withheld from VoiceOver until revealed.

## Known gaps

- English only. No string catalog yet.
- The welcome and launch use the crest and the solar figure. The kit's
  video hero, launch flight and sounds are not ported.
- The About panel shows the version of the bundle that hosts it, so the
  demo (no bundle) shows none.
- Numeric table columns are right-aligned but their headers are not:
  `TableColumn.alignment` needs macOS 15.
- Passwords and phrases are Swift strings while they are on screen; they are
  cleared from the models as soon as they are used but cannot be zeroed.
- Search and filters cover the loaded pages only; older entries need Load
  Older first. Pages do not load on scroll.
- Connect Website (⌘K) opens one window for WalletConnect, TON Connect and Iroha Connect pairing, approvals and session management. Hardware wallet, staking and NFT screens are outside this UI.
- When Iroha Connect is available, sakura petals drift by the pairing crest.
  They fill the window during an Iroha connection and its reviews. Reduce Motion
  keeps the petals still, and the animation pauses when the window is inactive.
- VoiceOver was reviewed in code, not in a full audit with the screen
  reader running.

## Polkaswap

Open **Wallet → Polkaswap** in the sidebar or **View → Polkaswap** (⌥⌘5).
The row carries Polkaswap’s flower. The page works like polkaswap.io: a **From**
and a **To** field with token logos, balances and values, a round button between
them that turns the pair around, and one button that says what is missing or
goes on. A price arrives when the typing stops and is asked for again every 30
seconds while the window is active. **Max** leaves the network fee when the token
is XOR. The price impact turns amber from 1 % and red from 5 %.

Click a token to search the list by name, symbol or SORA asset ID. Held tokens
come first. The list uses Polkaswap’s public token whitelist. A token appears when its listed ID
and decimal precision match the SORA 2 registry. The wallet can read its
last verified list offline. Use **Refresh whitelist** to check for changes.
The Assets table uses the same list for SORA 2. Logos are found by asset ID,
never by symbol, and ship with the app (`macOS/scripts/sync-polkaswap-artwork.py`),
so a listed token cannot borrow another one’s logo. The button at the top
right sets the slippage: 0.1, 0.5 or 1 %, or any other from 0.01 to 5 %.

**Swap** opens **Confirm swap** with the exact figures: both asset IDs, the DEX ID,
expected and minimum return, price impact, route, pool fee, XOR network fee and
expiry. The price under review does not change; after 90 seconds a new one is
needed. Swaps are exact-input only, so the **To** amount cannot be typed.
A wallet with a Substrate account can see prices. Signing wallets can
approve a swap with the app password or enabled Touch ID. The result shows the
transaction hash when broadcast and follows it through finality. Open
**Activity** to find a submitted swap again.

## Earlier payments

The send sheet, Polkaswap and website requests can stop before signing because an earlier
payment of the account is unresolved (`EarlierTransferView`). The message names the full hash,
and the user can confirm again or leave. `ReadReceipt` reports a message as read once it was
fully scrolled into view on a visible window of the active app with the wallet unlocked.
It reports the hash of a sent transaction in the same way. A website request stays open
meanwhile, and the website hears nothing about it.

## Contract requests and updates

Filed in `contract-requests.md` on 2026-11-22 (lane `ui`) and answered by
the coordinator the same day:

1. **Backup state of a new wallet.** Applied as
   `WalletImportSource.created(words:options:)`: a phrase made on this Mac is
   stored with origin `.created` and `isBackedUp == false`, every other
   source as backed up. The create flow uses `.created` for the address
   preview and for `addWallet`, calls `markBackedUp` only after the backup
   check passes, and the reminder reads `wallet.isBackedUp` alone.
2. **Fee and maximum for an incomplete draft.** Guaranteed by the doc
   comment of `prepare`; "Max" calls it with the draft as it stands.
3. **History in pages.** Applied on 2026-11-24 as
   `activity(of:assets:before:limit:)` with an opaque `ActivityCursor` and
   `ActivityPage.nextCursor`. `ActivityStore` keeps the loaded pages, merges
   a later page by id (every page carries the current copy of the transfers
   sent from this Mac, so a resolved one replaces its pending copy) and
   drops stale pages by generation. The preview services page too
   (`PreviewScenario.longHistory`: 254 entries, three pages; demo
   `--scenario long-history`, snapshot `activity-long-history`).
4. **Icon name for tokens.** Applied as `Asset.tokenIconName`. The asset
   icon uses it first, then a bundled token icon matching the ticker, then
   the chain glyph, then a monogram.

Second contract update (from the engine review), adopted:

- `TransferProgress.outcomeUnknown(reason:)` has its own seal state and
  wording (see "Three endings" above), a preview scenario
  (`PreviewScenario.transferOutcomeUnknown`) and a snapshot.
- `exportMnemonic` returns `MnemonicBackup`. The backup sheet shows the
  words as before and, when `needsDerivationDetails` is true, the key type
  and both derivation paths under the same reveal rule as the words (the
  Substrate path may end in `///password`).
- Review finding fixed: options set on an import screen no longer leak. The
  derivation is reset to `.standard` whenever a flow is chosen or left, and
  a created wallet always uses `.standard` (the create flow has no Advanced
  options). Tests cover the import → back → create sequence.
