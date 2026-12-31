import Foundation

// The UI talks to the wallet only through these protocols. The engine
// (FearlessMacEngine/WalletEngine) implements them for real networks; the UI
// package ships an in-memory implementation for previews, demos and tests.
// Every method is safe to call from the main actor; implementations do their
// own work off the main thread.

/// App password, lock state and Touch ID. Secrets are only readable while
/// the vault is unlocked.
public protocol VaultServicing: Sendable {
    func state() async -> VaultState
    /// Emits the current state first, then every change (lock, unlock, erase).
    func stateUpdates() -> AsyncStream<VaultState>
    /// First run: sets the app password and leaves the vault unlocked.
    /// Throws `.passwordTooWeak` when `PasswordPolicy.isAcceptable` is false.
    func initialize(password: String) async throws
    func unlock(_ approval: UserApproval) async throws
    func lock() async
    func changePassword(current: String, new: String) async throws
    func biometricsAvailability() async -> BiometricsAvailability
    func setBiometricsEnabled(_ enabled: Bool, password: String) async throws
    /// Re-checks the user without changing lock state (before revealing a
    /// phrase, exporting or signing). Throws `.wrongPassword` /
    /// `.biometricsCancelled`.
    func verify(_ approval: UserApproval) async throws
    /// Deletes every wallet, secret and setting of the engine ("Forgot
    /// password"). Leaves the vault `.uninitialized`.
    func eraseAllData() async throws
}

public protocol WalletServicing: Sendable {
    func wallets() async throws -> [Wallet]
    /// BIP-39 English word list, for autocomplete in phrase entry.
    var mnemonicWordList: [String] { get }
    func generateMnemonic(length: MnemonicLength) async throws -> [String]
    func validateMnemonic(_ words: [String]) async -> MnemonicValidation
    /// Addresses an import would produce; does not store anything.
    func previewAddresses(for source: WalletImportSource) async throws -> WalletAddressPreview
    /// Every account the source can open, the source's own options first
    /// (exactly the account `addWallet` stores for the source). A recovery
    /// phrase whose Substrate path reads differently under the earlier
    /// Fearless rules also gives one candidate per other rule that opens a
    /// different account (in the order `.nfkd`, `.nfc`, `.asTyped`); every
    /// other source gives exactly one. Import the chosen candidate with
    /// `source.replacingOptions(candidate.options)`. Stores nothing.
    func importCandidates(for source: WalletImportSource) async throws -> [WalletImportCandidate]
    /// Stores a new wallet. Needs an unlocked vault (except watch-only).
    /// Throws `.duplicateWallet` if every account of the source is already
    /// held, by one wallet or spread over several, naming a wallet that holds
    /// all of them when one does (a new Substrate path or password rule of a
    /// phrase on this Mac is a new wallet, though it shares the EVM account).
    /// `.created` wallets start with `isBackedUp == false`; every other
    /// source is stored as backed up (the user already holds the backup).
    func addWallet(name: String, source: WalletImportSource) async throws -> Wallet
    func renameWallet(_ id: WalletID, to name: String) async throws
    func deleteWallet(_ id: WalletID) async throws
    func markBackedUp(_ id: WalletID) async throws
    /// Re-verifies the user, then returns the phrase with its derivation options.
    func exportMnemonic(_ id: WalletID, approval: UserApproval) async throws -> MnemonicBackup
    /// Complete, re-importable signing material after fresh approval.
    func backupMaterial(_ id: WalletID, approval: UserApproval) async throws -> WalletFileMaterial
    /// Polkadot.js-compatible JSON keystore of the wallet's account for `ecosystem`.
    func exportJSON(_ id: WalletID, ecosystem: Ecosystem, approval: UserApproval, exportPassword: String) async throws -> Data
    /// The wallet's stable address on `chainID`, formatted for that chain.
    func address(of id: WalletID, on chainID: ChainID) async throws -> String
    /// An address for a new payment. Bitcoin can use a fresh address as its account is used.
    func receiveAddress(of id: WalletID, on chainID: ChainID) async throws -> String
    /// BIP49 discovery is opt-in for one wallet until lock. Nil approval turns it off.
    func wrappedBitcoinEnabled(for id: WalletID) async -> Bool
    func setWrappedBitcoin(for id: WalletID, approval: UserApproval?) async throws
}

