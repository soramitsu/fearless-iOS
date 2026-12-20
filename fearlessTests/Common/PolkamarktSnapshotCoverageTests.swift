import SSFModels
import XCTest
@testable import fearless

final class PolkamarktSnapshotCoverageTests: XCTestCase {
    func testSnapshotAppliesAuthoritativeRuntimeMarketState() async throws {
        let snapshot = try await service(
            runtime: SnapshotCatalog(result: .success([entry()])),
            transport: SnapshotTransport(),
            withRPC: true
        ).snapshot()
        XCTAssertEqual(snapshot.markets.first?.liquidityUSD, "0")
        XCTAssertEqual(snapshot.markets.first?.runtimeState?.dpmCollateral, "12")
        XCTAssertEqual(snapshot.markets.first?.yesProbability, "0.75")
    }

    func testNoConfiguredEndpointsReturnsEmptySnapshotWithoutHTTP() async throws {
        let transport = SnapshotTransport()
        let service = service(transport: transport)
        let snapshot = try await service.snapshot()
        XCTAssertTrue(snapshot.markets.isEmpty)
        XCTAssertEqual(snapshot.currentBlock, "")
        XCTAssertTrue(transport.methods.isEmpty)
    }

    func testRuntimeOnlyCatalogWorksWithoutIndexer() async throws {
        let runtime = SnapshotCatalog(result: .success([entry()]))
        let snapshot = try await service(runtime: runtime).snapshot()
        XCTAssertEqual(snapshot.markets.map(\.marketId), ["7"])
        XCTAssertEqual(snapshot.markets.first?.title, "Question")
        XCTAssertEqual(runtime.calls, 1)
    }

