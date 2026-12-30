import XCTest
@testable import fearless
import Cuckoo
@testable import SSFUtils
import SSFModels
import Starscream

class ConnectionPoolTests: XCTestCase {
    func testSetupCreatesNewConnections() {
        do {
            // given

            let connectionFactory = MockConnectionFactoryProtocol()

            stub(connectionFactory) { stub in
                stub.createConnection(connectionName: any(), for: any(), delegate: any()).then { _ in
                    MockConnection()
                }
            }

            let connectionPool = ConnectionPool(connectionFactory: connectionFactory)

            // when

            let chainModels: [ChainModel] = ChainModelGenerator.generate(count: 10)

            let connections: [JSONRPCEngine] = try chainModels.reduce([]) { allConnections, chain in
                let connection = try connectionPool.setupConnection(for: chain)
                return allConnections + [connection]
            }

            // then

            let actualChainIds = Set(connectionPool.connections.map { $0.chainId })
            let expectedChainIds = Set(chainModels.map { $0.chainId })

            XCTAssertEqual(expectedChainIds, actualChainIds)
            XCTAssertEqual(connections.count, expectedChainIds.count)
        } catch {
            XCTFail("Did receive error \(error)")
        }
    }

    func testEthereumConnectionPoolResetRemovesConnectionForChainId() throws {
        let chainId = "e2e-eth-test-chain"
        let chain = makeEthereumLikeChain(chainId: chainId)
        let pool = EthereumConnectionPool()

        _ = try pool.setupConnection(for: chain)

        XCTAssertNotNil(pool.getConnection(for: chainId))

        pool.resetConnection(for: chainId)

        XCTAssertNil(pool.getConnection(for: chainId))
    }

    /// Making it on first use is a race that ends in a crash, which a test could only catch by luck.
    func testTheConnectionQueueExistsBeforeTheFirstConnection() {
        let factory = Mirror(reflecting: ConnectionFactory(logger: SilentSubstrateLogger()))
        XCTAssertTrue(factory.descendant("processingQueue") is DispatchQueue)
    }

    func testAtomicConnectionLookupKeepsSnapshotDuringConcurrentReset() {
        let pool = ConnectionPool(connectionFactory: RecordingSubstrateFactory())
        let first = MockConnection()
        let second = MockConnection()
        pool.connections.append(.init(chainId: "first", connection: WeakWrapper(target: first)))
        pool.connections.append(.init(chainId: "second", connection: WeakWrapper(target: second)))
        let resetFinished = DispatchSemaphore(value: 0)

        let found = pool.connections.first { wrapper in
            if wrapper.chainId == "first" {
                DispatchQueue.global().async {
                    pool.resetConnection(for: "first")
                    // Wait for the queued removal before continuing the lookup.
                    XCTAssertEqual(pool.connections.endIndex, 1)
                    resetFinished.signal()
                }
                XCTAssertEqual(resetFinished.wait(timeout: .now() + 3), .success)
            }
            return wrapper.chainId == "second"
        }

        XCTAssertTrue(found?.connection.target === second)
        XCTAssertEqual(first.disconnectCallCount, 1)
        XCTAssertNil(pool.getConnection(for: "first"))
        XCTAssertTrue(pool.getConnection(for: "second") === second)
    }

    func testConcurrentConnectionResetsAndLookupsKeepMatchingIdentity() {
        let pool = ConnectionPool(connectionFactory: RecordingSubstrateFactory())
        let first = MockConnection()
        let second = MockConnection()
        let entries = [
            ConnectionPool.ConnectionWrapper(chainId: "first", connection: WeakWrapper(target: first)),
            ConnectionPool.ConnectionWrapper(chainId: "second", connection: WeakWrapper(target: second))
        ]
        pool.connections.replace(array: entries)
        let work = DispatchGroup()
        let queue = DispatchQueue(label: "test.connection.lookup.reset", attributes: .concurrent)
        queue.async(group: work) {
            for _ in 0 ..< 1000 {
                pool.connections.replace(array: entries)
                pool.resetConnection(for: "first")
                pool.resetConnection(for: "second")
            }
        }
        for _ in 0 ..< 4 {
            queue.async(group: work) {
                for _ in 0 ..< 1000 {
                    if let connection = pool.getConnection(for: "first") {
                        XCTAssertTrue(connection === first)
                    }
                    if let connection = pool.getConnection(for: "second") {
                        XCTAssertTrue(connection === second)
                    }
                }
            }
        }
        // The work intentionally queues thousands of barriers. Whole-suite CI
        // load can delay completion without indicating a deadlock.
        XCTAssertEqual(work.wait(timeout: .now() + 60), .success)
        pool.connections.replace(array: [])
        XCTAssertNil(pool.getConnection(for: "first"))
        XCTAssertNil(pool.getConnection(for: "second"))
        XCTAssertGreaterThan(first.disconnectCallCount, 0)
        XCTAssertGreaterThan(second.disconnectCallCount, 0)
    }

