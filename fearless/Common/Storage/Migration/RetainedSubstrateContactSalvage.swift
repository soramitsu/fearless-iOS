import Foundation
import RobinHood
import SQLite3
import SSFModels
#if canImport(SSFAssetManagmentStorage)
    import SSFAssetManagmentStorage
#endif

/// What a set-aside Substrate store held that the user made themselves.
/// Network data is downloaded again; these are not.
protocol RetainedTonConnectSessionStoring {
    func sessions() async throws -> [LegacyTonConnectSession]
    func restoreRetained(_ session: LegacyTonConnectSession) async throws
}

struct RetainedSubstrateStoreContents: Equatable {
    let contacts: [Contact]
    let tonConnectSessions: [LegacyTonConnectSession]
    let nodePreferences: [RetainedChainNodePreferences]
}

/// The nodes a user added to one chain and the node they picked for it.
/// URLs, names and API key names only: no session key and no wallet secret,
/// so they may wait in a file until the first chain sync creates the chain.
struct RetainedChainNodePreferences: Codable, Equatable {
    let chainId: String
    let customNodes: [ChainNodeModel]
    let selectedNode: ChainNodeModel?
}

/// Best-effort recovery never opens the retained file itself. A private
/// family copy includes the WAL, so the last shipped edits are retained.
/// Columns are probed with `PRAGMA table_info`, because shipped models differ:
/// `connectionType` is absent before 4.0.4 (186efaed), `name` and `iconUrl`
/// in early development models, `customNodes` and `selectedNode` before 2.0.4.
enum RetainedSubstrateContactSalvage {
    /// Malformed or unbounded cache data must not hold up healthy wallets.
    static let rowLimit = 10000
    static let valueByteLimit = 65536

    static func contacts(from store: URL, fileManager: FileManager = .default) -> [Contact] {
        contents(from: store, fileManager: fileManager)?.contacts ?? []
    }

