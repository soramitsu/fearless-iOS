import CoreData
@testable import fearless
import RobinHood
import SSFModels
import TweetNacl
import XCTest

final class RetainedSubstrateContactSalvageTests: XCTestCase {
    func testContactsFromEveryShippedHistoricalModelAreReadWithoutChangingRetainedBytes() throws {
        var tested = 0
        for entry in try UpgradeFixtureLoader.historicalStoreModels().filter({ $0.store == .substrate }) {
            let model = try UpgradeFixtureLoader.fixtureModel(for: entry)
            guard let entity = model.entitiesByName["CDContact"],
                  Set(["address", "chainId", "name"]).isSubset(of: Set(entity.attributesByName.keys)) else { continue }
            // NSManagedObject avoids invoking today's custom class against a
            // historical model; all schema definitions are verbatim shipped blobs.
            for entity in model.entities {
                entity.managedObjectClassName = "NSManagedObject"
            }
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("RetainedContactTests-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let storeURL = root.appendingPathComponent(SubstrateStorageParams.databaseName)
            let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
            let store = try coordinator.addPersistentStore(
                ofType: NSSQLiteStoreType,
                configurationName: nil,
                at: storeURL,
                options: [NSSQLitePragmasOption: ["journal_mode": "DELETE"]]
            )
            let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
            context.persistentStoreCoordinator = coordinator
            let object = NSEntityDescription.insertNewObject(forEntityName: "CDContact", into: context)
            object.setValue("historical-recipient", forKey: "address")
            object.setValue("historical-chain", forKey: "chainId")
            object.setValue("Original contact", forKey: "name")
            try context.save()
            try coordinator.remove(store)
            let original = try Data(contentsOf: storeURL)
            XCTAssertEqual(
                RetainedSubstrateContactSalvage.contacts(from: storeURL),
                [Contact(name: "Original contact", address: "historical-recipient", chainId: "historical-chain")],
                entry.digest
            )
            XCTAssertEqual(try Data(contentsOf: storeURL), original, entry.digest)
            tested += 1
        }
        XCTAssertGreaterThan(tested, 0)
    }

    func testDedupeNeverOverwritesCurrentContactOrDuplicatesArchivedAddress() {
        let current = Contact(name: "Current", address: "same", chainId: "new-chain")
        let old = Contact(name: "Old", address: "same", chainId: "old-chain")
        let missing = Contact(name: "Missing", address: "new", chainId: "old-chain")
        XCTAssertEqual(RetainedSubstrateContactSalvage.missing([old, missing, missing], from: [current]), [missing])
    }

    func testMissingStoreOrContactTableIsANoOp() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertTrue(RetainedSubstrateContactSalvage.contacts(from: url).isEmpty)
        XCTAssertNil(RetainedSubstrateContactSalvage.contents(from: url))
        try Data("unreadable historical store".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(RetainedSubstrateContactSalvage.contacts(from: url).isEmpty)
    }

    /// Sessions exist from development model 3d1e762d on; `name` and
    /// `iconUrl` from 2275e388, `connectionType` from 4.0.4 (e3ac0637).
    func testTonConnectSessionsFromEveryShippedHistoricalModelAreReadWithoutChangingRetainedBytes() throws {
        let sessions = try RetainedStoreFixture.sessions()
        var tested: [String] = []
        var withoutConnectionType = 0
        var withoutName = 0
        for (entry, model) in try RetainedStoreFixture.historicalModels() {
            guard let entity = model.entitiesByName["CDTonConnectedApp"] else { continue }
            let hasName = entity.attributesByName["name"] != nil
            let hasIcon = entity.attributesByName["iconUrl"] != nil
            withoutConnectionType += entity.attributesByName["connectionType"] == nil ? 1 : 0
            withoutName += hasName ? 0 : 1

            let root = try RetainedStoreFixture.temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let storeURL = root.appendingPathComponent(SubstrateStorageParams.databaseName)
            try RetainedStoreFixture.writeStore(at: storeURL, model: model) { context in
                // Typed HTTP session, then a JS session whose type is inferred.
                try RetainedStoreFixture.insert(sessions.http, typed: true, into: context)
                try RetainedStoreFixture.insert(sessions.javaScript, typed: false, into: context)
                // A row whose key pair does not match stays in the archive only.
                try RetainedStoreFixture.insert(sessions.mismatchedKeys, typed: true, into: context)
            }
            let original = try Data(contentsOf: storeURL)

            let expected = [sessions.http, sessions.javaScript].map { session in
                LegacyTonConnectSession(
                    identifier: session.identifier, walletId: session.walletId, clientId: session.clientId,
                    appUrl: session.appUrl,
                    name: hasName ? session.name : (session.appUrl.host ?? ""),
                    iconUrl: hasIcon ? session.iconUrl : nil,
                    publicKey: session.publicKey, privateKey: session.privateKey,
                    connectionType: session.connectionType
                )
            }
            let read = try XCTUnwrap(RetainedSubstrateContactSalvage.contents(from: storeURL), entry.digest)
            XCTAssertEqual(read.tonConnectSessions.sorted { $0.identifier < $1.identifier }, expected, entry.digest)
            XCTAssertEqual(try Data(contentsOf: storeURL), original, entry.digest)
            tested.append(entry.digest)
        }
        XCTAssertTrue(tested.contains("5ccccb113b6743f5"), "4.0.5/4.1.0 model covered")
        XCTAssertGreaterThan(withoutConnectionType, 0, "a model without connectionType covered (186efaed)")
        XCTAssertGreaterThan(withoutName, 0, "a model without name covered (early development)")
    }

    /// Custom and selected nodes exist from 2.0.4 on. The custom-node link
    /// is a hidden `Z<n>CUSTOMNODES` column; earlier models hold neither.
    func testNodePreferencesFromEveryShippedHistoricalModelAreReadWithoutChangingRetainedBytes() throws {
        var withNodes: [String] = []
        var withoutNodes: [String] = []
        for (entry, model) in try RetainedStoreFixture.historicalModels() {
            guard let chainEntity = model.entitiesByName["CDChain"],
                  let nodeEntity = model.entitiesByName["CDChainNode"] else { continue }
            let hasCustom = chainEntity.relationshipsByName["customNodes"] != nil
            let hasSelected = chainEntity.relationshipsByName["selectedNode"] != nil
            let hasApiKey = Set(["apiQueryName", "apiKeyName"]).isSubset(of: Set(nodeEntity.attributesByName.keys))

            let root = try RetainedStoreFixture.temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let storeURL = root.appendingPathComponent(SubstrateStorageParams.databaseName)
            try RetainedStoreFixture.writeStore(at: storeURL, model: model) { context in
                try RetainedStoreFixture.insertNodeFixture(into: context)
            }
            let original = try Data(contentsOf: storeURL)

            let fixture = try RetainedStoreFixture.NodeFixture(apiKey: hasApiKey)
            var expected: [RetainedChainNodePreferences] = []
            if hasCustom || hasSelected {
                expected = [
                    RetainedChainNodePreferences(
                        chainId: "historical-chain",
                        customNodes: hasCustom ? [fixture.custom] : [],
                        selectedNode: hasSelected ? fixture.second : nil
                    ),
                    RetainedChainNodePreferences(
                        chainId: "other-chain",
                        customNodes: hasCustom ? [fixture.picked] : [],
                        selectedNode: hasSelected && hasCustom ? fixture.picked : nil
                    )
                ].filter { !$0.customNodes.isEmpty || $0.selectedNode != nil }
                withNodes.append(entry.digest)
            } else {
                withoutNodes.append(entry.digest)
            }

            let read = try XCTUnwrap(RetainedSubstrateContactSalvage.contents(from: storeURL), entry.digest)
            XCTAssertEqual(read.nodePreferences, expected, entry.digest)
            XCTAssertEqual(try Data(contentsOf: storeURL), original, entry.digest)
        }
        XCTAssertTrue(withNodes.contains("5cffa3d6ae6c920b"), "2.0.4 covered")
        XCTAssertTrue(withNodes.contains("5ccccb113b6743f5"), "4.0.5/4.1.0 covered")
        XCTAssertTrue(withoutNodes.contains("6ca82510c9ee52ee"), "2.0.0 has nodes but no user choice")
    }
}

final class RetainedSubstrateStoreSalvagerTests: XCTestCase {
    func testEachArchiveIsCarriedOnceSoRemovedContactsAndSessionsStayRemoved() async throws {
        let fixture = try SalvageFixture()
        defer { fixture.cleanUp() }
        let original = try Data(contentsOf: fixture.archiveStoreURL)

        let captured = await fixture.run(fixture.salvager())
        XCTAssertTrue(captured)
        let contacts = try await fixture.contacts()
        let sessions = try await fixture.tonStore.sessions()
        XCTAssertEqual(contacts, [fixture.contact])
        XCTAssertEqual(sessions, [fixture.session])
        let reconnect = try await fixture.tonStore.sessionsToReconnect()
        XCTAssertEqual(reconnect, [fixture.session], "Recovered plaintext session keys require a reconnect offer")
        XCTAssertEqual(
            fixture.files.loadPendingNodes().entries,
            fixture.expectedNodePreferences.map {
                RetainedNodePreferencesPending.Entry(archive: fixture.archiveName, preferences: $0)
            }
        )
        XCTAssertEqual(
            fixture.files.loadLedger().carried[fixture.archiveName],
            Set(RetainedSubstrateSalvageLedger.Part.allCases)
        )
        try fixture.assertNoSessionKey(in: fixture.files.pendingNodesURL)
        try fixture.assertNoSessionKey(in: fixture.files.ledgerURL)

        // The user deletes the contact and disconnects the dApp; the first
        // chain sync applies the node preferences meanwhile.
        try await fixture.removeContacts()
        try await fixture.tonStore.remove(fixture.session)
        XCTAssertTrue(fixture.files.save(RetainedNodePreferencesPending()))

        let capturedAgain = await fixture.run(fixture.salvager())
        XCTAssertFalse(capturedAgain)
        let contactsAfter = try await fixture.contacts()
        let sessionsAfter = try await fixture.tonStore.sessions()
        XCTAssertEqual(contactsAfter, [], "a contact deleted after the salvage stays deleted")
        XCTAssertEqual(sessionsAfter, [], "a disconnected dApp stays disconnected")
        XCTAssertTrue(fixture.files.loadPendingNodes().entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.archiveStoreURL), original)
    }

