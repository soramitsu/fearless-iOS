import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

final class ReefSupportTests: XCTestCase {
    private static let reefGenesis = "7834781d38e4798d548e34ec947d19deea29df148a7bf32484b7b24dacf8d4b7"
    private static let polkadotGenesis = "91b171bb158e2d3848fa23a9f1c25182fb8e20313b2c1eb49219da7a70ce90c3"

    // MARK: - GraphQL literals

    func testNilCursorBecomesGraphQLNull() throws {
        XCTAssertEqual(try GraphQLQueryLiteral.string(nil), "null")
    }

    func testPlainValueIsQuoted() throws {
        XCTAssertEqual(try GraphQLQueryLiteral.string("12"), "\"12\"")
    }

    func testHostileValueStaysInsideOneLiteral() throws {
        let hostile = "1\") { id } } query Other { a(b: \"\n\\"
        let literal = try GraphQLQueryLiteral.string(hostile)

        let decoded = try JSONDecoder().decode(String.self, from: Data(literal.utf8))
        XCTAssertEqual(decoded, hostile)
        XCTAssertFalse(literal.contains("\n"))
    }

    func testOversizedValueIsRejected() throws {
        let limit = GraphQLQueryLiteral.maxUtf8Length
        XCTAssertNoThrow(try GraphQLQueryLiteral.string(String(repeating: "1", count: limit)))
        XCTAssertThrowsError(try GraphQLQueryLiteral.string(String(repeating: "1", count: limit + 1)))
    }

    // MARK: - History query

    func testHistoryQueryEscapesAddressAndUsesIndexerCursors() throws {
        let query = try makeHistoryFactory().prepareQueryForAddress(
            "5Gr\"w",
            filters: Self.allHistoryFilters,
            count: 20,
            transfersCursor: "40",
            stakingsCursor: nil,
            extrinsicCursor: "60"
        )

        XCTAssertTrue(query.contains("{from: {id_eq: \"5Gr\\\"w\"}}"))
        XCTAssertTrue(query.contains("{signer: {id_eq: \"5Gr\\\"w\"}"))
        XCTAssertTrue(query.contains("signer_eq: \"5Gr\\\"w\""))
        XCTAssertTrue(query.contains("transfersConnection(after: \"40\""))
        XCTAssertTrue(query.contains("stakingsConnection(after: null"))
        XCTAssertTrue(query.contains("extrinsicsConnection(after: \"60\""))
    }

    func testHistoryQueryKeepsAHostileCursorInsideItsLiteral() throws {
        let hostile = "1\") { id } evil: transfersConnection(first: 99999) { edges { node { id } } } #"
        let query = try makeHistoryFactory().prepareQueryForAddress(
            "5Grw",
            filters: Self.allHistoryFilters,
            count: 20,
            transfersCursor: hostile,
            stakingsCursor: nil,
            extrinsicCursor: nil
        )

        let literal = try GraphQLQueryLiteral.string(hostile)
        XCTAssertFalse(query.contains("after: \"\(hostile)\""))
        XCTAssertTrue(query.contains("after: \(literal)"))

        // Apart from the escaped literal there is still exactly one transfers selection.
        let withoutCursor = query.replacingOccurrences(of: literal, with: "null")
        XCTAssertEqual(withoutCursor.components(separatedBy: "transfersConnection(").count, 2)
    }

    func testHistoryQueryRejectsAnOversizedCursor() {
        XCTAssertThrowsError(try makeHistoryFactory().prepareQueryForAddress(
            "5Grw",
            filters: Self.allHistoryFilters,
            count: 20,
            transfersCursor: String(repeating: "9", count: GraphQLQueryLiteral.maxUtf8Length + 1),
            stakingsCursor: nil,
            extrinsicCursor: nil
        ))
    }

    // MARK: - Rewards queries

    func testRewardsQueryStartsWithoutACursorAndEscapesTheAddress() throws {
        let fetcher = ReefStakingRewardsFetcher(chain: try Self.reefChain())

        let first = try fetcher.queryString(address: "5Gr\"w", cursor: nil)
        XCTAssertTrue(first.contains("id_eq: \"5Gr\\\"w\""))
        XCTAssertTrue(first.contains("after: null"))
        XCTAssertTrue(first.contains("endCursor"))
        XCTAssertTrue(first.contains("first: \(ReefStakingRewardsFetcher.pageSize)"))

        let next = try fetcher.queryString(address: "5Grw", cursor: "50")
        XCTAssertTrue(next.contains("after: \"50\""))
    }