    /// Nil when the archive could not be copied or opened, so that a later
    /// launch tries again. A part the store's model lacks reads as empty.
    static func contents(from store: URL, fileManager: FileManager = .default) -> RetainedSubstrateStoreContents? {
        let root = fileManager.temporaryDirectory.appendingPathComponent("RetainedContacts-" + UUID().uuidString)
        do {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? fileManager.removeItem(at: root) }
            let copy = root.appendingPathComponent(store.lastPathComponent)
            try SQLiteStoreFamilyCopier.copy(
                from: store,
                to: copy,
                includingSharedMemory: false,
                fileManager: fileManager,
                limits: .substrateStorageProduction
            )
            guard let database = RetainedSQLiteReader(path: copy.path) else { return nil }
            return RetainedSubstrateStoreContents(
                contacts: readContacts(database),
                tonConnectSessions: readTonConnectSessions(database),
                nodePreferences: readNodePreferences(database)
            )
        } catch { return nil }
    }

    static func missing(_ retained: [Contact], from current: [Contact]) -> [Contact] {
        // The shipped repository keys by address (not address+chain). Avoid
        // overwriting a current contact even when an archive used another chain.
        var knownAddresses = Set(current.map(\.address))
        return retained.filter { knownAddresses.insert($0.address).inserted }
    }

    static func salvageFromRetainedStores() {
        RetainedSubstrateSalvageCoordinator.shared.start()
    }

    private static func readContacts(_ database: RetainedSQLiteReader) -> [Contact] {
        let columns = database.columns(of: "ZCDCONTACT")
        guard columns.isSuperset(of: ["ZADDRESS", "ZCHAINID", "ZNAME"]) else { return [] }
        var contacts: [Contact] = []
        database.forEachRow("SELECT ZADDRESS, ZCHAINID, ZNAME FROM ZCDCONTACT") { row in
            guard let address = row.text(0), let chain = row.text(1), let name = row.text(2) else { return }
            contacts.append(Contact(name: name, address: address, chainId: chain))
        }
        return contacts
    }

    private static func readTonConnectSessions(_ database: RetainedSQLiteReader) -> [LegacyTonConnectSession] {
        let columns = database.columns(of: "ZCDTONCONNECTEDAPP")
        let required = ["ZIDENTIFIER", "ZWALLETID", "ZCLIENTID", "ZAPPURL", "ZPUBLICKEY", "ZPRIVATEKEY"]
        guard columns.isSuperset(of: required) else { return [] }
        let optional = ["ZNAME", "ZICONURL", "ZCONNECTIONTYPE"].map { columns.contains($0) ? $0 : "NULL" }
        let query = "SELECT " + (required + optional).joined(separator: ", ") + " FROM ZCDTONCONNECTEDAPP"
        var sessions: [LegacyTonConnectSession] = []
        database.forEachRow(query) { row in
            let values: [String: Any?] = [
                "identifier": row.text(0),
                "walletId": row.text(1),
                "clientId": row.text(2),
                "appUrl": row.url(3),
                "publicKey": row.data(4),
                "privateKey": row.data(5),
                "name": row.text(6),
                "iconUrl": row.url(7),
                "connectionType": row.text(8)
            ]
            // An unreadable or future session is left in the archive only.
            if let session = try? LegacyTonConnectStore.session(reading: { values[$0] ?? nil }).validated() {
                sessions.append(session)
            }
        }
        return sessions
    }

    private static func readNodePreferences(_ database: RetainedSQLiteReader) -> [RetainedChainNodePreferences] {
        let nodeColumns = database.columns(of: "ZCDCHAINNODE")
        let chainColumns = database.columns(of: "ZCDCHAIN")
        guard nodeColumns.isSuperset(of: ["Z_PK", "ZURL", "ZNAME"]),
              chainColumns.isSuperset(of: ["Z_PK", "ZCHAINID"]) else { return [] }
        let apiColumns = ["ZAPIQUERYNAME", "ZAPIKEYNAME"].map { nodeColumns.contains($0) ? "n." + $0 : "NULL" }
        let nodeFields = (["c.ZCHAINID", "n.ZURL", "n.ZNAME"] + apiColumns).joined(separator: ", ")
        var customNodes: [String: [ChainNodeModel]] = [:]
        var selectedNodes: [String: ChainNodeModel] = [:]
        if let column = customNodesColumn(in: nodeColumns, database: database) {
            let query = "SELECT \(nodeFields) FROM ZCDCHAINNODE n JOIN ZCDCHAIN c ON c.Z_PK = n.\(column)"
            database.forEachRow(query + " ORDER BY c.ZCHAINID, n.ZURL") { row in
                guard let chainId = row.text(0), let node = row.node(at: 1) else { return }
                customNodes[chainId, default: []].append(node)
            }
        }
        if chainColumns.contains("ZSELECTEDNODE") {
            database.forEachRow(
                "SELECT \(nodeFields) FROM ZCDCHAIN c JOIN ZCDCHAINNODE n ON n.Z_PK = c.ZSELECTEDNODE"
            ) { row in
                guard let chainId = row.text(0), let node = row.node(at: 1) else { return }
                selectedNodes[chainId] = node
            }
        }
        return Set(customNodes.keys).union(selectedNodes.keys).sorted().map { chainId in
            RetainedChainNodePreferences(
                chainId: chainId,
                customNodes: customNodes[chainId] ?? [],
                selectedNode: selectedNodes[chainId]
            )
        }
    }

    /// `CDChain.customNodes` has no inverse, so Core Data keeps it as a hidden
    /// foreign key named after the chain entity's number, `Z<n>CUSTOMNODES`.
    private static func customNodesColumn(in columns: Set<String>, database: RetainedSQLiteReader) -> String? {
        let suffix = "CUSTOMNODES"
        let candidates = columns.filter { column in
            column.hasPrefix("Z") && column.hasSuffix(suffix) &&
                Int(column.dropFirst().dropLast(suffix.count)) != nil
        }
        if candidates.count == 1 {
            return candidates.first
        }
        var chainEntityNumber: String?
        database.forEachRow("SELECT Z_ENT FROM Z_PRIMARYKEY WHERE Z_NAME = 'CDChain'") { row in
            chainEntityNumber = row.text(0)
        }
        return chainEntityNumber.map { "Z" + $0 + suffix }.flatMap { candidates.contains($0) ? $0 : nil }
    }
}

/// A read-only SQLite connection to a private copy of a retained store.
final class RetainedSQLiteReader {
    struct Row {
        let statement: OpaquePointer

        func text(_ index: Int32) -> String? {
            guard sqlite3_column_type(statement, index) != SQLITE_NULL,
                  sqlite3_column_bytes(statement, index) <= RetainedSubstrateContactSalvage.valueByteLimit,
                  let text = sqlite3_column_text(statement, index) else { return nil }
            return String(cString: text)
        }