    func testAPartThatCouldNotBeSavedIsRetriedWithoutRepeatingTheOthers() async throws {
        let fixture = try SalvageFixture()
        defer { fixture.cleanUp() }
        let failing = FailingSessionStore()

        let captured = await fixture.run(fixture.salvager(tonConnectStore: failing))
        XCTAssertTrue(captured)
        XCTAssertEqual(failing.saveAttempts, 1)
        XCTAssertEqual(
            fixture.files.loadLedger().carried[fixture.archiveName],
            Set<RetainedSubstrateSalvageLedger.Part>([.contacts, .nodePreferences])
        )

        try await fixture.removeContacts()
        XCTAssertTrue(fixture.files.save(RetainedNodePreferencesPending()))
        _ = await fixture.run(fixture.salvager())

        let sessions = try await fixture.tonStore.sessions()
        let contacts = try await fixture.contacts()
        XCTAssertEqual(sessions, [fixture.session])
        XCTAssertEqual(contacts, [], "contacts are not carried twice")
        XCTAssertTrue(fixture.files.loadPendingNodes().entries.isEmpty, "nodes are not captured twice")
        XCTAssertEqual(
            fixture.files.loadLedger().carried[fixture.archiveName],
            Set(RetainedSubstrateSalvageLedger.Part.allCases)
        )
    }
}