    func testRuntimeFailureIsNotMisreportedAsAnEmptySuccessfulCatalog() async {
        let runtime = SnapshotCatalog(result: .failure(URLError(.notConnectedToInternet)))
        do {
            _ = try await service(runtime: runtime).snapshot()
            XCTFail("An unavailable sole source must not appear as an empty catalog")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testRuntimeCancellationIsPropagated() async {
        let runtime = SnapshotCatalog(result: .failure(CancellationError()))
        do {
            _ = try await service(runtime: runtime).snapshot()
            XCTFail("Cancellation must escape the snapshot")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testAlreadyCancelledSnapshotDoesNotStartAnyRead() async {
        let transport = SnapshotTransport()
        let runtime = SnapshotCatalog(result: .success([entry()]))
        let value = service(runtime: runtime, transport: transport, withRPC: true)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await value.snapshot()
        }
        do {
            _ = try await task.value
            XCTFail("Already cancelled work must not execute reads")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(runtime.calls, 0)
        XCTAssertTrue(transport.methods.isEmpty)
    }

    func testHeaderNetworkFailureKeepsIndependentRuntimeCatalog() async throws {
        let transport = SnapshotTransport()
        transport.headerError = URLError(.notConnectedToInternet)
        let snapshot = try await service(
            runtime: SnapshotCatalog(result: .success([entry()])),
            transport: transport,
            withRPC: true
        ).snapshot()
        XCTAssertEqual(snapshot.currentBlock, "")
        XCTAssertEqual(snapshot.markets.count, 1)
        // Without the current height the market cannot be shown as open, even with a close block.
        XCTAssertNotEqual(snapshot.markets.first?.displayStatus(currentBlock: snapshot.currentBlock), .open)
        XCTAssertTrue(transport.methods.contains("chain_getHeader"))
    }

    func testHeaderCancellationDoesNotContinueWithTheRuntime() async {
        let transport = SnapshotTransport()
        transport.headerError = CancellationError()
        let runtime = SnapshotCatalog(result: .success([entry()]))
        do {
            _ = try await service(runtime: runtime, transport: transport, withRPC: true).snapshot()
            XCTFail("A cancelled header read must stop the snapshot")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(runtime.calls, 0)
    }

    func testIndexerFailureFallsBackToAvailableRuntimeMarkets() async throws {
        let transport = SnapshotTransport()
        transport.indexerError = URLError(.badServerResponse)
        let value = service(
            runtime: SnapshotCatalog(result: .success([entry()])),
            transport: transport,
            withIndexer: true
        )
        let snapshot = try await value.snapshot()
        XCTAssertEqual(snapshot.markets.map(\.marketId), ["7"])
    }

    func testIndexerCancellationCannotBeHiddenByRuntimeFallback() async {
        let transport = SnapshotTransport()
        transport.indexerError = URLError(.cancelled)
        do {
            _ = try await service(
                runtime: SnapshotCatalog(result: .success([entry()])),
                transport: transport,
                withIndexer: true
            ).snapshot()
            XCTFail("A cancelled indexer read must not become a successful snapshot")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .cancelled)
        }
    }

    func testEmptySourcesPreserveIndexerFailure() async {
        let transport = SnapshotTransport()
        transport.indexerError = URLError(.badServerResponse)
        do {
            _ = try await service(transport: transport, withIndexer: true).snapshot()
            XCTFail("Expected unavailable catalog")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .badServerResponse)
        }
    }

    func testRPCHeaderAndCapabilitiesAreRetained() async throws {
        let snapshot = try await service(transport: SnapshotTransport(), withRPC: true).snapshot()
        XCTAssertEqual(snapshot.currentBlock, "42")
        XCTAssertTrue(snapshot.capabilities.hasRPC("marketState"))
    }

    func testAbsentIndexerActivityFailsExplicitlyAndOptionalReadsAreEmpty() async {
        let value = service()
        do {
            _ = try await value.indexedActivityResult()
            XCTFail("Missing indexer must fail")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("unavailable"))
        }
        let activity = await value.indexedActivity()
        let history = await value.history(marketId: "7")
        let positions = await value.positions()
        XCTAssertTrue(activity.positions.isEmpty)
        XCTAssertTrue(activity.trades.isEmpty)
        XCTAssertTrue(history.isEmpty)
        XCTAssertTrue(positions.isEmpty)
    }

    func testEndpointConversionPreservesQueryAndConvertsWebsocketPath() {
        for (input, expected) in [
            ("wss://rpc.invalid/public-ws?key=one", "https://rpc.invalid/public?key=one"),
            ("ws://rpc.invalid/ws", "http://rpc.invalid/ws"),
            ("https://rpc.invalid/rpc", "https://rpc.invalid/rpc"),
            ("http://rpc.invalid/rpc", "http://rpc.invalid/rpc")
        ] {
            XCTAssertEqual(
                PolkamarktEndpointResolver.rpcHTTPURL(for: chain(nodes: [input]))?.absoluteString,
                expected
            )
        }
    }

    func testEndpointRejectsMissingAndUnsupportedSchemes() {
        XCTAssertNil(PolkamarktEndpointResolver.rpcHTTPURL(for: chain()))
        XCTAssertNil(PolkamarktEndpointResolver.rpcHTTPURL(for: chain(nodes: ["ftp://rpc.invalid"])))
    }

    func testEndpointChoiceIsStableAndSelectedNodeTakesPrecedence() throws {
        let model = chain(nodes: ["wss://b.invalid", "wss://a.invalid"])
        XCTAssertEqual(PolkamarktEndpointResolver.rpcHTTPURL(for: model)?.host, "a.invalid")
        let selected = ChainNodeModel(
            url: try XCTUnwrap(URL(string: "wss://selected.invalid")),
            name: "selected",
            apikey: nil
        )
        XCTAssertEqual(
            PolkamarktEndpointResolver.rpcHTTPURL(for: model.replacingSelectedNode(selected))?.host,
            "selected.invalid"
        )
    }
}

private extension PolkamarktSnapshotCoverageTests {
    func service(
        runtime: SnapshotCatalog = SnapshotCatalog(result: .success([])),
        transport: SnapshotTransport = SnapshotTransport(),
        withRPC: Bool = false,
        withIndexer: Bool = false
    ) -> PolkamarktLiveService {
        PolkamarktLiveService(
            wallet: AccountGenerator.generateMetaAccount(),
            chain: chain(
                nodes: withRPC ? ["https://rpc.invalid"] : [],
                indexer: withIndexer
            ),
            runtimeCatalog: runtime,
            accountCapabilityProvider: SnapshotCapability(),
            rpcTransport: transport,
            indexerTransport: transport
        )
    }

    func chain(nodes: [String] = [], indexer: Bool = false) -> ChainModel {
        let history = indexer ? ChainModel.BlockExplorer(
            type: "subquery",
            url: URL(string: "https://indexer.invalid")!
        ) : nil
        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: "snapshot-coverage",
            parentId: nil,
            paraId: nil,
            name: "Snapshot",
            xcm: nil,
            nodes: Set(nodes
                .map { ChainNodeModel(url: URL(string: $0)!, name: $0, apikey: nil) }),
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: ChainModel.ExternalApiSet(history: history),
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    func entry() -> PolkamarktRuntimeMarketEntry {
        PolkamarktRuntimeMarketEntry(
            marketId: "7",
            conditionId: nil,
            creator: nil,
            closeBlock: "100",
            status: "open",
            mechanism: nil,
            question: "Question",
            category: "Other"
        )
    }
}

private final class SnapshotCatalog: PolkamarktRuntimeCatalogProviding {
    let result: Result<[PolkamarktRuntimeMarketEntry], Error>
    var calls = 0
    init(result: Result<[PolkamarktRuntimeMarketEntry], Error>) {
        self.result = result
    }

    func markets() async throws -> [PolkamarktRuntimeMarketEntry] {
        calls += 1
        return try result.get()
    }
}

private struct SnapshotCapability: PolkamarktAccountCapabilityProviding {
    func accountCapability() async -> PolkamarktAccountCapability {
        PolkamarktAccountCapability(
            hasSoraAccount: false,
            collateralAssetKey: nil,
            feeAssetKey: nil,
            collateralSpendable: nil,
            feeSpendable: nil
        )
    }
}

private final class SnapshotTransport: PolkamarktHTTPTransport {
    var headerError: Error?
    var indexerError: Error?
    var methods: [String] = []
    func post(_ body: Data, to url: URL) async throws -> Data {
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        if url.host == "indexer.invalid" {
            if let indexerError {
                throw indexerError
            }
            return try JSONSerialization.data(withJSONObject: ["data": ["markets": ["nodes": []]]])
        }
        let method = request["method"] as? String ?? ""
        methods.append(method)
        if method == "chain_getHeader", let headerError {
            throw headerError
        }
        let result: [String: Any]
        switch method {
        case "chain_getHeader": result = ["number": "0x2a"]
        case "rpc_methods": result = ["methods": ["polkamarkt_marketState"]]
        case "polkamarkt_marketState":
            result = ["marketId": "7", "dpmCollateral": "12", "impliedYesProbabilityBps": "7500"]
        default: throw URLError(.unsupportedURL)
        }
        return try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": result])
    }
}
