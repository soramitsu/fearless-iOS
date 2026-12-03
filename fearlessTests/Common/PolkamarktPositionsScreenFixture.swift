import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PolkamarktPositionsScreenFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let controller: PolkamarktPositionsViewController
    let transport: PolkamarktPositionsScreenTransport

    init(positions: [[String: String]]? = nil, trades: [[String: String]]? = nil) {
        transport = PolkamarktPositionsScreenTransport(
            positions: positions ?? [Self.position()], trades: trades ?? [Self.trade()]
        )
        let chain = ChainModel(
            rank: nil, disabled: false, chainId: "positions-screen", parentId: nil, paraId: nil,
            name: "Positions", xcm: nil, nodes: [], addressPrefix: 0, types: nil, icon: nil,
            options: nil,
            externalApi: ChainModel.ExternalApiSet(history: ChainModel.BlockExplorer(
                type: "subquery", url: URL(string: "https://indexer.invalid")!
            )), selectedNode: nil, customNodes: nil, iosMinAppVersion: nil, identityChain: nil
        )
        let service = PolkamarktLiveService(
            wallet: wallet, chain: chain,
            runtimeCatalog: EmptyPolkamarktRuntimeCatalogProvider(), indexerTransport: transport
        )
        controller = PolkamarktPositionsViewController(service: service)
        controller.loadViewIfNeeded()
    }

    static func position(shares: String = "1500000000000000000", status: String = "open") -> [String: String] {
        ["id": "position", "marketId": "17", "outcome": "yes", "shares": shares,
         "netCollateralPaid": "2000000000000000000", "status": status]
    }

    static func trade(block: String = "15", side: String = "buy") -> [String: String] {
        ["id": "trade-\(block)", "marketId": "17", "side": side, "outcome": "no",
         "collateral": "2000000000000000000", "sharesOut": "3000000000000000000",
         "fee": "250000000000000000", "blockNumber": block]
    }

    func cell(_ section: Int, _ row: Int = 0) throws -> UIListContentConfiguration {
        try XCTUnwrap(controller.tableView(
            controller.tableView, cellForRowAt: IndexPath(row: row, section: section)
        ).contentConfiguration as? UIListContentConfiguration)
    }

    func waitForContent(section: Int = 0, text: String = "Market #17 · YES") async throws {
        for _ in 0 ..< 300 {
            if try cell(section).text == text { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Expected indexed content: \(text)")
    }
}

actor PolkamarktPositionsScreenTransport: PolkamarktHTTPTransport {
    let positions: [[String: String]]
    let trades: [[String: String]]
    private(set) var accounts: [String] = []

    init(positions: [[String: String]], trades: [[String: String]]) {
        self.positions = positions
        self.trades = trades
    }

    func post(_ body: Data, to _: URL) async throws -> Data {
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let query = try XCTUnwrap(request["query"] as? String)
        let variables = try XCTUnwrap(request["variables"] as? [String: Any])
        accounts.append(try XCTUnwrap(variables["account"] as? String))
        let key = query.contains("accountPositions") ? "accountPositions" : "trades"
        let values = key == "accountPositions" ? positions : trades
        return try JSONSerialization.data(withJSONObject: ["data": [key: ["edges": values.map { ["node": $0] }]]])
    }
}