        func url(_ index: Int32) -> URL? {
            text(index).flatMap { URL(string: $0) }
        }

        func data(_ index: Int32) -> Data? {
            let count = Int(sqlite3_column_bytes(statement, index))
            guard sqlite3_column_type(statement, index) == SQLITE_BLOB,
                  count <= RetainedSubstrateContactSalvage.valueByteLimit,
                  let bytes = sqlite3_column_blob(statement, index) else { return nil }
            return Data(bytes: bytes, count: count)
        }

        /// URL, name, API query name and API key name from `index` on.
        func node(at index: Int32) -> ChainNodeModel? {
            guard let url = url(index), let name = text(index + 1) else { return nil }
            let apikey = text(index + 2).flatMap { queryName in
                text(index + 3).map { ChainNodeModel.ApiKey(queryName: queryName, keyName: $0) }
            }
            return ChainNodeModel(url: url, name: name, apikey: apikey)
        }
    }

    private let database: OpaquePointer

    init?(path: String) {
        var database: OpaquePointer?
        guard sqlite3_open_v2(path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let database else {
            sqlite3_close(database)
            return nil
        }
        self.database = database
    }

    deinit {
        sqlite3_close(database)
    }

    /// The table's columns; empty when the table does not exist.
    func columns(of table: String) -> Set<String> {
        var columns: Set<String> = []
        forEachRow("PRAGMA table_info(\(table))") { row in
            if let name = row.text(1) {
                columns.insert(name)
            }
        }
        return columns
    }

    func forEachRow(_ sql: String, _ body: (Row) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            return
        }
        defer { sqlite3_finalize(statement) }
        var examinedRows = 0
        while examinedRows < RetainedSubstrateContactSalvage.rowLimit, sqlite3_step(statement) == SQLITE_ROW {
            examinedRows += 1
            body(Row(statement: statement))
        }
    }
}

/// Archive directory names whose parts were carried into the current store.
/// An archive is read at most once per part, so a contact, session or node
/// the user removes afterwards does not come back on the next launch.
struct RetainedSubstrateSalvageLedger: Codable, Equatable {
    enum Part: String, Codable, CaseIterable {
        case contacts
        case tonConnectSessions
        case nodePreferences
    }

    var version = 1
    var carried: [String: Set<Part>] = [:]
}

/// Node preferences captured from archives, waiting for chain rows. Newest
/// archive first. Never holds a TON Connect session or any other key.
struct RetainedNodePreferencesPending: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let archive: String
        let preferences: RetainedChainNodePreferences
    }

    var version = 1
    var entries: [Entry] = []
}

/// Small JSON files beside the Substrate store, outside the retained
/// archives, which are never written to.
struct RetainedSubstrateSalvageFiles {
    static let production = RetainedSubstrateSalvageFiles(
        directory: SubstrateStorageParams.storageDirectoryURL
            .appendingPathComponent("RetainedSubstrateSalvage", isDirectory: true)
    )

    let directory: URL
    var fileManager: FileManager = .default

    var ledgerURL: URL { directory.appendingPathComponent("carried-archives.json") }
    var pendingNodesURL: URL { directory.appendingPathComponent("pending-node-preferences.json") }

    func loadLedger() -> RetainedSubstrateSalvageLedger {
        // An unreadable ledger only means archives are offered once more.
        load(RetainedSubstrateSalvageLedger.self, from: ledgerURL) ?? RetainedSubstrateSalvageLedger()
    }

    func save(_ ledger: RetainedSubstrateSalvageLedger) -> Bool {
        save(ledger, to: ledgerURL)
    }

    func loadPendingNodes() -> RetainedNodePreferencesPending {
        load(RetainedNodePreferencesPending.self, from: pendingNodesURL) ?? RetainedNodePreferencesPending()
    }

    func save(_ pending: RetainedNodePreferencesPending) -> Bool {
        guard !pending.entries.isEmpty else {
            guard fileManager.fileExists(atPath: pendingNodesURL.path) else { return true }
            return (try? fileManager.removeItem(at: pendingNodesURL)) != nil
        }
        return save(pending, to: pendingNodesURL)
    }

    private func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) -> Bool {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(
                to: url,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            return true
        } catch {
            return false
        }
    }
}