final class RetainedNodePreferenceApplierTests: XCTestCase {
    func testPreferencesWaitForTheFirstChainSyncThenApplyOnce() async throws {
        let fixture = try ApplierFixture()
        defer { fixture.cleanUp() }
        let pending = RetainedNodePreferencesPending(entries: [
            .init(archive: "newest", preferences: RetainedChainNodePreferences(
                chainId: fixture.chain.chainId,
                customNodes: [fixture.restored],
                selectedNode: fixture.restored
            )),
            .init(archive: "retired", preferences: RetainedChainNodePreferences(
                chainId: "retired-chain",
                customNodes: [ApplierFixture.node("wss://retired.example.org", "Retired")],
                selectedNode: nil
            ))
        ])
        XCTAssertTrue(fixture.files.save(pending))
        let applier = fixture.applier()

        // Before a chain sync the chain row may not exist yet: wait.
        fixture.onQueue { applier.applyIfChainsSynced() }
        let beforeSync = try await fixture.storedChain()
        XCTAssertNil(beforeSync.customNodes)
        XCTAssertEqual(fixture.files.loadPendingNodes(), pending)

        applier.processChainSyncDidComplete(event: ChainSyncDidComplete(newOrUpdatedChains: [], removedChains: []))
        fixture.onQueue {}

        let stored = try await fixture.storedChain()
        XCTAssertEqual(stored.customNodes, Set([fixture.restored]))
        XCTAssertEqual(stored.selectedNode, fixture.restored)
        XCTAssertEqual(fixture.eventCenter.updatedChains.map(\.chainId), [fixture.chain.chainId])
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.files.pendingNodesURL.path))

        // Later syncs find nothing to apply and keep later user changes.
        applier.processChainSyncDidComplete(event: ChainSyncDidComplete(newOrUpdatedChains: [], removedChains: []))
        fixture.onQueue {}
        XCTAssertEqual(fixture.eventCenter.updatedChains.count, 1)
    }

    func testAnInMemoryLaunchLeavesPreferencesForTheNextLaunchToApply() async throws {
        let fixture = try ApplierFixture()
        defer { fixture.cleanUp() }
        let pending = RetainedNodePreferencesPending(entries: [
            .init(archive: "newest", preferences: RetainedChainNodePreferences(
                chainId: fixture.chain.chainId,
                customNodes: [fixture.restored],
                selectedNode: nil
            ))
        ])
        XCTAssertTrue(fixture.files.save(pending))
        let sync = ChainSyncDidComplete(newOrUpdatedChains: [], removedChains: [])

        // This launch runs on a throwaway in-memory store.
        let inMemoryLaunch = fixture.applier(isStoreTemporary: true)
        inMemoryLaunch.processChainSyncDidComplete(event: sync)
        fixture.onQueue {}
        let untouched = try await fixture.storedChain()
        XCTAssertNil(untouched.customNodes)
        XCTAssertEqual(fixture.files.loadPendingNodes(), pending)
        XCTAssertTrue(fixture.eventCenter.updatedChains.isEmpty)

        // The next launch opens the real store and applies them.
        let nextLaunch = fixture.applier()
        nextLaunch.processChainSyncDidComplete(event: sync)
        fixture.onQueue {}
        let applied = try await fixture.storedChain()
        XCTAssertEqual(applied.customNodes, Set([fixture.restored]))
        XCTAssertNil(applied.selectedNode)
        XCTAssertTrue(fixture.files.loadPendingNodes().entries.isEmpty)
    }

    func testApplyingAddsOnlyNewRuntimeCompatibleNodesAndKeepsTheNewestSelection() {
        let first = ApplierFixture.node("wss://first.example.org", "First")
        let second = ApplierFixture.node("wss://second.example.org", "Second")
        let mine = ApplierFixture.node("wss://mine.example.org", "Mine")
        let older = ApplierFixture.node("wss://older.example.org", "Older")
        let chain = ApplierFixture.chain("chain-a", nodes: [first, second])
        let picked = ApplierFixture.chain("chain-b", nodes: [ApplierFixture.node("wss://b.example.org", "B")])
            .replacingSelectedNode(ApplierFixture.node("wss://b.example.org", "B"))
        let otherChainsNode = ApplierFixture.node("wss://elsewhere.example.org", "Elsewhere")

        let updated = RetainedNodePreferenceApplier.applying(
            [
                RetainedChainNodePreferences(
                    chainId: "chain-a",
                    customNodes: [
                        mine,
                        ApplierFixture.node("https://rpc.example.org", "Wrong runtime"),
                        ApplierFixture.node("wss://unnamed.example.org", "  "),
                        otherChainsNode,
                        second
                    ],
                    selectedNode: mine
                ),
                // An older archive adds its nodes, but the newest decides the selection.
                RetainedChainNodePreferences(chainId: "chain-a", customNodes: [older], selectedNode: second),
                // A selection the user made since is kept.
                RetainedChainNodePreferences(chainId: "chain-b", customNodes: [], selectedNode: first),
                RetainedChainNodePreferences(chainId: "missing", customNodes: [mine], selectedNode: mine)
            ],
            to: [chain, picked],
            knownNodeURLs: Set([first, second, otherChainsNode].map(\.url))
        )

        XCTAssertEqual(updated.map(\.chainId), ["chain-a"])
        XCTAssertEqual(updated.first?.customNodes, Set([mine, older]))
        XCTAssertEqual(updated.first?.selectedNode, mine)
    }
}