    private func makeEthereumLikeChain(chainId: String) -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "https://rpc.unit.test")!,
            name: "Unit Test ETH Node",
            apikey: nil
        )

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: "Unit ETH",
            xcm: nil,
            nodes: Set([node]),
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

//    func testSetupUpdatesExistingConnection() {
//        do {
//            // given
//
//            let connectionFactory = MockConnectionFactoryProtocol()
//
//            let setupConnection: () -> MockConnection = {
//                let mockConnection = MockConnection()
//                stub(mockConnection.autobalancing) { stub in
//                    stub.set(ranking: any()).thenDoNothing()
//                    stub.url.get.then { URL(string: "https://github.com") }
//                }
//
//                return mockConnection
//            }
//
//            stub(connectionFactory) { stub in
//                stub.createConnection(connectionName: any(), for: any(), delegate: any()).then { _ in
//                    setupConnection()
//                }
//            }
//
//            let connectionPool = ConnectionPool(connectionFactory: connectionFactory)
//
//            // when
//
//            let chainModels: [ChainModel] = ChainModelGenerator.generate(count: 10)
//
//            let newConnections: [MockConnection] = try chainModels.reduce(
//                []
//            ) { (allConnections, chain) in
//                if let connection = try connectionPool.setupConnection(for: chain) as? MockConnection {
//                    return allConnections + [connection]
//                } else {
//                    return allConnections
//                }
//            }
//
//            let updatedConnections: [MockConnection] = try chainModels.reduce(
//                []
//            ) { (allConnections, chain) in
//                if let connection = try connectionPool.setupConnection(for: chain) as? MockConnection {
//                    return allConnections + [connection]
//                } else {
//                    return allConnections
//                }
//            }
//
//            // then
//
//            let actualChainIds = Set(connectionPool.connectionsByChainIds.keys)
//            let expectedChainIds = Set(chainModels.map { $0.chainId })
//
//            XCTAssertEqual(expectedChainIds, actualChainIds)
//            XCTAssertEqual(newConnections.count, updatedConnections.count)
//
//            for index in 0..<newConnections.count {
//                XCTAssertTrue(newConnections[index] === updatedConnections[index])
//                verify(newConnections[index].autobalancing, times(1)).set(ranking: any())
//            }
//        } catch {
//            XCTFail("Did receive error \(error)")
//        }
//    }
}

final class SubstrateNodeSelectionTests: XCTestCase {
    func testProviderBackupRequiresAConfiguredKeyAndKnownChainAndHost() throws {
        let cases = [
            ("a85cfb9b9fd4d622a5b28289a02347af987d8f73fa3108450e2b4a11c1ce5755", "rpc.basilisk.cloud", "basilisk"),
            ("84322d9cddbf35088f1e54e9a85c967a41a56a4f43445768125e61af166c7d31", "ws.unique.network", "unique"),
            ("e7e0962324a3b86c83404dbea483f25fb5dab4c224791c81b756cfc948006174", "parachain-rpc.origin-trail.network", "neuroweb"),
            ("5d3c298622d5634ed019bf61ea4b71655030015bde9beb0d6a24743714462c86", "rpc-pendulum.prd.pendulumchain.tech", "pendulum"),
            (Chain.soraMain.genesisHash, "mof2.sora.org", "sora-mainnet"),
            (Chain.liberland.genesisHash, "liberland-rpc.n.dwellir.com", "liberland")
        ]
        for (id, host, provider) in cases {
            let primary = node("wss://\(host)")
            let chain = makeChain(nodes: [primary], selected: nil, chainId: id)
            for key in ["", "false", "invalid/key"] {
                XCTAssertNil(NodeApiKeyInjector(apiKey: key).authenticatedBackup(for: id, catalog: [primary]))
            }
            let injector = NodeApiKeyInjector(apiKey: "test-key")
            let backup = try XCTUnwrap(injector.authenticatedBackup(for: id, catalog: [primary]))
            XCTAssertEqual(backup.absoluteString, "wss://api-\(provider).n.dwellir.com/test-key")
            let factory = RecordingSubstrateFactory()
            _ = try ConnectionPool(connectionFactory: factory, injector: injector).setupConnection(for: chain)
            XCTAssertEqual(factory.urls, [primary.url, backup])
            XCTAssertNil(injector.authenticatedBackup(for: "unknown", catalog: [primary]))
            XCTAssertNil(injector.authenticatedBackup(for: id, catalog: [node("wss://new.example")]))
        }
    }