/// Carries what each set-aside Substrate store held into the current store,
/// once per archive and part: contacts and TON Connect sessions now, node
/// preferences into a pending file that the first chain sync applies.
final class RetainedSubstrateStoreSalvager {
    private let archiveURLs: () throws -> [URL]
    private let files: RetainedSubstrateSalvageFiles
    private let contactRepository: () -> AnyDataProviderRepository<Contact>
    private let tonConnectStore: () -> RetainedTonConnectSessionStoring
    private let fileManager: FileManager
    private let sessionTimeout: TimeInterval

    init(
        archiveURLs: @escaping () throws -> [URL],
        files: RetainedSubstrateSalvageFiles,
        contactRepository: @escaping () -> AnyDataProviderRepository<Contact>,
        tonConnectStore: @escaping () -> RetainedTonConnectSessionStoring,
        fileManager: FileManager = .default,
        sessionTimeout: TimeInterval = 30
    ) {
        self.archiveURLs = archiveURLs
        self.files = files
        self.contactRepository = contactRepository
        self.tonConnectStore = tonConnectStore
        self.fileManager = fileManager
        self.sessionTimeout = sessionTimeout
    }

    /// The repository the Contacts screen reads, keyed by address.
    static func contactRepository(in facade: StorageFacadeProtocol) -> AnyDataProviderRepository<Contact> {
        let mapper: CodableCoreDataMapper<Contact, SSFAssetManagmentStorage.CDContact> =
            CodableCoreDataMapper(entityIdentifierFieldName: "address")
        let repository: CoreDataRepository<Contact, SSFAssetManagmentStorage.CDContact> = facade.createRepository(
            filter: nil,
            sortDescriptors: [],
            mapper: AnyCoreDataMapper(mapper)
        )
        return AnyDataProviderRepository(repository)
    }

    /// Returns true when node preferences were added to the pending file.
    @discardableResult
    func salvage() -> Bool {
        guard let archives = try? archiveURLs(), !archives.isEmpty else { return false }
        var ledger = files.loadLedger()
        let ledgerBefore = ledger
        var capturedNodes: [RetainedNodePreferencesPending.Entry] = []
        var nodeArchives: [String] = []

        // Newest archive first: its contact wins an address, its node choice a chain.
        for archive in archives {
            let name = archive.lastPathComponent
            let carried = ledger.carried[name] ?? []
            guard !carried.isSuperset(of: RetainedSubstrateSalvageLedger.Part.allCases),
                  let contents = RetainedSubstrateContactSalvage.contents(
                      from: archive.appendingPathComponent(SubstrateStorageParams.databaseName),
                      fileManager: fileManager
                  ) else { continue }
            if !carried.contains(.contacts), restore(contents.contacts) {
                ledger.carried[name, default: []].insert(.contacts)
            }
            if !carried.contains(.tonConnectSessions), restore(contents.tonConnectSessions) {
                ledger.carried[name, default: []].insert(.tonConnectSessions)
            }
            if !carried.contains(.nodePreferences) {
                nodeArchives.append(name)
                capturedNodes += contents.nodePreferences.map {
                    RetainedNodePreferencesPending.Entry(archive: name, preferences: $0)
                }
            }
        }

        var capturedAny = false
        if !nodeArchives.isEmpty {
            var pending = files.loadPendingNodes()
            pending.entries = capturedNodes + pending.entries.filter { !nodeArchives.contains($0.archive) }
            if capturedNodes.isEmpty || files.save(pending) {
                nodeArchives.forEach { ledger.carried[$0, default: []].insert(.nodePreferences) }
                capturedAny = !capturedNodes.isEmpty
            }
        }

        if ledger != ledgerBefore, !files.save(ledger) {
            Logger.shared.warning("Retained Substrate salvage ledger was not saved; archives are offered again")
        }
        return capturedAny
    }

    private func restore(_ contacts: [Contact]) -> Bool {
        guard !contacts.isEmpty else { return true }
        let repository = contactRepository()
        let operations = OperationQueue()
        let read = repository.fetchAllOperation(with: RepositoryFetchOptions())
        operations.addOperations([read], waitUntilFinished: true)
        guard let existing = try? read.extractNoCancellableResultData() else { return false }
        let additions = RetainedSubstrateContactSalvage.missing(contacts, from: existing)
        guard !additions.isEmpty else { return true }
        let save = repository.saveOperation({ additions }, { [] })
        operations.addOperations([save], waitUntilFinished: true)
        return (try? save.extractNoCancellableResultData()) != nil
    }