// MARK: - Fixtures

private enum RetainedStoreFixture {
    struct Sessions {
        let http: LegacyTonConnectSession
        let javaScript: LegacyTonConnectSession
        let mismatchedKeys: LegacyTonConnectSession
    }

    struct NodeFixture {
        let first: ChainNodeModel
        let second: ChainNodeModel
        let custom: ChainNodeModel
        let other: ChainNodeModel
        let picked: ChainNodeModel
        let untouched: ChainNodeModel

        init(apiKey: Bool) throws {
            func node(_ url: String, _ name: String, key: ChainNodeModel.ApiKey? = nil) throws -> ChainNodeModel {
                ChainNodeModel(url: try XCTUnwrap(URL(string: url)), name: name, apikey: key)
            }
            first = try node("wss://first.example.org", "First node")
            second = try node("wss://second.example.org", "Second node")
            custom = try node(
                "wss://custom.example.org/ws",
                "My node",
                key: apiKey ? ChainNodeModel.ApiKey(queryName: "apikey", keyName: "MY_NODE_KEY") : nil
            )
            other = try node("wss://other.example.org", "Other default")
            picked = try node("wss://picked.example.org", "Picked custom")
            untouched = try node("wss://untouched.example.org", "Untouched default")
        }
    }

    static func historicalModels() throws -> [(UpgradeFixtureLoader.HistoricalStoreModel, NSManagedObjectModel)] {
        try UpgradeFixtureLoader.historicalStoreModels().filter { $0.store == .substrate }.map { entry in
            let model = try UpgradeFixtureLoader.fixtureModel(for: entry)
            // Verbatim shipped schemas, read without today's classes.
            model.entities.forEach { $0.managedObjectClassName = "NSManagedObject" }
            return (entry, model)
        }
    }