    func testObsoleteNetworkListsRecoverByGenesisWithoutChangingSelection() throws {
        let cases: [(String, [String], String)] = [
            (
                "baf5aabe40646d11f0ee8abbdc64f4a4b7674925cba08e4a05ff9ebed6e2126b",
                ["wss://api-karura.n.dwellir.com", "wss://karura.polkawallet.io"],
                "wss://karura-rpc.n.dwellir.com"
            ),
            (
                "feb426ca713f0f46c96465b8f039890370cf6bfd687c9076ea2843f58a6ae8a7",
                ["wss://kabocha.jelliedowl.com"],
                "wss://kabocha-rpc.birdbrain.wtf"
            ),
            (Chain.liberland.genesisHash, ["wss://mainnet.liberland.org"], "wss://liberland-rpc.n.dwellir.com")
        ]
        for (id, obsolete, replacement) in cases {
            let saved = node("wss://private.example/rpc?private=1")
            let nodes = Set(obsolete.map { node($0) })
            let chain = makeChain(nodes: nodes, selected: saved, chainId: id)
            let factory = RecordingSubstrateFactory()
            let pool = ConnectionPool(connectionFactory: factory, injector: NodeApiKeyInjector(apiKey: "private-key"))
            _ = try pool.setupConnection(for: chain)
            let urls = try XCTUnwrap(factory.urls)
            XCTAssertEqual(urls.prefix(2).map(\.absoluteString), [saved.url.absoluteString, replacement])
            if id == Chain.liberland.genesisHash {
                XCTAssertEqual(urls.last?.absoluteString, "wss://api-liberland.n.dwellir.com/private-key")
            }
            XCTAssertEqual(chain.nodes, nodes)
            XCTAssertEqual(chain.selectedNode, saved)
            XCTAssertEqual(Set(urls).count, urls.count)
            XCTAssertEqual(NodeEndpointPolicy.orderedNodes(for: makeChain(nodes: nodes, selected: nil)).count, nodes.count)
        }
    }

    func testNewCatalogDoesNotResurrectRemovedEndpoints() {
        let fresh = node("wss://new.example")
        let changed = makeChain(nodes: [fresh], selected: nil, chainId: Chain.liberland.genesisHash)
        XCTAssertEqual(NodeEndpointPolicy.orderedNodes(for: changed), [fresh])
        let empty = makeChain(nodes: [], selected: nil, chainId: Chain.liberland.genesisHash)
        XCTAssertTrue(NodeEndpointPolicy.orderedNodes(for: empty).isEmpty)
    }

    func testSharedPublicEndpointPrecedesOlderCatalogRoutes() throws {
        let publicNode = node("wss://kusama-rpc.polkadot.io")
        let api = node("wss://api-kusama.n.dwellir.com")
        let chain = makeChain(nodes: [publicNode, api], selected: nil, chainId: Chain.kusama.genesisHash)
        let factory = RecordingSubstrateFactory()
        let pool = ConnectionPool(connectionFactory: factory, injector: NodeApiKeyInjector(apiKey: ""))
        _ = try pool.setupConnection(for: chain)
        XCTAssertEqual(factory.urls, [publicNode.url, api.url])
    }

    func testCompromisedSavedAndRemoteNodesNeverReachTheConnectionFactory() throws {
        let good = node("wss://allowed.example/rpc")
        for host in ["ws.mof.sora.org", "MOF.SORA.ORG", "mof3.sora.org.", "207.254.29.218"] {
            let rejected = node("wss://\(host):443/rpc")
            XCTAssertFalse(NodeEndpointPolicy.isAllowed(rejected.url))
            XCTAssertTrue(NodeEndpointPolicy.isAllowed(good.url))
            let factory = RecordingSubstrateFactory()
            let chain = makeChain(nodes: [rejected, good], selected: rejected)
            _ = try ConnectionPool(connectionFactory: factory).setupConnection(for: chain)
            XCTAssertEqual(factory.urls, [good.url])
            XCTAssertEqual(chain.selectedNode, rejected)
            let blockedFactory = RecordingSubstrateFactory()
            XCTAssertThrowsError(try ConnectionPool(connectionFactory: blockedFactory).setupConnection(
                for: makeChain(nodes: [rejected], selected: rejected)
            ))
            XCTAssertNil(blockedFactory.urls)
        }
    }

