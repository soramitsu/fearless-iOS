import Foundation
import IrohaCrypto
import WalletCore

extension EngineStore: WalletServicing {
    private static let vocabulary: [String] = {
        guard let url = Bundle.module.url(forResource: "english", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }()

    nonisolated var mnemonicWordList: [String] {
        Self.vocabulary
    }

    func generateMnemonic(length: MnemonicLength) throws -> [String] {
        guard let strength = IRMnemonicStrength(rawValue: UInt(length.rawValue * 32 / 3))
        else { throw WalletError.invalidMnemonic }
        do {
            return try mnemonicGenerator(strength)
        } catch { throw WalletError.storage("Unable to generate recovery words.") }
    }

    func validateMnemonic(_ words: [String]) -> MnemonicValidation {
        guard MnemonicLength(rawValue: words.count) != nil else { return .invalidLength(count: words.count) }
        let unknown = words.indices.filter { !Self.vocabulary.contains(words[$0]) }
        guard unknown.isEmpty else { return .unknownWords(indices: unknown) }
        return (try? IRMnemonicCreator().mnemonic(fromList: words.joined(separator: " "))) == nil ? .invalidChecksum :
            .valid
    }

    func wallets() throws -> [Wallet] {
        if let verifiedWallets {
            return verifiedWallets
        }
        guard state() == .uninitialized else { throw WalletError.vaultLocked }
        let records = try files.read([Wallet].self, "wallets.json") ?? []
        guard records.allSatisfy(\.isWatchOnly) else {
            throw WalletError.storage("Signing wallets require an authenticated vault.")
        }
        return records
    }

    func previewAddresses(for source: WalletImportSource) throws -> WalletAddressPreview {
        try Self.preview(for: WalletKeys.importSource(source).accounts)
    }

    func importCandidates(for source: WalletImportSource) throws -> [WalletImportCandidate] {
        try WalletKeys.candidates(source).map { candidate in
            try WalletImportCandidate(options: candidate.options, preview: Self.preview(for: candidate.accounts))
        }
    }

    private static func preview(for accounts: [WalletAccount]) throws -> WalletAddressPreview {
        try WalletAddressPreview(
            substrate: accounts.first(where: { $0.ecosystem == .substrate }).map { try WalletKeys.address($0, prefix: 0) },
            evm: accounts.first(where: { $0.ecosystem == .evm }).map { try WalletKeys.address($0, prefix: nil) },
            solana: accounts.first(where: { $0.ecosystem == .solana }).map { try WalletKeys.address($0, prefix: nil) },
            bitcoin: accounts.first(where: { $0.ecosystem == .bitcoin })
                .map { try WalletKeys.address($0, prefix: nil) }
        )
    }

    func addWallet(name: String, source: WalletImportSource) throws -> Wallet {
        if case .watchOnly = source {} else if key == nil {
            throw WalletError.vaultLocked
        }
        let material = try WalletKeys.importSource(source)
        var records = try wallets()
        // A duplicate adds no account: every one is already held, by one
        // wallet or spread over several. The same phrase under another
        // Substrate path or password rule shares the EVM account but opens a
        // new Polkadot one, so it is allowed.
        let wanted = try Set(material.accounts.map(Self.heldAccount))
        let holdings = try records.map { try (id: $0.id, accounts: Set($0.accounts.map(Self.heldAccount))) }
        let held = holdings.reduce(into: Set<String>()) { $0.formUnion($1.accounts) }
        // Name a wallet that holds them all when one does.
        if wanted.isSubset(of: held), let existing = holdings.first(where: { wanted.isSubset(of: $0.accounts) })
            ?? holdings.first(where: { !$0.accounts.isDisjoint(with: wanted) }) {
            throw WalletError.duplicateWallet(existing: existing.id)
        }
        // A phrase generated on this Mac waits for the backup check; any other
        // source already exists outside the app.
        let wallet = Wallet(
            name: name,
            origin: material.origin,
            accounts: material.accounts,
            createdAt: Date(),
            isBackedUp: material.origin != .created
        )
        records.append(wallet)
        if let secret = material.secret {
            try commit(records, updating: wallet.id, secret: secret)
        } else {
            try saveMetadata(records)
        }
        return wallet
    }

    /// An account as the duplicate rule compares it: ecosystem and address.
    private static func heldAccount(_ account: WalletAccount) throws -> String {
        try account.ecosystem.rawValue + " " + WalletKeys.address(account, prefix: 0)
    }

    private func saveMetadata(_ records: [Wallet]) throws {
        if let key {
            try commit(records, document: document(), using: key)
        } else {
            guard state() == .uninitialized, records.allSatisfy(\.isWatchOnly) else { throw WalletError.vaultLocked }
            try files.write(records, "wallets.json")
        }
    }

    private func commit(_ records: [Wallet], updating id: WalletID, secret: WalletSecret?) throws {
        guard let key else { throw WalletError.vaultLocked }
        var doc = try document()
        var entries = try secrets(doc, using: key)
        entries[id.description] = secret
        doc.secrets = try seal(JSONEncoder().encode(entries), key: key, domain: "Fearless.wallets.v2")
        try commit(records, document: doc, using: key)
    }

    func wallet(_ id: WalletID) throws -> Wallet {
        guard let wallet = try wallets().first(where: { $0.id == id }) else { throw WalletError.walletNotFound }
        return wallet
    }

    func deleteWallet(_ id: WalletID) throws {
        let wallet = try wallet(id)
        // Its unsettled payments still stop the account when it is imported again.
        try? nameSenders()
        let remaining = try wallets().filter { $0.id != id }
        if wallet.isWatchOnly {
            try saveMetadata(remaining)
        } else {
            try commit(remaining, updating: id, secret: nil)
        }
        if let previous = wrappedBitcoin.removeValue(forKey: id) {
            Task { [bitcoin] in await bitcoin.invalidate(previous) }
        }
        forgetUnusedTokens()
    }

    private func edit(_ id: WalletID, change: (inout Wallet) -> Void) throws {
        var all = try wallets()
        guard let index = all.firstIndex(where: { $0.id == id }) else { throw WalletError.walletNotFound }
        change(&all[index])
        try saveMetadata(all)
    }

    func renameWallet(_ id: WalletID, to name: String) throws {
        try edit(id) { $0.name = name }
    }

    func markBackedUp(_ id: WalletID) throws {
        try edit(id) { $0.isBackedUp = true }
    }

    func approvedSecret(_ id: WalletID, _ approval: UserApproval) async throws -> WalletSecret {
        guard key != nil else { throw WalletError.vaultLocked }
        let record = try wallet(id)
        guard !record.isWatchOnly else { throw WalletError.watchOnly }
        let epoch = generation
        try await verify(approval)
        guard epoch == generation else { throw WalletError.vaultLocked }
        return try unlockedSecret(id)
    }

    private func unlockedSecret(_ id: WalletID) throws -> WalletSecret {
        guard let key else { throw WalletError.vaultLocked }
        let record = try wallet(id)
        guard !record.isWatchOnly else { throw WalletError.watchOnly }
        guard let secret = try secrets(document(), using: key)[id.description]
        else { throw WalletError.storage("Wallet key is missing.") }
        guard try secret.accounts() == record.accounts
        else { throw WalletError.storage("Wallet account metadata failed verification.") }
        return secret
    }

    func backupMaterial(_ id: WalletID, approval: UserApproval) async throws -> WalletFileMaterial {
        try await approvedSecret(id, approval).fileMaterial(name: wallet(id).name)
    }

    func exportMnemonic(_ id: WalletID, approval: UserApproval) async throws -> MnemonicBackup {
        try await approvedSecret(id, approval).mnemonicBackup()
    }

    func exportJSON(
        _ id: WalletID,
        ecosystem: Ecosystem,
        approval: UserApproval,
        exportPassword: String
    ) async throws -> Data {
        try await approvedSecret(id, approval).exportJSON(
            ecosystem: ecosystem,
            name: wallet(id).name,
            password: exportPassword
        )
    }

    func sign(_ payload: Data, walletID: WalletID, ecosystem: Ecosystem, approval: UserApproval) async throws -> Data {
        try await approvedSecret(walletID, approval).sign(payload, ecosystem: ecosystem)
    }

    func address(of id: WalletID, on chainID: ChainID) throws -> String {
        let chain = try Catalog.chain(chainID)
        let record = try wallet(id)
        if let network = chain.ton {
            return try tonAccount(for: id).displayAddress(on: network)
        }
        if let deployment = chain.iroha {
            return try deployment.accountAddress(publicKey: nexusPublicKey(of: id))
        }
        guard let account = record.account(for: chain.ecosystem)
        else { throw WalletError.unsupportedChain }
        return try WalletKeys.address(account, prefix: chain.prefix)
    }

    /// The key the user chose for Nexus. The Receive sheet shows the account of one that
    /// cannot sign on this Mac as view-only.
    func nexusPublicKey(of id: WalletID) throws -> Data {
        guard try wallet(id).hasRecoveryPhrase else { throw WalletError.unsupportedChain }
        return try unlockedSecret(id).nexusPublicKey()
    }

    func bitcoinDescriptor(of id: WalletID) throws -> BitcoinKeyDerivation.AccountDescriptor {
        guard let account = try wallet(id).account(for: .bitcoin) else { throw WalletError.unsupportedChain }
        return try WalletKeys.bitcoinDescriptor(account)
    }

    func bitcoinDiscovery(of id: WalletID) throws -> BitcoinDiscovery {
        try BitcoinDiscovery(native: bitcoinDescriptor(of: id), wrapped: wrappedBitcoin[id])
    }

    func wrappedBitcoinEnabled(for id: WalletID) async -> Bool {
        wrappedBitcoin[id] != nil
    }

    func setWrappedBitcoin(for id: WalletID, approval: UserApproval?) async throws {
        if let approval {
            let secret = try await approvedSecret(id, approval)
            try Task.checkCancellation()
            wrappedBitcoin[id] = try secret.wrappedBitcoinDescriptor()
        } else if let previous = wrappedBitcoin.removeValue(forKey: id) {
            await bitcoin.invalidate(previous)
        }
    }

    func bitcoinSigningKeys(of id: WalletID, paths: [String], approval: UserApproval) async throws -> [String: Data] {
        let secret = try await approvedSecret(id, approval)
        return try secret.bitcoinSigningKeys(paths: paths, wrapped: wrappedBitcoin[id])
    }
}

extension EngineStore {
    func tonAccount(for id: WalletID) throws -> TonWebsiteAccount {
        guard try wallet(id).hasRecoveryPhrase else { throw WalletError.unsupportedChain }
        return try TonWebsiteIdentity(secret: unlockedSecret(id)).account
    }

