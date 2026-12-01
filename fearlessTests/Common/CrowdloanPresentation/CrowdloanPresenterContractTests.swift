import BigInt
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class CrowdloanPresenterContractTests: XCTestCase {
    func testSetupStartsOneSubscriptionSetup() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.setup()
        XCTAssertEqual(f.interactor.setups, 1); XCTAssertEqual(f.interactor.refreshes, 0)
    }

    func testRefreshWithoutChainRestartsSetupAndShowsLoading() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.refresh(shouldReset: true)
        XCTAssertEqual(f.interactor.setups, 1); XCTAssertEqual(f.view.lastState, "loading")
    }

    func testRefreshWithSelectedChainUsesRefresh() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.refresh(shouldReset: true)
        XCTAssertEqual(f.interactor.refreshes, 1); XCTAssertEqual(f.interactor.setups, 0); XCTAssertEqual(f.view.lastState, "loading")
    }

    func testRefreshWithoutResetRetainsVisibleListWhileWaiting() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.refresh(shouldReset: false)
        XCTAssertEqual(f.view.lastState, "loaded"); XCTAssertEqual(f.interactor.refreshes, 1)
    }

    func testRefreshDropsOldCrowdloansBeforeMetadataUpdates() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.refresh(shouldReset: true)
        let count = f.factory.infos.count; f.presenter.didReceiveBlockNumber(result: .success(150))
        XCTAssertEqual(f.factory.infos.count, count); XCTAssertEqual(f.view.lastState, "loading")
    }

    func testOnlineAndOfflineAreForwardedToSubscriptions() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.becomeOnline(); f.presenter.putOffline()
        XCTAssertEqual(f.interactor.online, 1); XCTAssertEqual(f.interactor.offline, 1)
    }

    func testChainSelectionPassesCurrentChainAndPresenterDelegate() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.selectChain()
        XCTAssertEqual(f.router.selected.last, "relay"); XCTAssertTrue(f.router.delegate === f.presenter)
    }

    func testChainSelectionBeforeDataHasNoSelectedChain() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.selectChain()
        XCTAssertEqual(f.router.selected.count, 1); XCTAssertNil(f.router.selected[0])
    }

    func testWikiUsesConfiguredURL() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.selectWiki(); XCTAssertEqual(f.router.urls, [f.wiki])
    }

    func testWikiWithoutViewDoesNotPresent() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.view = nil; f.presenter.selectWiki(); XCTAssertTrue(f.router.urls.isEmpty)
    }

    func testSelectingActiveFundRoutesItsParaId() throws {
        let f = try CrowdloanPresentationFixture(); try f.load([CrowdloanPresentationFixture.fund(7)])
        try f.presenter.selectViewModel(XCTUnwrap(f.loaded().active?.crowdloans.first)); XCTAssertEqual(f.router.contributions, [7])
    }

    func testSelectedChainFailureShowsError() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.didReceiveSelectedChain(result: .failure(CrowdloanPresentationError.unavailable))
        XCTAssertEqual(f.view.lastState, "error"); XCTAssertTrue(f.view.chains.isEmpty)
    }

    func testChainWithoutUtilityAssetShowsError() throws {
        let f = try CrowdloanPresentationFixture(); let chain = SendPresenterFixture.chainAsset(chainId: "no-utility", symbol: "TOK", precision: 2, utility: false).chain
        f.presenter.didReceiveSelectedChain(result: .success(chain)); XCTAssertEqual(f.view.lastState, "error"); XCTAssertTrue(f.view.chains.isEmpty)
    }

    func testAccountBalanceUsesSpendableValueAndAssetPrecision() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.didReceiveSelectedChain(result: .success(f.chain))
        f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(nonce: 0, consumers: 0, providers: 0, data: AccountData(free: 1000, reserved: 50, frozen: 250))))
        XCTAssertEqual(f.factory.balances.last, 750); XCTAssertTrue(f.view.chains.last?.balance.contains("7.5") == true)
    }

    func testBalanceBeforeChainIsUsedWhenChainArrives() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 125)))
        XCTAssertTrue(f.view.chains.isEmpty); f.presenter.didReceiveSelectedChain(result: .success(f.chain))
        XCTAssertTrue(f.view.chains.last?.balance.contains("1.25") == true)
    }

    func testConfirmedMissingAccountDisplaysZeroBalance() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.didReceiveAccountInfo(result: .success(nil)); f.presenter.didReceiveSelectedChain(result: .success(f.chain))
        XCTAssertEqual(f.factory.balances.last, 0)
    }

    func testUnresolvedBalanceIsNotPresentedAsConfirmedZero() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.didReceiveSelectedChain(result: .success(f.chain))
        XCTAssertEqual(f.view.chains.last?.balance, ""); XCTAssertFalse(f.factory.balances.isEmpty); let balance: BigUInt? = f.factory.balances.last ?? nil; XCTAssertNil(balance)
    }

    func testFailedBalanceIsNotPresentedAsConfirmedZero() throws {
        let f = try CrowdloanPresentationFixture(); f.presenter.didReceiveSelectedChain(result: .success(f.chain)); f.presenter.didReceiveAccountInfo(result: .failure(CrowdloanPresentationError.unavailable))
        XCTAssertEqual(f.view.chains.last?.balance, ""); XCTAssertFalse(f.factory.balances.isEmpty); let balance: BigUInt? = f.factory.balances.last ?? nil; XCTAssertNil(balance)
    }

    func testAllDependenciesProduceRealActiveAndCompletedSections() throws {
        let f = try CrowdloanPresentationFixture(); try f.load([CrowdloanPresentationFixture.fund(1), CrowdloanPresentationFixture.fund(2, end: 99)])
        let model = try f.loaded(); XCTAssertEqual(model.active?.crowdloans.map(\.paraId), [1]); XCTAssertEqual(model.completed?.crowdloans.map(\.paraId), [2]); XCTAssertEqual(model.tokenSymbol, "DOT")
    }

    func testEmptyFundsProduceEmptyState() throws {
        let f = try CrowdloanPresentationFixture(); try f.load([]); XCTAssertEqual(f.view.lastState, "empty")
    }

    func testFailedFundsProduceErrorState() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.didReceiveCrowdloans(result: .failure(CrowdloanPresentationError.unavailable)); XCTAssertEqual(f.view.lastState, "error")
    }

    func testMissingMetadataKeepsListPending() throws {
        for missing in ["display", "block", "duration", "period", "offset", "contributions", "lease"] {
            let f = try CrowdloanPresentationFixture(); f.presenter.didReceiveSelectedChain(result: .success(f.chain)); f.supplyMetadata(except: missing)
            try f.presenter.didReceiveCrowdloans(result: .success([CrowdloanPresentationFixture.fund(1)]))
            XCTAssertTrue(f.view.states.isEmpty, missing); XCTAssertTrue(f.factory.infos.isEmpty, missing)
        }
    }

    func testDisplayInfoFailureStillShowsOnChainFunds() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.didReceiveDisplayInfo(result: .failure(CrowdloanPresentationError.unavailable))
        XCTAssertEqual(try f.loaded().active?.crowdloans.first?.content.title, "1"); XCTAssertNil(f.factory.infos.last?.displayInfo)
    }

    func testBlockDurationFailureProducesError() throws {
        try metadataFailure("duration")
    }

    func testLeasingPeriodFailureProducesError() throws {
        try metadataFailure("period")
    }

    func testLeasingOffsetFailureProducesError() throws {
        try metadataFailure("offset")
    }

    func testContributionFailureProducesError() throws {
        try metadataFailure("contributions")
    }

    func testLeaseFailureProducesError() throws {
        try metadataFailure("lease")
    }

    func testNilBlockClearsReadinessUntilReplacementArrives() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.didReceiveBlockNumber(result: .success(nil))
        let count = f.factory.infos.count; try f.presenter.didReceiveCrowdloans(result: .success([CrowdloanPresentationFixture.fund(3)])); XCTAssertEqual(f.factory.infos.count, count)
        f.presenter.didReceiveBlockNumber(result: .success(101)); XCTAssertEqual(try f.loaded().active?.crowdloans.map(\.paraId), [3])
    }

    func testUpdatedBlockMovesExpiredFundIntoCompletedSection() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.didReceiveBlockNumber(result: .success(200))
        XCTAssertNil(try f.loaded().active); XCTAssertEqual(try f.loaded().completed?.crowdloans.map(\.paraId), [1])
    }

    func testCancelledChainSelectionDoesNotResetVisibleData() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.chainSelection(view: f.selector, didCompleteWith: nil)
        XCTAssertTrue(f.interactor.saved.isEmpty); XCTAssertEqual(f.view.lastState, "loaded")
    }

    func testNewChainSelectionClearsEveryReadDependency() throws {
        for missing in ["display", "block", "duration", "period", "offset", "contributions", "lease"] {
            let f = try CrowdloanPresentationFixture(); try f.load(); let other = SendPresenterFixture.chainAsset(chainId: "other", symbol: "KSM", precision: 2).chain
            f.presenter.chainSelection(view: f.selector, didCompleteWith: other); f.supplyMetadata(except: missing)
            try f.presenter.didReceiveCrowdloans(result: .success([CrowdloanPresentationFixture.fund(2)]))
            XCTAssertEqual(f.view.lastState, "loading", missing); XCTAssertEqual(f.interactor.saved.map(\.chainId), ["other"])
        }
    }

    func testNewChainSelectionDoesNotReusePreviousBalance() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 999)))
        let other = SendPresenterFixture.chainAsset(chainId: "other", symbol: "KSM", precision: 2).chain
        f.presenter.chainSelection(view: f.selector, didCompleteWith: other)
        XCTAssertEqual(f.view.chains.last?.networkName, "other"); XCTAssertFalse(f.view.chains.last?.balance.contains("9.99") == true)
    }

    func testLocalizationRebuildsReadyPresentation() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); let count = f.factory.infos.count; f.presenter.applyLocalization()
        XCTAssertEqual(f.factory.infos.count, count + 1); XCTAssertEqual(try f.loaded().active?.crowdloans.map(\.paraId), [1])
    }

    func testLocalizationBeforeViewSetupDoesNotPublish() throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); f.view.isSetup = false
        let count = f.view.states.count; f.presenter.applyLocalization(); XCTAssertEqual(f.view.states.count, count)
    }

    private func metadataFailure(_ field: String) throws {
        let f = try CrowdloanPresentationFixture(); try f.load(); let error = CrowdloanPresentationError.unavailable
        switch field {
        case "duration": f.presenter.didReceiveBlockDuration(result: .failure(error))
        case "period": f.presenter.didReceiveLeasingPeriod(result: .failure(error))
        case "offset": f.presenter.didReceiveLeasingOffset(result: .failure(error))
        case "contributions": f.presenter.didReceiveContributions(result: .failure(error))
        default: f.presenter.didReceiveLeaseInfo(result: .failure(error))
        }
        XCTAssertEqual(f.view.lastState, "error", field)
    }
}