    func testSelectedUnavailableNodeKeepsCatalogFallbacksAndStoredIdentity() throws {
        let selected = node("wss://api-polkadot.dwellir.com", name: "My saved node")
        let publicNode = node("wss://polkadot.publicnode.com/custom/path?network=dot")
        let chain = makeChain(nodes: [publicNode, selected], selected: selected)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let original = try encoder.encode(chain)
        let factory = RecordingSubstrateFactory()
        let pool = ConnectionPool(connectionFactory: factory, injector: NodeApiKeyInjector(apiKey: ""))
        let connection = try pool.setupConnection(for: chain)
        XCTAssertEqual(factory.urls, [selected.url, publicNode.url])
        XCTAssertEqual(try encoder.encode(chain), original)
        XCTAssertTrue(pool.getConnection(for: chain.chainId) === connection)
    }

    func testSelectedCustomCredentialsPathAndQueryArePreservedExactly() throws {
        let custom = node("wss://user:own-password@custom.example:9443/rpc/path?access=own-value", name: "Dwellir Custom")
        let catalog = node("wss://catalog.example/rpc")
        let factory = RecordingSubstrateFactory()
        let pool = ConnectionPool(connectionFactory: factory, injector: NodeApiKeyInjector(apiKey: "synthetic-provider-key"))
        _ = try pool.setupConnection(for: makeChain(nodes: [catalog], selected: custom))
        XCTAssertEqual(factory.urls, [custom.url, catalog.url])
    }

    func testLegacySelectedPlainWebSocketRemainsFirst() throws {
        let custom = node("ws://localhost:9944/rpc")
        let publicNode = node("wss://public.example")
        let factory = RecordingSubstrateFactory()
        _ = try ConnectionPool(connectionFactory: factory).setupConnection(for: makeChain(nodes: [publicNode], selected: custom))
        XCTAssertEqual(factory.urls, [custom.url, publicNode.url])
    }

    func testCatalogOrderIsStableAndDuplicateURLsAreTriedOnce() throws {
        let first = node("wss://a.example")
        let second = node("wss://b.example")
        let duplicate = node("wss://a.example", name: "Different display name")
        for _ in 0 ..< 10 {
            let factory = RecordingSubstrateFactory()
            _ = try ConnectionPool(connectionFactory: factory).setupConnection(for: makeChain(nodes: [second, duplicate, first], selected: nil))
            XCTAssertEqual(factory.urls, [first.url, second.url])
        }
    }

    func testUnsupportedSelectedProtocolFallsBackWithoutRewritingSelection() throws {
        let unsupported = node("https://old-http.example/rpc")
        let supported = node("wss://public.example")
        let chain = makeChain(nodes: [supported], selected: unsupported)
        let factory = RecordingSubstrateFactory()
        _ = try ConnectionPool(connectionFactory: factory).setupConnection(for: chain)
        XCTAssertEqual(factory.urls, [supported.url])
        XCTAssertEqual(chain.selectedNode, unsupported)
    }

    func testNoEligibleNodesFailsBeforeCreatingEngineWithActionableError() {
        for nodes in [Set<ChainNodeModel>(), [node("https://http-only.example")]] {
            let factory = RecordingSubstrateFactory()
            XCTAssertThrowsError(try ConnectionPool(connectionFactory: factory).setupConnection(for: makeChain(nodes: nodes, selected: nil))) { error in
                guard case ConnectionPoolError.noConnection = error else { return XCTFail("Unexpected error") }
                XCTAssertTrue(error.localizedDescription.contains("network settings"))
            }
            XCTAssertNil(factory.urls)
        }
    }

    private func node(_ address: String, name: String = "Synthetic node") -> ChainNodeModel {
        ChainNodeModel(url: URL(string: address)!, name: name, apikey: nil)
    }

    private func makeChain(
        nodes: Set<ChainNodeModel>,
        selected: ChainNodeModel?,
        chainId: String = "synthetic-legacy-chain"
    ) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: "Synthetic legacy network",
            xcm: nil,
            nodes: nodes,
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: selected,
            customNodes: selected.map { [$0] },
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }
}

/// Opt in with a local copy of the production catalog. Only read public block hashes.
final class LiveSubstrateConnectionTests: XCTestCase, ConnectionPoolDelegate {
    private let lock = NSLock()
    private var tracker = FWSyncTracker()
    private var pendingConnections: Set<String> = []
    private var allConnected: XCTestExpectation?

    func webSocketDidChangeState(chainId: String, state: WebSocketEngine.State) {
        lock.lock()
        defer { lock.unlock() }
        tracker.connection(chainId, WalletSyncUpdate.connection(for: state))
        if case .connected = state, pendingConnections.remove(chainId) != nil, pendingConnections.isEmpty {
            allConnected?.fulfill()
        }
    }