public protocol ChainCatalogServicing: Sendable {
    func chains() async -> [Chain]
    func assets() async -> [Asset]
}

public protocol NodeServicing: Sendable {
    func nodes(for chainID: ChainID) async -> [ChainNode]
    /// The node in use; nil means automatic selection.
    func selectedNode(for chainID: ChainID) async -> ChainNode?
    func selectNode(_ node: ChainNode?, for chainID: ChainID) async
    /// Checks the endpoint answers for the right network before saving it.
    func addCustomNode(name: String, url: URL, for chainID: ChainID) async throws -> ChainNode
    func removeCustomNode(_ node: ChainNode, for chainID: ChainID) async
}

public protocol BalanceServicing: Sendable {
    /// Fetches balances; one result per requested asset. A failing chain
    /// never hides the others.
    func balances(of walletID: WalletID, assets: [AssetID]) async -> [AssetID: Result<AssetBalance, WalletError>]
}

/// Reads every token an account holds, also those the catalog does not list.
public protocol HeldTokenServicing: Sendable {
    /// The networks this works on. Their native asset stays with `BalanceServicing`.
    var heldTokenChains: Set<ChainID> { get }
    /// Never throws: what could not be read is said in the result.
    func heldTokens(of walletID: WalletID, on chainID: ChainID) async -> HeldTokens
}

public protocol PriceServicing: Sendable {
    func prices(for priceIDs: Set<String>, in currency: FiatCurrency) async throws -> [String: AssetPrice]
}

public protocol TransferServicing: Sendable {
    func validateRecipient(_ address: String, on chainID: ChainID) async -> RecipientValidation
    /// Fee, max sendable and every issue for a draft. Never throws; network
    /// problems become `.network` issues. `fee` and `maxSendable` are
    /// estimated (against the wallet's own address) also when the recipient
    /// is empty or invalid or the amount is zero, so "Max" works on a
    /// half-filled form; the issues still report what is missing.
    func prepare(_ request: TransferRequest) async -> TransferPreparation
    /// Re-verifies the user, signs and submits; the stream reports each stage
    /// and ends after `.finalized`, `.failed` or `.outcomeUnknown`. Throws before signing on a
    /// failed approval or a blocking issue, and `WalletError.earlierTransfer` while an earlier
    /// transfer of the account on that network is unresolved or was never reported to the user.
    func submit(_ request: TransferRequest, approval: UserApproval) async throws -> AsyncThrowingStream<TransferProgress, Error>
    /// The user read these messages: each hash was on a visible screen of the unlocked app.
    /// Call it for the hash of a `.broadcast` transfer (`.sent`) and for `EarlierTransferNotice.receipts`.
    /// A message that was never acknowledged costs one more stop, never a second payment.
    func acknowledge(_ receipts: [TransferReceipt]) async
}

public extension TransferServicing {
    func acknowledge(_: [TransferReceipt]) async {}
}