    func testRewardsAnalyticsQueryAsksForAConnectionByAddress() throws {
        let factory = ReefRewardOperationFactory(url: nil, chain: try Self.reefChain())

        let query = try factory.prepareHistoryRequestForAddress(
            "5Gr\"w",
            startTimestamp: nil,
            endTimestamp: nil
        )

        XCTAssertTrue(query.contains("stakingsConnection(first: 20"))
        XCTAssertTrue(query.contains("id_eq: \"5Gr\\\"w\""))
        XCTAssertTrue(query.contains("edges"))
    }

    // MARK: - Reward pagination

    func testPagesContinueFromTheCursorTheIndexerReturned() async throws {
        var requested: [String?] = []

        let rewards = try await ReefStakingRewardsFetcher.collectPages { cursor in
            requested.append(cursor)
            if cursor == nil {
                return try Self.page(["a", "b"], endCursor: "2", isLast: false)
            }
            return try Self.page(["c"], endCursor: "3", isLast: true)
        }

        XCTAssertEqual(requested, [nil, "2"])
        XCTAssertEqual(rewards.map(\.identifier), ["a", "b", "c"])
    }

    func testRepeatedCursorIsRejected() async throws {
        await assertPaginationFails(.invalidPage) { _ in
            try Self.page(["x\(UUID().uuidString)"], endCursor: "2", isLast: false)
        }
    }

    func testEmptyContinuationPageIsRejected() async throws {
        await assertPaginationFails(.invalidPage) { _ in
            try Self.page([], endCursor: "2", isLast: false)
        }
    }

    func testContinuationWithoutACursorIsRejected() async throws {
        await assertPaginationFails(.invalidPage) { _ in
            try Self.page(["a"], endCursor: nil, isLast: false)
        }
    }

    func testRepeatedRewardIsRejected() async throws {
        var calls = 0
        await assertPaginationFails(.invalidPage) { _ in
            calls += 1
            return try Self.page(["same"], endCursor: "\(calls)", isLast: false)
        }
    }

    func testOversizedPageIsRejected() async throws {
        let ids = (0 ... ReefStakingRewardsFetcher.pageSize).map { "r\($0)" }
        await assertPaginationFails(.invalidPage) { _ in
            try Self.page(ids, endCursor: "51", isLast: true)
        }
    }

    func testEndlessIndexerStopsAtThePageLimit() async throws {
        var calls = 0
        await assertPaginationFails(.limitExceeded) { _ in
            calls += 1
            return try Self.page(["r\(calls)"], endCursor: "\(calls)", isLast: false)
        }
        XCTAssertEqual(calls, ReefStakingRewardsFetcher.maxPages)
    }

    func testSlowIndexerStopsAtTheTimeLimit() async throws {
        var ticks = 0.0
        let now: () -> TimeInterval = {
            defer { ticks += ReefStakingRewardsFetcher.maxDuration / 2 + 1 }
            return ticks
        }
        var calls = 0

        do {
            _ = try await ReefStakingRewardsFetcher.collectPages(now: now) { _ in
                calls += 1
                return try Self.page(["r\(calls)"], endCursor: "\(calls)", isLast: false)
            }
            XCTFail("A slow indexer must not be followed forever")
        } catch {
            XCTAssertEqual(error as? ReefStakingPaginationError, .limitExceeded)
        }
        XCTAssertEqual(calls, 1)
    }

    // MARK: - Node identity

    func testIdentityCheckAcceptsTheReefNetwork() throws {
        let identity = ChainNodeIdentity(genesisHash: "0x" + Self.reefGenesis.uppercased(), addressPrefix: 42, tokenDecimals: 18)

        XCTAssertNoThrow(try ChainNodeIdentityCheck.verify(
            identity,
            expectedGenesisHash: Self.reefGenesis,
            expectedAddressPrefix: 42,
            expectedDecimals: 18
        ))
    }

    func testIdentityCheckRejectsAnotherNetwork() {
        let identity = ChainNodeIdentity(genesisHash: Self.polkadotGenesis, addressPrefix: 42, tokenDecimals: 18)

        XCTAssertThrowsError(try ChainNodeIdentityCheck.verify(
            identity,
            expectedGenesisHash: Self.reefGenesis,
            expectedAddressPrefix: 42,
            expectedDecimals: 18
        )) { XCTAssertEqual($0 as? ChainNodeIdentityError, .genesisMismatch) }
    }