    func testAllActiveNetworksConnectAndReturnTheirOwnGenesis() throws {
        guard let path = ProcessInfo.processInfo.environment["FEARLESS_LIVE_CHAIN_CATALOG"] else {
            throw XCTSkip("Set FEARLESS_LIVE_CHAIN_CATALOG to enable live WebSocket checks")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let chains = try JSONDecoder().decode(
            [ChainModel].self, from: ChainSyncService.coerceChainsPayloadForCompatibility(data)
        ).filter { !$0.disabled && !$0.isEthereum && $0.chainId.count == 64 }
        XCTAssertFalse(chains.isEmpty)
        // The state delegate runs on a separate queue after a successful reply.
        // Wait for it as well as the reads before checking the wallet dial.
        pendingConnections = Set(chains.map(\.chainId))
        allConnected = expectation(description: "All verified connection states reached the wallet")
        let pool = ConnectionPool(
            connectionFactory: ConnectionFactory(logger: SilentSubstrateLogger()),
            injector: NodeApiKeyInjector(apiKey: "")
        )
        pool.setDelegate(self)
        var connections: [ChainConnection] = []
        defer { connections.forEach { $0.disconnectIfNeeded() } }
        for chain in chains {
            let connection = try pool.setupConnection(for: chain)
            connections.append(connection)
            let response = expectation(description: chain.name)
            _ = try connection.callMethod(
                "chain_getBlockHash", params: [0], options: JSONRPCOptions(resendOnReconnect: true)
            ) { (result: Result<String, Error>) in
                XCTAssertEqual(try? result.get().lowercased(), "0x" + chain.chainId.lowercased(), chain.name)
                response.fulfill()
            }
        }
        waitForExpectations(timeout: 90)
        lock.lock()
        let dial = FWDialModel.from(tracker: tracker)
        lock.unlock()
        XCTAssertEqual(dial, .counts(done: chains.count, failed: 0, total: chains.count))
        let report = XCTAttachment(string: "\(dial)\n" + chains.map(\.name).sorted().joined(separator: "\n"))
        report.lifetime = .keepAlways
        add(report)
    }
}

final class NodeApiKeyInjectorTests: XCTestCase {
    func testAuthenticatedDwellirHostsReceiveKeyRegardlessOfDisplayName() {
        let urls = ["wss://api-polkadot.dwellir.com", "wss://api-kusama.n.dwellir.com/", "wss://API-POLKADOT.n.DWELLIR.COM:443"]
        for address in urls {
            let original = URL(string: address)!
            XCTAssertEqual(inject(address, name: "Renamed saved node"), original.appendingPathComponent("synthetic-provider-key"))
        }
    }

    func testDisplayNameCannotAttachCredentialToCustomOrLookalikeHost() {
        let urls = ["wss://custom.example", "wss://api-polkadot.dwellir.com.attacker.example",
                    "wss://dwellir.com", "wss://api-polkadot.evil.dwellir.com", "wss://evil-api-polkadot.dwellir.com",
                    "wss://api-.dwellir.com", "wss://api-polkadot.dwellir.com:9443"]
        for address in urls {
            XCTAssertEqual(inject(address, name: "DWELLIR"), URL(string: address), address)
        }
    }

    func testPublicDwellirRPCHostsNeverReceiveCredential() {
        for address in ["wss://polkadot-rpc.dwellir.com", "wss://hydration-rpc.n.dwellir.com"] {
            XCTAssertEqual(inject(address), URL(string: address))
        }
    }

    func testPreexistingCredentialPathQueryOrUserInfoIsNeverChanged() {
        for suffix in ["/existing-key", "/rpc/path", "/%2F", "?key=owned", "?", "#custom"] {
            let address = "wss://api-polkadot.n.dwellir.com" + suffix
            XCTAssertEqual(inject(address), URL(string: address))
        }
        let address = "wss://user:password@api-polkadot.n.dwellir.com/"
        XCTAssertEqual(inject(address), URL(string: address))
    }

    func testInsecureOrNonWebSocketTransportNeverReceivesCredential() {
        for scheme in ["ws", "http", "https", "ftp"] {
            let address = scheme + "://api-polkadot.n.dwellir.com"
            XCTAssertEqual(inject(address), URL(string: address))
        }
    }