public protocol ActivityServicing: Sendable {
    /// One page of the wallet's history, newest first, optionally limited to
    /// some assets.
    ///
    /// `cursor` nil asks for the newest page; pass the previous page's
    /// `nextCursor` (with the same wallet and assets) for the next older one.
    /// The service throws when a cursor belongs to another wallet or filter.
    /// `limit` caps the indexer rows of a page (at least 1); every page also
    /// holds every transfer sent from this Mac that the wallet lists, so it
    /// can be longer. Those are the transfers its own account sent on their
    /// network, also from another wallet that holds the same account (one
    /// phrase imported with two Substrate password rules shares its Ethereum
    /// account). A page can be empty while `nextCursor` is not nil.
    ///
    /// Pages continue exactly where the previous one stopped, across every
    /// network, with no row repeated or skipped (except the transfers sent
    /// from this Mac, described on `ActivityPage.items`). A row indexed after
    /// the first page appears only on a new first page, never on an older one.
    /// A network that fails on a later page is reported in `unavailable` and
    /// retried with the next page, so its rows can arrive after older rows of
    /// other networks. A network without a history feed is named in
    /// `ActivityPage.localOnly` instead.
    func activity(of walletID: WalletID, assets: [AssetID]?, before cursor: ActivityCursor?, limit: Int) async throws -> ActivityPage
}

public extension ActivityServicing {
    /// The newest page of the wallet's history (`ActivityPage.defaultLimit` rows).
    func activity(of walletID: WalletID, assets: [AssetID]?) async throws -> ActivityPage {
        try await activity(of: walletID, assets: assets, before: nil, limit: ActivityPage.defaultLimit)
    }
}

extension WalletServicing {
    public func wrappedBitcoinEnabled(for _: WalletID) async -> Bool { false }

    public func setWrappedBitcoin(for _: WalletID, approval _: UserApproval?) async throws {
        throw WalletError.unsupportedChain
    }

    public func receiveAddress(of id: WalletID, on chainID: ChainID) async throws -> String {
        try await address(of: id, on: chainID)
    }

    /// One candidate: the source as given.
    public func importCandidates(for source: WalletImportSource) async throws -> [WalletImportCandidate] {
        let preview = try await previewAddresses(for: source)
        return [WalletImportCandidate(options: source.derivationOptions ?? .standard, preview: preview)]
    }
}

/// Everything the UI needs, injected at the app's composition root.
public struct WalletServices: Sendable {
    public let vault: any VaultServicing
    public let wallets: any WalletServicing
    public let catalog: any ChainCatalogServicing
    public let nodes: any NodeServicing
    public let balances: any BalanceServicing
    public let prices: any PriceServicing
    public let transfers: any TransferServicing
    public let polkaswap: (any PolkaswapServicing)?
    public let activity: any ActivityServicing
    public let tonAccounts: (any TonAccountServicing)?
    public let irohaConnect: (any IrohaConnectSigning)?
    public let solanaDApps: (any SolanaDAppSigning)?
    public let evmTransactions: (any EVMWebsiteTransactionServicing)?
    public let evmDApps: (any EVMDAppSigning)?
    public let heldTokens: (any HeldTokenServicing)?

    public init(
        vault: any VaultServicing,
        wallets: any WalletServicing,
        catalog: any ChainCatalogServicing,
        nodes: any NodeServicing,
        balances: any BalanceServicing,
        prices: any PriceServicing,
        transfers: any TransferServicing,
        activity: any ActivityServicing,
        polkaswap: (any PolkaswapServicing)? = nil,
        solanaDApps: (any SolanaDAppSigning)? = nil,
        evmDApps: (any EVMDAppSigning)? = nil,
        evmTransactions: (any EVMWebsiteTransactionServicing)? = nil,
        irohaConnect: (any IrohaConnectSigning)? = nil,
        tonAccounts: (any TonAccountServicing)? = nil,
        heldTokens: (any HeldTokenServicing)? = nil
    ) {
        self.vault = vault
        self.wallets = wallets
        self.catalog = catalog
        self.nodes = nodes
        self.balances = balances
        self.prices = prices
        self.transfers = transfers
        self.polkaswap = polkaswap
        self.activity = activity
        self.irohaConnect = irohaConnect
        self.solanaDApps = solanaDApps
        self.tonAccounts = tonAccounts
        self.evmTransactions = evmTransactions
        self.evmDApps = evmDApps
        self.heldTokens = heldTokens
    }
}
