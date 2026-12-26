import Foundation
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class SelectAssetBuildOwnershipContractTests: XCTestCase {
    func testCancelledOldBuildCannotReplaceNewCatalog() async throws {
        let factory = SelectAssetHeldFactory()
        let fixture = try SelectAssetContractFixture(factory: factory)
        let old = SelectAssetContractFixture.asset("OLD", chain: "Old")
        let current = SelectAssetContractFixture.asset("NEW", chain: "New")
        fixture.presenter.didReceiveChainAssets(result: .success([old]))
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: old)
        await fulfillment(of: [factory.entered], timeout: 2)
        defer { factory.release.signal() }

        let latest = expectation(description: "Current catalog displayed")
        var receivedLatest = false
        fixture.view.onReload = {
            guard !receivedLatest, fixture.symbols() == ["NEW"] else { return }
            receivedLatest = true
            latest.fulfill()
        }
        fixture.presenter.didReceiveChainAssets(result: .success([current]))
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: current)
        await fulfillment(of: [latest], timeout: 2)
        XCTAssertEqual(fixture.symbols(), ["NEW"])

        let obsolete = expectation(description: "Old catalog must not publish")
        obsolete.isInverted = true
        fixture.view.onReload = { if fixture.symbols() == ["OLD"] { obsolete.fulfill() } }
        factory.release.signal()
        await fulfillment(of: [factory.returned], timeout: 2)
        await fulfillment(of: [obsolete], timeout: 0.2)
        fixture.view.onReload = nil
        XCTAssertEqual(fixture.symbols(), ["NEW"])
    }

    func testCurrentHeldBuildStillPublishesAfterRelease() async throws {
        let factory = SelectAssetHeldFactory()
        let fixture = try SelectAssetContractFixture(factory: factory)
        let asset = SelectAssetContractFixture.asset("OLD", chain: "Old")
        let published = expectation(description: "Current held catalog accepted")
        var fulfilled = false
        fixture.view.onReload = {
            guard !fulfilled, fixture.symbols() == ["OLD"],
                  (fixture.presenter.item(at: 0) as? SelectAssetCellViewModel)?.balanceDecimal == 100 else { return }
            fulfilled = true
            published.fulfill()
        }
        fixture.presenter.didReceiveChainAssets(result: .success([asset]))
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 10000)), for: asset)
        await fulfillment(of: [factory.entered], timeout: 2)
        factory.release.signal()
        await fulfillment(of: [published, factory.returned], timeout: 2)
        fixture.view.onReload = nil
        XCTAssertEqual(fixture.symbols(), ["OLD"])
    }
}

final class SelectAssetHeldFactory: SelectAssetViewModelFactoryProtocol {
    let entered = XCTestExpectation(description: "Old build entered")
    let returned = XCTestExpectation(description: "Old factory completed")
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var claimed = false
    private let real = SelectAssetViewModelFactory(assetBalanceFormatterFactory: AssetBalanceFormatterFactory())

    func buildViewModel(
        wallet: MetaAccountModel,
        chainAssets: [ChainAsset],
        accountInfos: [ChainAssetKey: AccountInfo?],
        locale: Locale,
        selectedAssetId: String?
    ) -> [SelectAssetCellViewModel] {
        lock.lock()
        let hold = !claimed && chainAssets.first?.asset.symbol == "OLD" && !accountInfos.isEmpty
        if hold { claimed = true }
        lock.unlock()
        if hold {
            entered.fulfill()
            XCTAssertEqual(release.wait(timeout: .now() + 5), .success, "Test must release held factory")
        }
        let result = real.buildViewModel(
            wallet: wallet, chainAssets: chainAssets, accountInfos: accountInfos,
            locale: locale, selectedAssetId: selectedAssetId
        )
        if hold { returned.fulfill() }
        return result
    }
}