    func testMissingPlaceholderOrMalformedOptionalCredentialKeepsOriginalURL() {
        let address = "wss://api-polkadot.n.dwellir.com"
        for key in ["", "true", "FALSE", "null", "undefined", " key ", "key/path", "key?query", "key\nvalue"] {
            XCTAssertEqual(inject(address, key: key), URL(string: address))
        }
    }

    private func inject(_ address: String, name: String = "Dwellir", key: String = "synthetic-provider-key") -> URL? {
        NodeApiKeyInjector(apiKey: key).injectKey(nodes: [ChainNodeModel(url: URL(string: address)!, name: name, apikey: nil)]).first
    }
}

final class FailoverChainConnectionTests: XCTestCase {
    func testUnresponsiveUpgradesRotateThroughEveryNodeBeforeReportingSuccess() throws {
        let urls = try ["one", "two", "three"].map { try XCTUnwrap(URL(string: "wss://\($0).example")) }
        let transport = SyntheticSubstrateTransport { _, _ in true }
        transport.silentURLs = Set(urls.prefix(2))
        let delegate = RecordingSubstrateDelegate()
        let verified = expectation(description: "A responsive third node is the first connected event")
        delegate.onConnected = {
            XCTAssertEqual(transport.startedURLs, urls)
            verified.fulfill()
        }
        let connection = try makeConnection(urls: urls, transport: transport, delegate: delegate, pingInterval: 0.05)
        defer { connection.disconnectIfNeeded() }
        wait(for: [verified], timeout: 4)
        XCTAssertEqual(connection.url, urls.last)
        guard case .connected = connection.connectionState else { return XCTFail("Missing replayable connected state") }
        XCTAssertEqual(Set(delegate.engineIdentifiers).count, 1)
    }

    func testGuardedCancellationForwardsExactAuthorizerIdentity() throws {
        let transport = SyntheticSubstrateTransport { _, _ in false }
        transport.emitStartEvents = false
        let connection = try makeConnection(urls: [URL(string: "wss://pending.example")!], transport: transport, delegate: RecordingSubstrateDelegate())
        defer { connection.disconnectIfNeeded() }
        let authority = PendingMutationAuthority()
        let cancelled = expectation(description: "pending guarded request removed")
        let id = try connection.callMethod("author_submitExtrinsic", params: ["signed-fixture"], options: JSONRPCOptions(writeAuthorization: authority)) { (result: Result<String, Error>) in
            guard case .failure(let error) = result else { return XCTFail("Expected cancellation") }
            XCTAssertEqual(error as? JSONRPCEngineError, .requestNotSent)
            cancelled.fulfill()
        }
        XCTAssertEqual(connection.pendingEngineRequests.map(\.requestId), [id])
        connection.cancelForIdentifier(id, writeAuthorization: PendingMutationAuthority())
        XCTAssertEqual(connection.pendingEngineRequests.map(\.requestId), [id])
        connection.cancelForIdentifier(id, writeAuthorization: authority)
        wait(for: [cancelled], timeout: 3)
        XCTAssertTrue(connection.pendingEngineRequests.isEmpty)
        XCTAssertTrue(transport.methods.isEmpty)
    }

    func testPendingReadAndSubscriptionSurviveUnavailableSelectedNode() throws {
        let selected = URL(string: "wss://unavailable-selected.example")!
        let fallback = URL(string: "wss://healthy-catalog.example")!
        let transport = SyntheticSubstrateTransport { url, _ in url == fallback }
        let delegate = RecordingSubstrateDelegate()
        let connection = try makeConnection(urls: [selected, fallback], transport: transport, delegate: delegate)
        defer { connection.disconnectIfNeeded() }
        let read = expectation(description: "Pending read resumes on catalog node")
        let subscription = expectation(description: "Pending subscription resumes on catalog node")
        _ = try connection.callMethod("chain_getBlockHash", params: [0], options: JSONRPCOptions(resendOnReconnect: true)) { (result: Result<String, Error>) in
            XCTAssertEqual(try? result.get(), "synthetic-block-hash")
            read.fulfill()
        }
        _ = try connection.subscribe("chain_subscribeNewHeads", params: [String](), updateClosure: { (head: JSONRPCSubscriptionUpdate<String>) in
            XCTAssertEqual(head.params.result, "synthetic-head")
            subscription.fulfill()
        }, failureClosure: { _, _ in XCTFail("Subscription failed during fallback") })
        wait(for: [read, subscription], timeout: 3)
        XCTAssertEqual(connection.url, fallback)
        XCTAssertEqual(transport.startedURLs.last, fallback)
        XCTAssertTrue(transport.startedURLs.dropLast().allSatisfy { $0 == selected })
        XCTAssertGreaterThanOrEqual(transport.startedURLs.count, 4)
        XCTAssertEqual(Set(delegate.engineIdentifiers).count, 1, "Failover must keep the original request/subscription engine")
        XCTAssertEqual(Set(transport.methods), ["chain_getBlockHash", "chain_subscribeNewHeads"])
    }

