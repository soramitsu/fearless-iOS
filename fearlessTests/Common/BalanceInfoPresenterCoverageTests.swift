import BigInt
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

final class BalanceInfoPresenterCoverageTests: XCTestCase {
    func testLoadingConnectsInteractorAndShowsPendingState() throws {
        let fixture = try BalancePresenterFixture()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertEqual(fixture.view.models.count, 1)
        XCTAssertNil(fixture.view.models.last.flatMap { $0 })
    }

    func testReceivedBalancesRenderTheSelectedAsset() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        flush()
        XCTAssertEqual(fixture.view.models.last.flatMap { $0 }?.balanceString, "12.340 TOK")
    }

    func testFailedRefreshDoesNotInventAZeroBalance() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        flush()
        let count = fixture.view.models.count
        fixture.presenter.didReceiveWalletBalancesResult(.failure(URLError(.timedOut)))
        flush()
        XCTAssertEqual(fixture.view.models.count, count)
        XCTAssertEqual(fixture.view.models.last.flatMap { $0 }?.balanceString, "12.340 TOK")
    }

    func testReceivedLocksRefreshesTheDetailsAvailability() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        flush()
        XCTAssertEqual(fixture.view.models.last.flatMap { $0 }?.infoButtonEnabled, false)
        fixture.presenter.didReceiveBalanceLocks(result: .success([]))
        flush()
        XCTAssertEqual(fixture.view.models.last.flatMap { $0 }?.infoButtonEnabled, true)
    }

    func testClearedLocksDisablesPreviouslyAvailableDetails() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveBalanceLocks(result: .success([]))
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        flush()
        XCTAssertEqual(fixture.view.models.last.flatMap { $0 }?.infoButtonEnabled, true)
        fixture.presenter.didReceiveBalanceLocks(result: .success(nil))
        flush()
        XCTAssertEqual(fixture.view.models.last.flatMap { $0 }?.infoButtonEnabled, false)
    }

    func testReplacingAssetClearsThePreviousVisibleBalanceWhileFetching() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        flush()
        let other = SendPresenterFixture.chainAsset(chainId: "other", symbol: "OTHER", precision: 4)
        fixture.presenter.replace(infoType: .chainAsset(wallet: fixture.data.wallet, chainAsset: other))
        XCTAssertEqual(fixture.interactor.fetches, 1)
        XCTAssertNil(fixture.view.models.last.flatMap { $0 })
    }

    func testQueuedPreviousBalanceCannotReplaceTheNewLoadingState() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        fixture.presenter.replace(infoType: .wallet(wallet: AccountGenerator.generateMetaAccount()))
        flush()
        XCTAssertNil(fixture.view.models.last.flatMap { $0 })
    }

    func testReplacingWalletDoesNotReusePreviousLockAvailability() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveBalanceLocks(result: .success([]))
        let replacement = BalanceInfoFixture()
        fixture.presenter.replace(infoType: .chainAsset(
            wallet: replacement.wallet,
            chainAsset: replacement.asset
        ))
        fixture.presenter.didReceiveWalletBalancesResult(.success(try replacement.balances(amounts: [(
            replacement.asset,
            1
        )])))
        flush()
        XCTAssertEqual(fixture.view.models.last.flatMap { $0 }?.infoButtonEnabled, false)
    }

    func testSelectedWalletEventPreservesPresentationModeAndRequestsRefresh() throws {
        let fixture = try BalancePresenterFixture()
        let wallet = AccountGenerator.generateMetaAccount()
        let types: [BalanceInfoType] = [
            .wallet(wallet: fixture.data.wallet),
            .networkManagement(wallet: fixture.data.wallet),
            .chainAsset(wallet: fixture.data.wallet, chainAsset: fixture.data.asset),
            .chainAssets(chainAssets: [fixture.data.asset], wallet: fixture.data.wallet)
        ]
        for type in types {
            fixture.interactor.balanceInfoType = type
            fixture.presenter.processSelectedAccountChanged(event: SelectedAccountChanged(account: wallet))
            XCTAssertEqual(fixture.interactor.balanceInfoType.wallet.metaId, wallet.metaId)
            switch (type, fixture.interactor.balanceInfoType) {
            case (.wallet, .wallet), (.networkManagement, .networkManagement): break
            case let (.chainAsset(_, old), .chainAsset(_, new)): XCTAssertEqual(old, new)
            case let (.chainAssets(old, _), .chainAssets(new, _)): XCTAssertEqual(old, new)
            default: XCTFail("Changing the wallet must preserve the requested header mode")
            }
        }
        XCTAssertEqual(fixture.interactor.fetches, 4)
    }

    func testSelectedWalletEventClearsPreviousWalletAmount() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        flush()
        fixture.presenter
            .processSelectedAccountChanged(event: SelectedAccountChanged(account: AccountGenerator
                    .generateMetaAccount()))
        flush()
        XCTAssertNil(fixture.view.models.last.flatMap { $0 })
    }

    func testLocaleChangeReformatsTheAlreadyLoadedBalance() throws {
        let fixture = try BalancePresenterFixture()
        fixture.presenter.didReceiveWalletBalancesResult(.success(try fixture.data.balances(amounts: [(
            fixture.data.asset,
            1234
        )])))
        flush()
        fixture.presenter.localizationManager = try XCTUnwrap(LocalizationManager(localization: "de"))
        fixture.presenter.applyLocalization()
        flush()
        XCTAssertTrue(fixture.view.models.last.flatMap { $0 }?.balanceString.contains("12,34") == true)
    }
}

private extension BalanceInfoPresenterCoverageTests {
    func flush() {
        let drained = expectation(description: "Balance bindings delivered")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
    }
}

struct BalancePresenterFixture {
    let data = BalanceInfoFixture()
    let presenter: BalanceInfoPresenter
    let view = BalancePresenterView()
    let interactor: BalancePresenterInteractor

    init() throws {
        interactor = BalancePresenterInteractor(type: .chainAsset(
            wallet: data.wallet,
            chainAsset: data.asset
        ))
        presenter = BalanceInfoPresenter(
            balanceInfoViewModelFactoryProtocol: data.factory, interactor: interactor,
            router: BalancePresenterRouter(), logger: Logger.shared,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")),
            eventCenter: EventCenter()
        )
        presenter.didLoad(view: view)
    }
}

final class BalancePresenterView: UIViewController, BalanceInfoViewInput {
    var models: [BalanceInfoViewModel?] = []
    func didReceiveViewModel(_ viewModel: BalanceInfoViewModel?) {
        models.append(viewModel)
    }
}

final class BalancePresenterRouter: BalanceInfoRouterInput {}

final class BalancePresenterInteractor: BalanceInfoInteractorInput {
    var balanceInfoType: BalanceInfoType
    var setups = 0
    var fetches = 0
    init(type: BalanceInfoType) {
        balanceInfoType = type
    }

    func setup(with _: BalanceInfoInteractorOutput) {
        setups += 1
    }

    func fetchBalanceInfo() {
        fetches += 1
    }
}
