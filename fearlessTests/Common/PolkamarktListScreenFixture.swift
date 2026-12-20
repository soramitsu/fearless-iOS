import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PolkamarktListScreenFixture {
    let controller: PolkamarktMarketListViewController
    let navigation: UINavigationController
    let table: UITableView

    init(
        entries: [PolkamarktRuntimeMarketEntry]? = nil,
        initial: String? = nil,
        indexedProbability: String? = nil
    ) throws {
        let service = PolkamarktLiveService(
            wallet: AccountGenerator.generateMetaAccount(),
            // A market is listed as open only when the node reports the current height.
            chain: (indexedProbability == nil
                ? SendPresenterFixture.chainAsset(chainId: "market-list-screen", symbol: "XOR", precision: 18).chain
                : PolkamarktProbabilityTransport.chain())
                .replacingNodes([ChainNodeModel(url: PolkamarktListHeaderTransport.node, name: "SORA", apikey: nil)]),
            runtimeCatalog: PolkamarktListCatalog(entries: entries ?? [
                Self.entry("17", "Alpha governance", "Governance"),
                Self.entry("18", "Beta sports", "Sports"),
                Self.entry("19", "Final question", "Governance", status: "Resolved")
            ]), accountCapabilityProvider: PolkamarktListCapability(),
            rpcTransport: PolkamarktListHeaderTransport(),
            indexerTransport: PolkamarktProbabilityTransport(probability: indexedProbability ?? "0")
        )
        controller = PolkamarktMarketListViewController(service: service, marketId: initial)
        navigation = UINavigationController(rootViewController: controller)
        controller.loadViewIfNeeded()
        table = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
    }

    static func entry(
        _ id: String, _ title: String, _ category: String,
        status: String = "Open", close: String = "10"
    ) -> PolkamarktRuntimeMarketEntry {
        PolkamarktRuntimeMarketEntry(
            marketId: id, conditionId: nil, creator: nil, closeBlock: close, status: status,
            mechanism: nil, question: title, category: category
        )
    }

    func cell(_ section: Int = 0, _ row: Int = 0) throws -> UIListContentConfiguration {
        try XCTUnwrap(
            controller.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
                .contentConfiguration as? UIListContentConfiguration
        )
    }

    func waitForLoaded() async throws {
        for _ in 0 ..< 300 {
            if try cell().text != "Loading markets…" { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Market list did not complete its local read")
    }

    func search(_ query: String?) throws {
        let search = try XCTUnwrap(controller.navigationItem.searchController)
        search.searchBar.text = query
        controller.updateSearchResults(for: search)
    }
}

private struct PolkamarktListCatalog: PolkamarktRuntimeCatalogProviding {
    let entries: [PolkamarktRuntimeMarketEntry]
    func markets() async throws -> [PolkamarktRuntimeMarketEntry] { entries }
}

private struct PolkamarktListCapability: PolkamarktAccountCapabilityProviding {
    func accountCapability() async -> PolkamarktAccountCapability {
        PolkamarktAccountCapability(
            hasSoraAccount: false, collateralAssetKey: nil, feeAssetKey: nil,
            collateralSpendable: nil, feeSpendable: nil
        )
    }
}

/// The SORA node: current block 5, below the fixtures' close block 10, and no Polkamarkt RPC methods.
private struct PolkamarktListHeaderTransport: PolkamarktHTTPTransport {
    static let node = URL(string: "https://sora-rpc.invalid")!

    func post(_ body: Data, to url: URL) async throws -> Data {
        XCTAssertEqual(url, Self.node)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let result: [String: Any]
        switch request["method"] as? String {
        case "chain_getHeader": result = ["number": "0x5"]
        case "rpc_methods": result = ["methods": [String]()]
        default: throw URLError(.unsupportedURL)
        }
        return try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": result])
    }
}

struct PolkamarktProbabilityTransport: PolkamarktHTTPTransport {
    let probability: String
    static func chain() -> ChainModel {
        ChainModel(
            rank: nil, disabled: false, chainId: "probability-screen", parentId: nil, paraId: nil,
            name: "Probability", xcm: nil, nodes: [], addressPrefix: 0, types: nil, icon: nil, options: nil,
            externalApi: ChainModel.ExternalApiSet(history: ChainModel.BlockExplorer(
                type: "subquery", url: URL(string: "https://probability.invalid")!
            )), selectedNode: nil, customNodes: nil, iosMinAppVersion: nil, identityChain: nil
        )
    }

    func post(_ body: Data, to _: URL) async throws -> Data {
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try XCTUnwrap(request["query"] as? String)
        let key = query.contains("marketSnapshots") ? "marketSnapshots" : "markets"
        let node = ["id": "17", "marketId": "17", "title": "Alpha governance", "category": "Governance",
                    "closeBlock": "10", "status": "open", "probability": probability, "blockHeight": "42"]
        return try JSONSerialization.data(withJSONObject: ["data": [key: ["edges": [["node": node]]]]])
    }
}