    func testExhaustedNodesAreRetriedAndRecoverWithoutRecreatingWalletOrEngine() throws {
        let selected = URL(string: "wss://temporarily-offline-selected.example")!
        let fallback = URL(string: "wss://temporarily-offline-catalog.example")!
        let transport = SyntheticSubstrateTransport { url, attempt in url == selected && attempt >= 4 }
        let delegate = RecordingSubstrateDelegate()
        let connected = expectation(description: "Selected endpoint recovers after every candidate failed")
        delegate.onConnected = { connected.fulfill() }
        let connection = try makeConnection(urls: [selected, fallback], transport: transport, delegate: delegate)
        defer { connection.disconnectIfNeeded() }
        wait(for: [connected], timeout: 3)
        // Each fresh endpoint receives its bounded retry budget; exhausting the
        // catalog still returns to the selected endpoint without a wallet reset.
        XCTAssertEqual(transport.startedURLs, [selected, selected, selected, fallback, fallback, fallback, selected])
        XCTAssertEqual(connection.url, selected)
        XCTAssertEqual(Set(delegate.engineIdentifiers).count, 1)
    }

    func testSuccessfulConnectionClearsPriorFailuresForLaterOutage() throws {
        let selected = URL(string: "wss://selected.example")!
        let fallback = URL(string: "wss://catalog.example")!
        let transport = SyntheticSubstrateTransport { url, _ in url == fallback }
        let delegate = RecordingSubstrateDelegate()
        let firstConnection = expectation(description: "Catalog initially recovers")
        delegate.onConnected = { firstConnection.fulfill() }
        let connection = try makeConnection(urls: [selected, fallback], transport: transport, delegate: delegate)
        defer { connection.disconnectIfNeeded() }
        wait(for: [firstConnection], timeout: 3)
        let recovered = expectation(description: "Previously failed selection can recover a later catalog outage")
        delegate.onConnected = { recovered.fulfill() }
        transport.shouldConnect = { url, _ in url == selected }
        transport.emit(.disconnected("Synthetic catalog outage", 1006))
        wait(for: [recovered], timeout: 3)
        XCTAssertEqual(connection.url, selected)
        XCTAssertEqual(transport.startedURLs.last, selected)
        XCTAssertEqual(Set(delegate.engineIdentifiers).count, 1)
    }

    func testOneNodeKeepsRetryingUntilItRecovers() throws {
        let url = URL(string: "wss://single-custom.example")!
        let transport = SyntheticSubstrateTransport { _, attempt in attempt >= 5 }
        let delegate = RecordingSubstrateDelegate()
        let connected = expectation(description: "Single node recovery")
        delegate.onConnected = { connected.fulfill() }
        let connection = try makeConnection(urls: [url], transport: transport, delegate: delegate)
        defer { connection.disconnectIfNeeded() }
        wait(for: [connected], timeout: 3)
        XCTAssertEqual(transport.startedURLs, Array(repeating: url, count: 5))
    }

    func testEmptyCandidatesRejectBeforeTransportCreation() {
        let transport = SyntheticSubstrateTransport { _, _ in true }
        XCTAssertThrowsError(try makeConnection(urls: [], transport: transport, delegate: RecordingSubstrateDelegate())) { error in
            guard case ConnectionPoolError.noConnection = error else { return XCTFail("Unexpected error") }
        }
        XCTAssertTrue(transport.startedURLs.isEmpty)
    }

    func testProductionRetryBackoffRemainsBoundedAcrossRepeatedFailoverCycles() throws {
        let strategy = ChainReconnectionStrategy()
        XCTAssertEqual(try XCTUnwrap(strategy.reconnectAfter(attempt: 0)), 0.3, accuracy: 0.0001)
        XCTAssertGreaterThan(try XCTUnwrap(strategy.reconnectAfter(attempt: 2)), 0.3)
        for attempt in [10, 100, 1000, Int.max] {
            XCTAssertEqual(strategy.reconnectAfter(attempt: attempt), 30)
        }
    }