    func signTonProof(walletID: WalletID, address: String, domain: String, payload: String,
                      timestamp: UInt64, approval: UserApproval) async throws -> Data {
        let secret = try await approvedSecret(walletID, approval)
        return try TonWebsiteIdentity(secret: secret).signProof(address: address, domain: domain,
                                                               payload: payload, timestamp: timestamp)
    }
}

extension NetworkServices: IrohaConnectSigning {
    func approveConnection(walletID: WalletID, approval: UserApproval,
                           challenge: IrohaConnectionChallenge) async throws -> IrohaConnectionProof {
        try await store.approveConnection(walletID: walletID, approval: approval, challenge: challenge)
    }

    /// Signs for a website, which submits the transaction itself.
    func signTransaction(walletID: WalletID, approval: UserApproval, transaction: IrohaReviewedTransaction) async throws -> Data {
        let id = transaction.network.chainID
        return try await withSettledAccount(on: id, sender: transferAccount(walletID, on: id)) {
            try await store.signTransaction(walletID: walletID, approval: approval, transaction: transaction)
        }
    }
}

extension EngineStore: IrohaConnectSigning {
    func approveConnection(
        walletID: WalletID,
        approval: UserApproval,
        challenge: IrohaConnectionChallenge
    ) async throws -> IrohaConnectionProof {
        guard try wallet(walletID).hasRecoveryPhrase else {
            throw IrohaConnectionApprovalError.requiresRecoveryPhrase
        }
        return try await approvedSecret(walletID, approval).proveIrohaConnection(challenge)
    }

    func signTransaction(walletID: WalletID, approval: UserApproval, transaction: IrohaReviewedTransaction) async throws -> Data {
        let secret = try await approvedSecret(walletID, approval)
        return try secret.signIrohaTransaction(transaction)
    }
}