    private func restore(_ sessions: [LegacyTonConnectSession]) -> Bool {
        guard !sessions.isEmpty else { return true }
        let store = tonConnectStore()
        return waitFor {
            guard let current = try? await store.sessions() else { return false }
            let known = Set(current.map(\.identifier))
            var allSaved = true
            for session in sessions where !known.contains(session.identifier) {
                do {
                    try await store.restoreRetained(session)
                } catch LegacyTonConnectError.invalidSession {
                    // A current row under the same identifier wins.
                    continue
                } catch {
                    allSaved = false
                }
            }
            return allSaved
        }
    }

    private func waitFor(_ work: @escaping () async -> Bool) -> Bool {
        final class Outcome: @unchecked Sendable {
            var value = false
        }
        let outcome = Outcome()
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached(priority: .utility) {
            outcome.value = await work()
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + sessionTimeout) == .success else { return false }
        return outcome.value
    }
}

/// Applies captured node preferences once chain rows exist, with the same
/// model calls `AddCustomNodeInteractor` and `NodeSelectionInteractor` use.
/// `ChainSyncService` keeps local nodes on later syncs.
final class RetainedNodePreferenceApplier: EventVisitorProtocol {
    private let files: RetainedSubstrateSalvageFiles
    private let chainRepository: () -> AnyDataProviderRepository<ChainModel>
    private let nodeRepository: () -> AnyDataProviderRepository<ChainNodeModel>
    private let eventCenter: EventCenterProtocol
    private let queue: OperationQueue
    private let isStoreTemporary: () -> Bool
    /// Touched only on `queue`.
    private var chainSyncCompleted = false

    init(
        files: RetainedSubstrateSalvageFiles,
        chainRepository: @escaping () -> AnyDataProviderRepository<ChainModel>,
        nodeRepository: @escaping () -> AnyDataProviderRepository<ChainNodeModel>,
        eventCenter: EventCenterProtocol,
        queue: OperationQueue,
        isStoreTemporary: @escaping () -> Bool = { SubstrateStoreStartupFallback.isInMemoryStoreActive }
    ) {
        self.files = files
        self.chainRepository = chainRepository
        self.nodeRepository = nodeRepository
        self.eventCenter = eventCenter
        self.queue = queue
        self.isStoreTemporary = isStoreTemporary
    }

    /// Every stored node, as `AddCustomNodeViewFactory` reads them.
    static func nodeRepository(in facade: StorageFacadeProtocol) -> AnyDataProviderRepository<ChainNodeModel> {
        let repository: CoreDataRepository<ChainNodeModel, SSFAssetManagmentStorage.CDChainNode> =
            facade.createRepository(filter: nil, sortDescriptors: [], mapper: AnyCoreDataMapper(ChainNodeModelMapper()))
        return AnyDataProviderRepository(repository)
    }

    func startObserving() {
        eventCenter.add(observer: self, dispatchIn: nil)
    }

    func processChainSyncDidComplete(event _: ChainSyncDidComplete) {
        queue.addOperation { [weak self] in
            self?.chainSyncCompleted = true
            self?.applyPending()
        }
    }

    /// Call on `queue` after new preferences were captured.
    func applyIfChainsSynced() {
        if chainSyncCompleted {
            applyPending()
        }
    }

    /// Call on `queue` once a chain sync has completed. A chain the synced
    /// list lacks is retired; its preferences stay only in the archive.
    func applyPending() {
        // An in-memory launch would apply them to a store that is thrown away.
        guard !isStoreTemporary() else { return }
        let pending = files.loadPendingNodes()
        guard !pending.entries.isEmpty else { return }

        let chains = chainRepository()
        let operations = OperationQueue()
        let readChains = chains.fetchAllOperation(with: RepositoryFetchOptions())
        let readNodes = nodeRepository().fetchAllOperation(with: RepositoryFetchOptions())
        operations.addOperations([readChains, readNodes], waitUntilFinished: true)
        guard let storedChains = try? readChains.extractNoCancellableResultData(),
              let storedNodes = try? readNodes.extractNoCancellableResultData() else { return }

        let updated = Self.applying(
            pending.entries.map(\.preferences),
            to: storedChains,
            knownNodeURLs: Set(storedNodes.map(\.url))
        )
        if !updated.isEmpty {
            let save = chains.saveOperation({ updated }, { [] })
            operations.addOperations([save], waitUntilFinished: true)
            guard (try? save.extractNoCancellableResultData()) != nil else { return }
            eventCenter.notify(with: ChainsUpdatedEvent(updatedChains: updated))
        }
        if !files.save(RetainedNodePreferencesPending()) {
            Logger.shared.warning("Applied retained node preferences could not be cleared")
        }
    }