    private func makeConnection(
        urls: [URL],
        transport: SyntheticSubstrateTransport,
        delegate: RecordingSubstrateDelegate,
        pingInterval: TimeInterval = 0
    ) throws -> FailoverChainConnection {
        let queue = DispatchQueue(label: "synthetic-substrate-transport")
        return try FailoverChainConnection(
            connectionName: "synthetic-legacy-wallet",
            urls: urls,
            delegate: delegate,
            processingQueue: queue,
            logger: SilentSubstrateLogger(),
            reconnectionStrategy: SyntheticSubstrateRetry(),
            engineFactory: { name, url in
                let engine = WebSocketEngine(
                    connectionName: name,
                    url: url,
                    reachabilityManager: SyntheticReachability(),
                    reconnectionStrategy: SyntheticSubstrateRetry(),
                    processingQueue: queue,
                    autoconnect: false,
                    pingInterval: pingInterval,
                    logger: SilentSubstrateLogger()
                )
                let socket = WebSocket(request: URLRequest(url: url), engine: transport)
                engine.replacementConnectionFactory = { WebSocket(request: $0, engine: transport) }
                socket.callbackQueue = queue
                socket.delegate = engine
                engine.connection = socket
                return engine
            }
        )
    }
}

private final class RecordingSubstrateFactory: ConnectionFactoryProtocol {
    var urls: [URL]?
    func createConnection(connectionName _: String?, for urls: [URL], delegate _: WebSocketEngineDelegate) throws -> ChainConnection {
        self.urls = urls
        return MockConnection()
    }
}

private final class RecordingSubstrateDelegate: WebSocketEngineDelegate {
    var engineIdentifiers: [ObjectIdentifier] = []
    var onConnected: (() -> Void)?
    func webSocketDidChangeState(engine: WebSocketEngine, from _: WebSocketEngine.State, to newState: WebSocketEngine.State) {
        engineIdentifiers.append(ObjectIdentifier(engine))
        if case .connected = newState { onConnected?() }
    }
}

private struct SyntheticSubstrateRetry: ReconnectionStrategyProtocol {
    func reconnectAfter(attempt _: Int) -> TimeInterval? { 0.01 }
}

private final class SyntheticReachability: ReachabilityManagerProtocol {
    let isReachable = true
    func add(listener _: ReachabilityListenerDelegate) throws {}
    func remove(listener _: ReachabilityListenerDelegate) {}
}

private struct SilentSubstrateLogger: SDKLoggerProtocol {
    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
    func error(message _: String, file _: String, function _: String, line _: Int) {}
}

private final class SyntheticSubstrateTransport: Engine {
    private weak var delegate: EngineDelegate?
    var shouldConnect: (URL, Int) -> Bool
    var emitStartEvents = true
    var silentURLs: Set<URL> = []
    private(set) var startedURLs: [URL] = []
    private(set) var methods: [String] = []

    init(shouldConnect: @escaping (URL, Int) -> Bool) { self.shouldConnect = shouldConnect }
    func register(delegate: EngineDelegate) { self.delegate = delegate }
    func start(request: URLRequest) {
        guard let url = request.url else { return }
        startedURLs.append(url)
        guard emitStartEvents else { return }
        let count = startedURLs.filter { $0 == url }.count
        emit(shouldConnect(url, count) ? .connected([:]) : .error(URLError(.cannotConnectToHost)))
    }

    func stop(closeCode _: UInt16) {}
    func forceStop() {}
    func emit(_ event: WebSocketEvent) { delegate?.didReceive(event: event) }
    func write(data: Data, opcode _: FrameOpCode, completion: (() -> Void)?) {
        guard let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = request["id"], let method = request["method"] as? String else { return }
        methods.append(method)
        if let current = startedURLs.last, silentURLs.contains(current) {
            completion?()
            return
        }
        let isSubscription = method == "chain_subscribeNewHeads"
        let result: Any
        if method == "system_health" {
            result = ["isSyncing": false, "peers": 8, "shouldHavePeers": true] as [String: Any]
        } else {
            result = isSubscription ? "synthetic-subscription" : "synthetic-block-hash"
        }
        let response: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
        if let encoded = try? JSONSerialization.data(withJSONObject: response), let text = String(data: encoded, encoding: .utf8) {
            emit(.text(text))
        }
        if isSubscription {
            emit(.text(#"{"jsonrpc":"2.0","method":"chain_newHead","params":{"subscription":"synthetic-subscription","result":"synthetic-head"}}"#))
        }
        completion?()
    }

    func write(string: String, completion: (() -> Void)?) {
        write(data: Data(string.utf8), opcode: .textFrame, completion: completion)
    }
}

private final class PendingMutationAuthority: JSONRPCWriteAuthorizing {
    func authorize(_: () throws -> Void) throws {
        XCTFail("A pending request must not reach signing or transport authorization")
        throw JSONRPCEngineError.requestNotSent
    }
}