    func testIdentityCheckRejectsAChangedScaleOrPrefix() {
        let changedScale = ChainNodeIdentity(genesisHash: Self.reefGenesis, addressPrefix: 42, tokenDecimals: 12)
        XCTAssertThrowsError(try ChainNodeIdentityCheck.verify(
            changedScale,
            expectedGenesisHash: Self.reefGenesis,
            expectedAddressPrefix: 42,
            expectedDecimals: 18
        )) { XCTAssertEqual($0 as? ChainNodeIdentityError, .decimalsMismatch) }

        let changedPrefix = ChainNodeIdentity(genesisHash: Self.reefGenesis, addressPrefix: 0, tokenDecimals: 18)
        XCTAssertThrowsError(try ChainNodeIdentityCheck.verify(
            changedPrefix,
            expectedGenesisHash: Self.reefGenesis,
            expectedAddressPrefix: 42,
            expectedDecimals: 18
        )) { XCTAssertEqual($0 as? ChainNodeIdentityError, .addressPrefixMismatch) }
    }

    func testIdentityCheckIgnoresPropertiesTheNodeDoesNotReport() {
        let identity = ChainNodeIdentity(genesisHash: Self.reefGenesis, addressPrefix: nil, tokenDecimals: nil)

        XCTAssertNoThrow(try ChainNodeIdentityCheck.verify(
            identity,
            expectedGenesisHash: Self.reefGenesis,
            expectedAddressPrefix: 42,
            expectedDecimals: 18
        ))
    }

