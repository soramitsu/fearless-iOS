import SSFModels
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PolkamarktScreenFixture {
    let controller: PolkamarktMarketDetailViewController
    let table: UITableView
    var window: UIWindow?

    init(
        probability: String? = "0.25",
        status: String? = "open",
        current: String = "99",
        close: String? = "100",
        liquidity: String = "12.5",
        canTrade: Bool = false,
        historyProbability: String? = nil
    ) throws {
        let market = PolkamarktMarket(
            marketId: "17", conditionId: nil, creator: nil, title: "Will the proposal pass?",
            marketDescription: "Governance outcome", category: "Governance", closeBlock: close,
            liquidityUSD: liquidity, volumeUSD: "4", yesProbability: probability,
            indexedStatus: status, mechanism: nil, runtimeState: nil
        )
        let service = PolkamarktLiveService(
            wallet: AccountGenerator.generateMetaAccount(),
            chain: historyProbability == nil
                ? SendPresenterFixture.chainAsset(chainId: "market-screen", symbol: "XOR", precision: 18).chain
                : PolkamarktProbabilityTransport.chain(),
            runtimeCatalog: PolkamarktScreenCatalog(), accountCapabilityProvider: PolkamarktScreenCapability(),
            indexerTransport: PolkamarktProbabilityTransport(probability: historyProbability ?? "0")
        )
        controller = PolkamarktMarketDetailViewController(
            market: market, currentBlock: current,
            capabilities: PolkamarktRuntimeCapabilities(
                palletAvailable: canTrade, storage: [],
                rpc: canTrade ? ["quoteBuy", "quoteSell", "marketState"] : [],
                calls: canTrade ? ["buy", "sell"] : [], claimablePayoutFieldAvailable: false
            ), service: service
        )
        controller.loadViewIfNeeded()
        table = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
    }

    func cell(_ section: Int, _ row: Int = 0) throws -> UIListContentConfiguration {
        try XCTUnwrap(
            controller.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
                .contentConfiguration as? UIListContentConfiguration
        )
    }

    func waitForHistory() async throws {
        for _ in 0 ..< 300 {
            if try cell(2).text == "Block 42" { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Expected local history to load")
    }

    func attach() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UINavigationController(rootViewController: controller)
        window.makeKeyAndVisible(); self.window = window
    }

    func closeWindow() { window?.isHidden = true; window?.rootViewController = nil; window = nil }
}

private struct PolkamarktScreenCatalog: PolkamarktRuntimeCatalogProviding {
    func markets() async throws -> [PolkamarktRuntimeMarketEntry] { [] }
}

private struct PolkamarktScreenCapability: PolkamarktAccountCapabilityProviding {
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