    /// The chains that change. Earlier preferences come from newer archives.
    /// A node URL the store already holds is never added again (URLs are
    /// unique across chains, as `AddCustomNodeInteractor` enforces), and a
    /// node must fit the chain's runtime, as `ChainSyncService` requires.
    static func applying(
        _ preferences: [RetainedChainNodePreferences],
        to chains: [ChainModel],
        knownNodeURLs: Set<URL>
    ) -> [ChainModel] {
        var chainsById = chains.reduce(into: [ChainModel.Id: ChainModel]()) { $0[$1.chainId] = $1 }
        var knownURLs = knownNodeURLs
        var decidedSelection: Set<ChainModel.Id> = []
        var changed: [ChainModel.Id] = []

        for preference in preferences {
            guard var chain = chainsById[preference.chainId] else { continue }
            let original = chain
            let usable = { (node: ChainNodeModel) in
                ChainModelMapper.isUsableNodeURL(node.url) &&
                    !node.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    ChainModelMapper.isNodeCompatibleWithRuntime(node, for: original)
            }

            // `ChainModel ==` ignores custom nodes, so changes are tracked here.
            var modified = false
            var customNodes = Array(chain.customNodes ?? [])
            for node in preference.customNodes where usable(node) && knownURLs.insert(node.url).inserted {
                customNodes.append(node)
                modified = true
            }
            if modified {
                chain = chain.replacingCustomNodes(customNodes)
            }

            // The newest archive decides; a selection made since is kept.
            let available = Array(chain.nodes) + Array(chain.customNodes ?? [])
            if decidedSelection.insert(chain.chainId).inserted,
               chain.selectedNode == nil,
               let selected = preference.selectedNode,
               usable(selected),
               let node = available.first(where: { $0.url == selected.url }) {
                chain = chain.replacingSelectedNode(node)
                modified = true
            }

            if modified {
                chainsById[chain.chainId] = chain
                if !changed.contains(chain.chainId) {
                    changed.append(chain.chainId)
                }
            }
        }
        return changed.compactMap { chainsById[$0] }
    }
}

/// Production wiring. Salvage and apply share one serial queue, so the
/// pending file and the ledger are never written concurrently, and a scene
/// that connects again finds the ledger the first one wrote.
final class RetainedSubstrateSalvageCoordinator {
    static let shared = RetainedSubstrateSalvageCoordinator()

    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()

    private let lock = NSLock()
    private var applier: RetainedNodePreferenceApplier?

    func start() {
        let applier = startApplierIfNeeded()
        queue.addOperation {
            guard !SubstrateStoreStartupFallback.isInMemoryStoreActive else { return }
            let salvager = RetainedSubstrateStoreSalvager(
                archiveURLs: {
                    try RetainedStoreSetAside(
                        storeURL: SubstrateStorageParams.storageURL,
                        rootName: RetainedStoreSetAside.substrateRootName,
                        fileManager: .default
                    ).retainedArchiveURLs()
                },
                files: .production,
                contactRepository: {
                    RetainedSubstrateStoreSalvager.contactRepository(in: SubstrateDataStorageFacade.shared)
                },
                tonConnectStore: { LegacyTonConnectStore() }
            )
            if salvager.salvage() {
                applier.applyIfChainsSynced()
            }
        }
    }

    private func startApplierIfNeeded() -> RetainedNodePreferenceApplier {
        lock.lock()
        defer { lock.unlock() }
        if let applier {
            return applier
        }
        let applier = RetainedNodePreferenceApplier(
            files: .production,
            chainRepository: { AnyDataProviderRepository(ChainRepositoryFactory().createRepository()) },
            nodeRepository: { RetainedNodePreferenceApplier.nodeRepository(in: SubstrateDataStorageFacade.shared) },
            eventCenter: EventCenter.shared,
            queue: queue
        )
        applier.startObserving()
        self.applier = applier
        return applier
    }
}

final class RetainedContactStartupRecovery: Migrating {
    func migrate() throws {
        RetainedSubstrateContactSalvage.salvageFromRetainedStores()
    }
}