    func testSystemPropertiesReadsNumberAndListForms() throws {
        let single = try JSONDecoder().decode(
            SystemProperties.self,
            from: Data(#"{"ss58Format":42,"tokenDecimals":18,"tokenSymbol":"REEF"}"#.utf8)
        )
        XCTAssertEqual(single, SystemProperties(addressPrefix: 42, tokenDecimals: 18))

        let list = try JSONDecoder().decode(
            SystemProperties.self,
            from: Data(#"{"ss58Format":42,"tokenDecimals":[18,12],"tokenSymbol":["REEF","X"]}"#.utf8)
        )
        XCTAssertEqual(list, SystemProperties(addressPrefix: 42, tokenDecimals: 18))

        // The Reef chain spec publishes the prefix as "ss58format".
        let reef = try JSONDecoder().decode(
            SystemProperties.self,
            from: Data(#"{"ss58format":42,"tokenDecimals":18,"tokenSymbol":"REEF"}"#.utf8)
        )
        XCTAssertEqual(reef, SystemProperties(addressPrefix: 42, tokenDecimals: 18))

        let empty = try JSONDecoder().decode(SystemProperties.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, SystemProperties(addressPrefix: nil, tokenDecimals: nil))
    }

    func testOnlyReefTransfersGetAnIdentityCheck() throws {
        let engine = ScriptedRPCEngine()
        let reef = try Self.reefChainAsset()
        let other = try Self.reefChainAsset(chainId: Self.polkadotGenesis)

        XCTAssertNotNil(SendDepencyContainer.chainIdentityVerification(for: reef, connection: engine))
        XCTAssertNil(SendDepencyContainer.chainIdentityVerification(for: other, connection: engine))
    }

    func testTransferCheckPassesForTheReefNode() async throws {
        let engine = ScriptedRPCEngine()
        engine.responses["chain_getBlockHash"] = "\"0x\(Self.reefGenesis)\""
        engine.responses["system_properties"] = #"{"ss58Format":42,"tokenDecimals":18,"tokenSymbol":"REEF"}"#
        let verify = try XCTUnwrap(SendDepencyContainer.chainIdentityVerification(
            for: try Self.reefChainAsset(),
            connection: engine
        ))

        try await verify()
        XCTAssertEqual(Set(engine.calls), ["chain_getBlockHash", "system_properties"])
    }

    func testTransferCheckBlocksANodeServingAnotherNetwork() async throws {
        let engine = ScriptedRPCEngine()
        engine.responses["chain_getBlockHash"] = "\"0x\(Self.polkadotGenesis)\""
        engine.responses["system_properties"] = #"{"ss58Format":42,"tokenDecimals":18}"#

        await assertCheckFails(engine, .genesisMismatch)
    }

    func testTransferCheckBlocksAChangedTokenScale() async throws {
        let engine = ScriptedRPCEngine()
        engine.responses["chain_getBlockHash"] = "\"0x\(Self.reefGenesis)\""
        engine.responses["system_properties"] = #"{"ss58Format":42,"tokenDecimals":12}"#

        await assertCheckFails(engine, .decimalsMismatch)
    }

    func testTransferCheckStillRunsWhenSystemPropertiesAreUnavailable() async throws {
        let engine = ScriptedRPCEngine()
        engine.responses["chain_getBlockHash"] = "\"0x\(Self.reefGenesis)\""
        engine.failures.insert("system_properties")
        let verify = try XCTUnwrap(SendDepencyContainer.chainIdentityVerification(
            for: try Self.reefChainAsset(),
            connection: engine
        ))

        try await verify()
    }

    func testTransferCheckBlocksWhenTheGenesisCannotBeRead() async throws {
        let engine = ScriptedRPCEngine()
        engine.failures.insert("chain_getBlockHash")
        let verify = try XCTUnwrap(SendDepencyContainer.chainIdentityVerification(
            for: try Self.reefChainAsset(),
            connection: engine
        ))

        do {
            try await verify()
            XCTFail("A node whose network cannot be confirmed must not be used for a transfer")
        } catch {
            XCTAssertNil(error as? ChainNodeIdentityError)
        }
    }

    // MARK: - Transfer call by runtime

    func testLegacyReefRuntimeKeepsTheBareAccountDestination() throws {
        let call = try reefTransferCall(metadataName: "westend-metadata")

        XCTAssertEqual(call.args.dest, .indexedString(Self.recipient))
        XCTAssertEqual(call.callName, SubstrateCallPath.defaultTransfer.callName)
    }

    func testReefWithoutARuntimeSnapshotKeepsTheLegacyDestination() throws {
        let call = try reefTransferCall(metadataName: nil)

        XCTAssertEqual(call.args.dest, .indexedString(Self.recipient))
    }

    func testUpgradedReefRuntimeUsesTheStandardTransfer() throws {
        let call = try reefTransferCall(metadataName: "westend-metadata-v14")

        XCTAssertEqual(call.args.dest, .accoundId(Self.recipient))
    }

    // MARK: - Helpers

    private static let recipient = Data(repeating: 7, count: 32)

    private static var allHistoryFilters: [WalletTransactionHistoryFilter] {
        [
            WalletTransactionHistoryFilter(type: .transfer, selected: true),
            WalletTransactionHistoryFilter(type: .reward, selected: true),
            WalletTransactionHistoryFilter(type: .other, selected: true)
        ]
    }

    private func makeHistoryFactory() -> ReefSubsquidHistoryOperationFactory {
        let txStorage: CoreDataRepository<TransactionHistoryItem, CDTransactionHistoryItem> =
            SubstrateDataStorageFacade.shared.createRepository()
        return ReefSubsquidHistoryOperationFactory(txStorage: AnyDataProviderRepository(txStorage))
    }

    private static func page(
        _ identifiers: [String],
        endCursor: String?,
        isLast: Bool
    ) throws -> ReefStakingPageReponse {
        let rewards: [RewardOrSlashData] = try identifiers.map { identifier in
            let json = #"{"amount":"1","timestamp":"2026-08-21T16:25:50.000000Z","id":"\#(identifier)"}"#
            return try JSONDecoder().decode(GiantsquidReward.self, from: Data(json.utf8))
        }
        return ReefStakingPageReponse(result: rewards, isLastPage: isLast, endCursor: endCursor)
    }

    private func assertPaginationFails(
        _ expected: ReefStakingPaginationError,
        file: StaticString = #filePath,
        line: UInt = #line,
        fetchPage: (String?) async throws -> ReefStakingPageReponse
    ) async {
        do {
            _ = try await ReefStakingRewardsFetcher.collectPages(fetchPage: fetchPage)
            XCTFail("Pagination should have failed with \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ReefStakingPaginationError, expected, file: file, line: line)
        }
    }

    private func assertCheckFails(
        _ engine: ScriptedRPCEngine,
        _ expected: ChainNodeIdentityError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            let verify = try XCTUnwrap(SendDepencyContainer.chainIdentityVerification(
                for: try Self.reefChainAsset(),
                connection: engine
            ))
            try await verify()
            XCTFail("The transfer check should have failed with \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ChainNodeIdentityError, expected, file: file, line: line)
        }
    }

    private func reefTransferCall(metadataName: String?) throws -> RuntimeCall<TransferCall> {
        let provider = SnapshotRuntimeProvider()
        if let metadataName {
            let metadata = try RuntimeHelper.createRuntimeMetadata(metadataName)
            let catalog = try RuntimeHelper.createTypeRegistryCatalog(
                from: "runtime-default",
                networkName: "runtime-westend",
                runtimeMetadata: metadata
            )
            provider.snapshot = RuntimeSnapshot(
                typeRegistryCatalog: catalog,
                specVersion: 48,
                txVersion: 4,
                metadata: metadata
            )
        }

        let factory = SubstrateCallFactoryDefault(runtimeService: provider)
        let call = factory.transfer(
            to: Self.recipient,
            amount: 5,
            chainAsset: try Self.reefChainAsset()
        )

        return try XCTUnwrap(call as? RuntimeCall<TransferCall>)
    }

    private static func reefChainAsset(chainId: String = reefGenesis) throws -> ChainAsset {
        let chain = try reefChain(chainId: chainId)
        let asset = try XCTUnwrap(chain.assets.first)
        return ChainAsset(chain: chain, asset: asset)
    }

    /// The Reef entry of the production chain catalog as served on 2026-10-23.
    private static func reefChain(chainId: String = reefGenesis) throws -> ChainModel {
        let json = """
        {
          "disabled": false,
          "chainId": "\(chainId)",
          "name": "Reef Mainnet",
          "ecosystem": "substrate",
          "assets": [
            {
              "id": "55697eb0-ca77-47e3-a436-b05460ab1ead",
              "name": "reef",
              "symbol": "reef",
              "precision": 18,
              "priceId": "reef",
              "icon": "https://raw.githubusercontent.com/soramitsu/shared-features-utils/master/icons/tokens/coloured/REEF.svg",
              "color": "C547CB",
              "isUtility": true,
              "type": "normal",
              "staking": "relaychain"
            }
          ],
          "externalApi": {
            "history": { "type": "reef", "url": "https://squid.subsquid.io/reef-explorer/graphql" },
            "staking": { "type": "reef", "url": "https://squid.subsquid.io/reef-explorer/graphql" },
            "explorers": [
              { "type": "reef", "types": ["transfer", "extrinsic", "account"], "url": "https://reefscan.com/{type}/{value}" }
            ]
          },
          "nodes": [ { "url": "wss://rpc.reefscan.com/ws", "name": "Reef Community node" } ],
          "icon": "https://raw.githubusercontent.com/soramitsu/shared-features-utils/master/icons/chains/white/reefchain.svg",
          "addressPrefix": 42
        }
        """
        return try JSONDecoder().decode(ChainModel.self, from: Data(json.utf8))
    }
}

/// Serves a fixed runtime snapshot (or none) to the call factory.
private final class SnapshotRuntimeProvider: SSFRuntimeCodingService.RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?

    func setup() {}
    func setupHot() {}
    func cleanup() {}

    func readySnapshot() async throws -> RuntimeSnapshot {
        throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        BaseOperation()
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
    }
}

private final class ScriptedRPCEngine: JSONRPCEngine {
    var connectionName: String?
    var url: URL?
    var pendingEngineRequests: [JSONRPCRequest] { [] }

    /// JSON text of the `result` for each method.
    var responses: [String: String] = [:]
    var failures: Set<String> = []

    private let lock = NSLock()
    private var recordedCalls: [String] = []

    var calls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls
    }

    func callMethod<P: Codable, T: Decodable>(
        _ method: String,
        params _: P?,
        options _: JSONRPCOptions,
        completion closure: ((Result<T, Error>) -> Void)?
    ) throws -> UInt16 {
        lock.lock()
        recordedCalls.append(method)
        let failing = failures.contains(method)
        let text = responses[method]
        lock.unlock()

        if failing {
            closure?(.failure(JSONRPCEngineError.clientCancelled))
        } else if let text {
            do {
                closure?(.success(try JSONDecoder().decode(T.self, from: Data(text.utf8))))
            } catch {
                closure?(.failure(error))
            }
        } else {
            closure?(.failure(JSONRPCEngineError.emptyResult))
        }
        return 1
    }

    func subscribe<P: Codable, T: Decodable>(
        _: String,
        params _: P?,
        updateClosure _: @escaping (T) -> Void,
        failureClosure _: @escaping (Error, Bool) -> Void
    ) throws -> UInt16 { 0 }

    func cancelForIdentifier(_: UInt16) {}
    func generateRequestId() -> UInt16 { 1 }
    func addSubscription(_: JSONRPCSubscribing) {}
    func connectIfNeeded() {}
    func disconnectIfNeeded() {}
    func unsubsribe(_: UInt16) throws {}
}

/// Exercises the real Core Data mapper and repository, including address-only caches from an old app.
final class StashNetworkStorageTests: XCTestCase {
    func testSamePrefixNetworksKeepIndependentStashAndControllerRecords() throws {
        let facade = SubstrateStorageTestFacade()
        let factory = SubstrateRepositoryFactory(storageFacade: facade)
        let all = factory.createStashItemRepository(for: nil, chainId: nil)
        let reef = StashItem(stash: "shared-address", controller: "reef-controller", chainId: "reef")
        let ternoa = StashItem(stash: "shared-address", controller: "ternoa-controller", chainId: "ternoa")
        let legacy = StashItem(stash: "shared-address", controller: "legacy-controller")
        try run(all.saveOperation({ [reef, ternoa, legacy] }, { [] }))

        for item in [reef, ternoa] {
            for address in [item.stash, item.controller] {
                let scoped = factory.createStashItemRepository(for: address, chainId: item.chainId)
                XCTAssertEqual(try run(scoped.fetchAllOperation(with: RepositoryFetchOptions())), [item])
            }
        }
        let reefRepository = factory.createStashItemRepository(for: reef.stash, chainId: reef.chainId)
        try run(reefRepository.saveOperation({ [] }, { [reef.identifier] }))
        XCTAssertEqual(Set(try run(all.fetchAllOperation(with: RepositoryFetchOptions())).map(\.identifier)),
                       Set([ternoa.identifier, legacy.identifier]))
    }

    func testLegacyRowsAreNeverAttributedToANewNetwork() throws {
        let factory = SubstrateRepositoryFactory(storageFacade: SubstrateStorageTestFacade())
        let all = factory.createStashItemRepository(for: nil, chainId: nil)
        try run(all.saveOperation({ [StashItem(stash: "shared", controller: "controller")] }, { [] }))
        let scoped = factory.createStashItemRepository(for: "shared", chainId: "reef")
        XCTAssertTrue(try run(scoped.fetchAllOperation(with: RepositoryFetchOptions())).isEmpty)
        XCTAssertNil(try run(all.fetchAllOperation(with: RepositoryFetchOptions())).first?.chainId)
        XCTAssertThrowsError(try StashItem(storedStash: "reef|shared", storedController: "ternoa|controller"))
    }

    func testLiveProviderOnlyDeliversItsNetworksRecord() throws {
        let facade = SubstrateStorageTestFacade()
        let factory = SubstrateRepositoryFactory(storageFacade: facade)
        let reef = StashItem(stash: "shared", controller: "reef-controller", chainId: "reef")
        let ternoa = StashItem(stash: "shared", controller: "ternoa-controller", chainId: "ternoa")
        try run(factory.createStashItemRepository(for: nil, chainId: nil).saveOperation({ [reef, ternoa] }, { [] }))
        let provider = SubstrateDataProviderFactory(facade: facade, operationManager: OperationManager())
            .createStashItemProvider(for: "shared", chainId: "ternoa")
        let observer = NSObject()
        let delivered = expectation(description: "scoped initial read")
        provider.addObserver(observer, deliverOn: .main, executing: { changes in
            XCTAssertEqual(changes.reduceToLastChange(), ternoa)
            delivered.fulfill()
        }, failing: { error in
            XCTFail("Unexpected provider error: \(error)")
            delivered.fulfill()
        }, options: StreamableProviderObserverOptions.substrateSource())
        wait(for: [delivered], timeout: 5)
        provider.removeObserver(observer)
    }

    private func run<T>(_ operation: BaseOperation<T>) throws -> T {
        OperationQueue().addOperations([operation], waitUntilFinished: true)
        return try XCTUnwrap(operation.result).get()
    }
}