    static func currentModel() throws -> NSManagedObjectModel {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "SubstrateDataModel", withExtension: "momd"))
        let model = try XCTUnwrap(NSManagedObjectModel(contentsOf: url)?.copy() as? NSManagedObjectModel)
        model.entities.forEach { $0.managedObjectClassName = "NSManagedObject" }
        return model
    }

    /// Runs an operation off the cooperative pool and waits for it.
    static func finish(_ operation: Operation) async {
        await Task.detached { waitUntilFinished(operation) }.value
    }

    static func drain(_ queue: OperationQueue, after work: @escaping () -> Void) {
        queue.addOperation(work)
        queue.waitUntilAllOperationsAreFinished()
    }

    private static func waitUntilFinished(_ operation: Operation) {
        OperationQueue().addOperations([operation], waitUntilFinished: true)
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RetainedSalvageTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func sessions() throws -> Sessions {
        let wallet = try NaclBox.keyPair(fromSecretKey: Data(repeating: 7, count: 32))
        let javaScriptWallet = try NaclBox.keyPair(fromSecretKey: Data(repeating: 8, count: 32))
        let peer = try NaclBox.keyPair(fromSecretKey: Data(repeating: 9, count: 32))
        let http = LegacyTonConnectSession(
            identifier: "historical-http", walletId: "historical-wallet",
            clientId: peer.publicKey.map { String(format: "%02x", $0) }.joined(),
            appUrl: try XCTUnwrap(URL(string: "https://dapp.example.org/app")), name: "Historical dApp",
            iconUrl: URL(string: "https://dapp.example.org/icon.png"),
            publicKey: wallet.publicKey, privateKey: wallet.secretKey, connectionType: "http"
        )
        let javaScript = LegacyTonConnectSession(
            identifier: "historical-js", walletId: "historical-wallet",
            clientId: "6F1D9D0E-8F1B-4E9E-9C55-3A0F3C2B1A01",
            appUrl: try XCTUnwrap(URL(string: "https://js.example.org")), name: "JS dApp", iconUrl: nil,
            publicKey: javaScriptWallet.publicKey, privateKey: javaScriptWallet.secretKey, connectionType: "js"
        )
        let mismatched = LegacyTonConnectSession(
            identifier: "historical-mismatched", walletId: "historical-wallet", clientId: http.clientId,
            appUrl: http.appUrl, name: "Broken", iconUrl: nil,
            publicKey: wallet.publicKey, privateKey: Data(repeating: 1, count: 32), connectionType: "http"
        )
        XCTAssertNoThrow(try http.validated())
        XCTAssertNoThrow(try javaScript.validated())
        return Sessions(http: http, javaScript: javaScript, mismatchedKeys: mismatched)
    }

    static func writeStore(
        at url: URL,
        model: NSManagedObjectModel,
        populate: @escaping (NSManagedObjectContext) throws -> Void
    ) throws {
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(
            ofType: NSSQLiteStoreType,
            configurationName: nil,
            at: url,
            options: [NSSQLitePragmasOption: ["journal_mode": "DELETE"]]
        )
        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        var failure: Error?
        context.performAndWait {
            do {
                try populate(context)
                try context.save()
            } catch {
                failure = error
            }
        }
        try coordinator.remove(store)
        if let failure {
            throw failure
        }
    }

    /// Inserts a row with the given values, ignoring keys the shipped model
    /// lacks, and a sample for every other mandatory attribute.
    @discardableResult
    static func insert(_ entityName: String, values: [String: Any], into context: NSManagedObjectContext) throws -> NSManagedObject {
        let model = try XCTUnwrap(context.persistentStoreCoordinator?.managedObjectModel)
        let entity = try XCTUnwrap(model.entitiesByName[entityName], entityName)
        let object = NSManagedObject(entity: entity, insertInto: context)
        for (name, attribute) in entity.attributesByName {
            if let value = values[name] {
                object.setValue(value, forKey: name)
            } else if !attribute.isOptional, attribute.defaultValue == nil {
                object.setValue(sampleValue(for: attribute, entityName: entityName), forKey: name)
            }
        }
        for (name, value) in values where entity.relationshipsByName[name] != nil {
            object.setValue(value, forKey: name)
        }
        return object
    }

    static func insert(_ session: LegacyTonConnectSession, typed: Bool, into context: NSManagedObjectContext) throws {
        var values: [String: Any] = [
            "identifier": session.identifier,
            "walletId": session.walletId,
            "clientId": session.clientId,
            "appUrl": session.appUrl,
            "name": session.name,
            "publicKey": session.publicKey,
            "privateKey": session.privateKey
        ]
        values["iconUrl"] = session.iconUrl
        if typed {
            values["connectionType"] = session.connectionType
        }
        try insert("CDTonConnectedApp", values: values, into: context)
    }

    /// Three chains: one with a custom node and a selected default node, one
    /// whose selected node is its custom node, and one with neither.
    static func insertNodeFixture(into context: NSManagedObjectContext) throws {
        let nodes = try NodeFixture(apiKey: true)
        let chainEntity = try XCTUnwrap(context.persistentStoreCoordinator?.managedObjectModel.entitiesByName["CDChain"])
        let hasCustom = chainEntity.relationshipsByName["customNodes"] != nil
        let hasSelected = chainEntity.relationshipsByName["selectedNode"] != nil
        func node(_ model: ChainNodeModel, chain: NSManagedObject?) throws -> NSManagedObject {
            var values: [String: Any] = ["url": model.url, "name": model.name]
            values["apiQueryName"] = model.apikey?.queryName
            values["apiKeyName"] = model.apikey?.keyName
            values["chain"] = chain
            return try insert("CDChainNode", values: values, into: context)
        }

        let historical = try insert("CDChain", values: ["chainId": "historical-chain", "name": "Historical"], into: context)
        _ = try node(nodes.first, chain: historical)
        let second = try node(nodes.second, chain: historical)
        if hasCustom {
            let custom = try node(nodes.custom, chain: nil)
            historical.mutableSetValue(forKey: "customNodes").add(custom)
        }
        if hasSelected {
            historical.setValue(second, forKey: "selectedNode")
        }

        let other = try insert("CDChain", values: ["chainId": "other-chain", "name": "Other"], into: context)
        _ = try node(nodes.other, chain: other)
        if hasCustom {
            let picked = try node(nodes.picked, chain: nil)
            other.mutableSetValue(forKey: "customNodes").add(picked)
            if hasSelected {
                other.setValue(picked, forKey: "selectedNode")
            }
        }

        let untouched = try insert("CDChain", values: ["chainId": "untouched-chain", "name": "Untouched"], into: context)
        _ = try node(nodes.untouched, chain: untouched)
    }

    private static func sampleValue(for attribute: NSAttributeDescription, entityName: String) -> Any? {
        let seed = "\(entityName).\(attribute.name)"
        switch attribute.attributeType {
        case .stringAttributeType:
            return seed
        case .integer16AttributeType, .integer32AttributeType, .integer64AttributeType:
            return NSNumber(value: 7)
        case .decimalAttributeType:
            return NSDecimalNumber(string: "12.5")
        case .doubleAttributeType, .floatAttributeType:
            return NSNumber(value: 1.25)
        case .booleanAttributeType:
            return NSNumber(value: true)
        case .dateAttributeType:
            return Date(timeIntervalSinceReferenceDate: 720_000_000)
        case .binaryDataAttributeType:
            return Data(seed.utf8)
        case .UUIDAttributeType:
            return UUID(uuidString: "6F1D9D0E-8F1B-4E9E-9C55-3A0F3C2B1A00")
        case .URIAttributeType:
            return URL(string: "https://example.invalid/\(entityName)/\(attribute.name)")
        case .transformableAttributeType:
            return NSArray(array: [seed])
        default:
            return nil
        }
    }
}

