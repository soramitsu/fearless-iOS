@testable import fearless
import UIKit
import XCTest

actor DemeterListProvider: DemeterRuntimeSnapshotProviding {
    private var pending: [Int: CheckedContinuation<DemeterSnapshot, Error>] = [:]
    private(set) var requestCount = 0
    private var observers: [(Int, CheckedContinuation<Void, Never>)] = []

    func snapshot() async throws -> DemeterSnapshot {
        try await withCheckedThrowingContinuation { continuation in
            let index = requestCount
            requestCount += 1
            pending[index] = continuation
            let ready = observers.filter { $0.0 <= requestCount }
            observers.removeAll { $0.0 <= requestCount }
            ready.forEach { $0.1.resume() }
        }
    }

    func waitForRequests(_ count: Int) async {
        guard requestCount < count else { return }
        await withCheckedContinuation { observers.append((count, $0)) }
    }

    func complete(_ index: Int, with result: Result<DemeterSnapshot, Error>) {
        pending.removeValue(forKey: index)?.resume(with: result)
    }
}

@MainActor
struct DemeterListFixture {
    let display: DemeterDisplayFixture
    let provider = DemeterListProvider()
    let controller: DemeterFarmingViewController
    let window: UIWindow
    let navigation: UINavigationController

    init() throws {
        display = DemeterDisplayFixture(catalogIds: true)
        controller = DemeterFarmingViewController(
            wallet: display.wallet,
            chain: display.chain,
            service: provider
        )
        navigation = UINavigationController(rootViewController: controller)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        controller.loadViewIfNeeded()
        window.layoutIfNeeded()
        navigation.view.layoutIfNeeded()
    }

    func table() throws -> UITableView {
        try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UITableView }.first)
    }

    func activity() throws -> UIActivityIndicatorView {
        try XCTUnwrap(controller.navigationItem.rightBarButtonItem?.customView as? UIActivityIndicatorView)
    }

    func refresh() throws {
        let control = try XCTUnwrap(try table().refreshControl)
        window.layoutIfNeeded()
        control.beginRefreshing()
        XCTAssertTrue(control.isRefreshing, "The scene-attached refresh control must start before testing ownership")
        control.sendActions(for: .valueChanged)
    }

    func content(section: Int, row: Int = 0) throws -> UIListContentConfiguration {
        let table = try table()
        let cell = controller.tableView(table, cellForRowAt: IndexPath(row: row, section: section))
        return try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
    }

    func snapshot(
        pools: [DemeterPool], positions: [DemeterAccountPosition] = [],
        capabilities: DemeterRuntimeCapabilities? = nil
    ) -> DemeterSnapshot {
        DemeterSnapshot(
            pools: pools,
            rewardTokens: [DemeterDisplayFixture.rewardId: display.reward()],
            positions: positions,
            capabilities: capabilities ?? display.capabilities
        )
    }

    func position(
        _ pool: DemeterPool,
        amount: String = "125",
        reward: String = "25000"
    ) -> DemeterAccountPosition {
        DemeterAccountPosition(identity: pool.identity, pooledTokens: amount, rewards: reward)
    }

    func finish(_ index: Int = 0, snapshot: DemeterSnapshot, test: XCTestCase) async {
        await provider.complete(index, with: .success(snapshot))
        await drain(test)
    }

    func fail(_ index: Int = 0, test: XCTestCase) async {
        await provider.complete(index, with: .failure(NSError(domain: "snapshot failed", code: 1)))
        await drain(test)
    }

    private func drain(_ test: XCTestCase) async {
        // Let the completed provider task enqueue and execute its main-actor UI delivery.
        let delivered = XCTestExpectation(description: "main-actor snapshot delivery")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { delivered.fulfill() }
        await test.fulfillment(of: [delivered], timeout: 1)
    }
}