/// A retained archive of today's model holding a contact, a TON Connect
/// session and node choices, and an in-memory current store.
private final class SalvageFixture {
    let root: URL
    let archiveName = UUID().uuidString
    let archiveStoreURL: URL
    let files: RetainedSubstrateSalvageFiles
    let facade = SubstrateStorageTestFacade()
    let tonStore: LegacyTonConnectStore
    let contact = Contact(name: "Archived contact", address: "archived-address", chainId: "historical-chain")
    let session: LegacyTonConnectSession
    let expectedNodePreferences: [RetainedChainNodePreferences]

    init() throws {
        root = try RetainedStoreFixture.temporaryDirectory()
        let archive = root.appendingPathComponent(RetainedStoreSetAside.substrateRootName, isDirectory: true)
            .appendingPathComponent(archiveName, isDirectory: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        archiveStoreURL = archive.appendingPathComponent(SubstrateStorageParams.databaseName)
        files = RetainedSubstrateSalvageFiles(directory: root.appendingPathComponent("Salvage", isDirectory: true))
        tonStore = LegacyTonConnectStore(service: facade.databaseService, keys: TonConnectFakeSessionKeys())
        session = try RetainedStoreFixture.sessions().http
        let nodes = try RetainedStoreFixture.NodeFixture(apiKey: true)
        expectedNodePreferences = [
            RetainedChainNodePreferences(chainId: "historical-chain", customNodes: [nodes.custom], selectedNode: nodes.second),
            RetainedChainNodePreferences(chainId: "other-chain", customNodes: [nodes.picked], selectedNode: nodes.picked)
        ]
        let contact = contact
        let session = session
        try RetainedStoreFixture.writeStore(at: archiveStoreURL, model: RetainedStoreFixture.currentModel()) { context in
            try RetainedStoreFixture.insert(
                "CDContact",
                values: ["address": contact.address, "chainId": contact.chainId, "name": contact.name],
                into: context
            )
            try RetainedStoreFixture.insert(session, typed: true, into: context)
            try RetainedStoreFixture.insertNodeFixture(into: context)
        }
    }

    func salvager(tonConnectStore: RetainedTonConnectSessionStoring? = nil) -> RetainedSubstrateStoreSalvager {
        let archiveRoot = archiveStoreURL.deletingLastPathComponent().deletingLastPathComponent()
        let facade = facade
        let store = tonConnectStore ?? tonStore
        return RetainedSubstrateStoreSalvager(
            archiveURLs: {
                try FileManager.default.contentsOfDirectory(at: archiveRoot, includingPropertiesForKeys: nil)
            },
            files: files,
            contactRepository: { RetainedSubstrateStoreSalvager.contactRepository(in: facade) },
            tonConnectStore: { store }
        )
    }

    func run(_ salvager: RetainedSubstrateStoreSalvager) async -> Bool {
        await Task.detached { salvager.salvage() }.value
    }

    func contacts() async throws -> [Contact] {
        let repository = RetainedSubstrateStoreSalvager.contactRepository(in: facade)
        let operation = repository.fetchAllOperation(with: RepositoryFetchOptions())
        await RetainedStoreFixture.finish(operation)
        switch operation.result {
        case let .success(contacts):
            return contacts
        case let .failure(error):
            throw error
        case .none:
            throw BaseOperationError.parentOperationCancelled
        }
    }

    func removeContacts() async throws {
        let repository = RetainedSubstrateStoreSalvager.contactRepository(in: facade)
        let operation = repository.deleteAllOperation()
        await RetainedStoreFixture.finish(operation)
        if case let .failure(error) = operation.result {
            throw error
        }
    }

    func assertNoSessionKey(in url: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        let key = session.privateKey
        XCTAssertNil(data.range(of: key), file: file, line: line)
        XCTAssertFalse(text.contains(key.base64EncodedString()), file: file, line: line)
        XCTAssertFalse(text.lowercased().contains(key.map { String(format: "%02x", $0) }.joined()), file: file, line: line)
        XCTAssertFalse(text.contains(session.identifier), file: file, line: line)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}

private final class FailingSessionStore: RetainedTonConnectSessionStoring {
    private(set) var saveAttempts = 0

    func sessions() async throws -> [LegacyTonConnectSession] { [] }

    func restoreRetained(_: LegacyTonConnectSession) async throws {
        saveAttempts += 1
        throw CocoaError(.fileWriteOutOfSpace)
    }

    func remove(_: LegacyTonConnectSession) async throws {}

    func bridgeURL(network _: String) async throws -> URL {
        throw LegacyTonConnectError.unavailableBridge
    }
}

private final class RecordingEventCenter: EventCenterProtocol {
    private let lock = NSLock()
    private var chains: [ChainModel] = []

    var updatedChains: [ChainModel] {
        lock.lock()
        defer { lock.unlock() }
        return chains
    }

    func notify(with event: EventProtocol) {
        guard let event = event as? ChainsUpdatedEvent else { return }
        lock.lock()
        chains += event.updatedChains
        lock.unlock()
    }

    func add(observer _: EventVisitorProtocol, dispatchIn _: DispatchQueue?) {}

    func remove(observer _: EventVisitorProtocol) {}
}

/// A synced chain in an in-memory current store, and a node to bring back.
private final class ApplierFixture {
    let root: URL
    let files: RetainedSubstrateSalvageFiles
    let facade = SubstrateStorageTestFacade()
    let eventCenter = RecordingEventCenter()
    let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    let chain = ApplierFixture.chain(
        "applier-chain",
        nodes: [ApplierFixture.node("wss://default.example.org", "Default")]
    )
    let restored = ApplierFixture.node("wss://restored.example.org", "Restored")

    init() throws {
        root = try RetainedStoreFixture.temporaryDirectory()
        files = RetainedSubstrateSalvageFiles(directory: root.appendingPathComponent("Salvage", isDirectory: true))
        let save = chainRepository().saveOperation({ [self.chain] }, { [] })
        OperationQueue().addOperations([save], waitUntilFinished: true)
        if case let .failure(error) = save.result {
            throw error
        }
    }

    static func node(_ url: String, _ name: String) -> ChainNodeModel {
        ChainNodeModel(url: URL(string: url) ?? URL(fileURLWithPath: "/"), name: name, apikey: nil)
    }

    static func chain(_ chainId: String, nodes: [ChainNodeModel]) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            paraId: nil,
            name: chainId,
            xcm: nil,
            nodes: Set(nodes),
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    func chainRepository() -> AnyDataProviderRepository<ChainModel> {
        AnyDataProviderRepository(ChainRepositoryFactory(storageFacade: facade).createRepository())
    }

    func applier(isStoreTemporary: Bool = false) -> RetainedNodePreferenceApplier {
        let facade = facade
        return RetainedNodePreferenceApplier(
            files: files,
            chainRepository: { AnyDataProviderRepository(ChainRepositoryFactory(storageFacade: facade).createRepository()) },
            nodeRepository: { RetainedNodePreferenceApplier.nodeRepository(in: facade) },
            eventCenter: eventCenter,
            queue: queue,
            isStoreTemporary: { isStoreTemporary }
        )
    }

    /// Runs `work` on the applier's queue after everything already queued.
    /// Nothing queued there waits for Swift concurrency.
    func onQueue(_ work: @escaping () -> Void) {
        RetainedStoreFixture.drain(queue, after: work)
    }

    func storedChain() async throws -> ChainModel {
        let operation = chainRepository().fetchOperation(by: chain.chainId, options: RepositoryFetchOptions())
        await RetainedStoreFixture.finish(operation)
        switch operation.result {
        case let .success(chain?):
            return chain
        case let .failure(error):
            throw error
        default:
            throw BaseOperationError.parentOperationCancelled
        }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}
