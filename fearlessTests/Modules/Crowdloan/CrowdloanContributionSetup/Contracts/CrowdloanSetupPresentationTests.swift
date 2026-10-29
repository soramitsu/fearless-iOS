import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrowdloanSetupPresentationTests: XCTestCase {
    func testSetupPublishesUnknownInputAndRequestsZeroFeeBeforeAnAmountIsEntered() throws {
        let fixture = try CrowdloanSetupFixture()
        fixture.presenter.setup()
        XCTAssertEqual(fixture.input.setups, 1)
        XCTAssertEqual(fixture.input.fees.map(\.amount), [0])
        XCTAssertNil(try XCTUnwrap(fixture.view.fees.last))
        XCTAssertNil(try XCTUnwrap(fixture.view.rewards.last))
        XCTAssertNil(try XCTUnwrap(fixture.view.bonuses.last))
        XCTAssertNil(fixture.view.inputs.last?.decimalAmount)
        XCTAssertTrue(fixture.view.assets.isEmpty)
        XCTAssertTrue(fixture.view.funds.isEmpty)
    }

    func testAssetWaitsForBothLimitsThenShowsPreciseAvailableBalance() throws {
        let fixture = try CrowdloanSetupFixture()
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 9876)))
        fixture.presenter.didReceiveMinimumBalance(result: .success(10))
        XCTAssertTrue(fixture.view.assets.isEmpty)
        fixture.presenter.didReceiveMinimumContribution(result: .success(100))
        let model = try XCTUnwrap(fixture.view.assets.last)
        XCTAssertEqual(model.symbol, "DOT")
        XCTAssertTrue(model.balance?.contains("98.76") == true)
        fixture.presenter.didReceiveAccountInfo(result: .success(nil))
        XCTAssertTrue(fixture.view.assets.last?.balance?.contains("0") == true)
    }

    func testCrowdloanPresentationWaitsForCompleteMetadataAndThenAddsProjectIdentity() throws {
        let fixture = try CrowdloanSetupFixture()
        fixture.presenter.didReceiveCrowdloan(result: .success(try fixture.fund()))
        fixture.presenter.didReceiveBlockNumber(result: .success(100))
        fixture.presenter.didReceiveBlockDuration(result: .success(6000))
        fixture.presenter.didReceiveLeasingPeriod(result: .success(100))
        XCTAssertTrue(fixture.view.funds.isEmpty)
        fixture.presenter.didReceiveLeasingOffset(result: .success(0))
        XCTAssertFalse(try XCTUnwrap(fixture.view.funds.last).title.isEmpty)
        XCTAssertEqual(fixture.dates.periods, [4])
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display()))
        XCTAssertEqual(fixture.view.funds.last?.title, "Project(PRJ)")
        XCTAssertNotNil(fixture.view.funds.last?.learnMore)
    }

    func testAbsoluteAmountRequestsExactAtomicFeeWithoutRewritingUserInput() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        let inputs = fixture.view.inputs.count
        fixture.presenter.updateAmount(Decimal(string: "12.34") ?? 0)
        XCTAssertEqual(fixture.input.fees.last?.amount, 1234)
        XCTAssertEqual(fixture.view.inputs.count, inputs)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        XCTAssertEqual(fixture.view.inputs.count, inputs)
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.last?.amount, Decimal(string: "12.34"))
    }

    func testPercentageUsesBalanceLessFeeAndCurrentFeeUpdatesItsInput() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.selectAmountPercentage(0.5)
        XCTAssertEqual(fixture.view.inputs.last?.decimalAmount, Decimal(string: "49.5"))
        XCTAssertEqual(fixture.input.fees.last?.amount, 4950)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)))
        XCTAssertEqual(fixture.view.inputs.last?.decimalAmount, 49)
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.last?.amount, 49)
    }

    func testPercentageWithFeeAboveBalanceClampsToZeroAndDoesNotRoute() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready(balance: 50)
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.view.inputs.last?.decimalAmount, 0)
        XCTAssertEqual(fixture.input.fees.last?.amount, 0)
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.isEmpty)
    }

    func testSwitchingFromPercentageToAbsoluteStopsFeeDrivenInputReplacement() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.selectAmountPercentage(0.5)
        fixture.presenter.updateAmount(12)
        let count = fixture.view.inputs.count
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 300)))
        XCTAssertEqual(fixture.view.inputs.count, count)
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.last?.amount, 12)
    }

    func testBonusPickerPassesAmountAndReusesSelectedServiceForFeeAndConfirmation() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display()))
        fixture.presenter.presentAdditionalBonuses()
        XCTAssertEqual(fixture.router.bonusRoutes.last?.amount, 10)
        XCTAssertEqual(fixture.router.bonusRoutes.last?.info.paraid, "2000")
        XCTAssertNil(fixture.router.bonusRoutes.last?.existing)
        let bonus = CrowdloanSetupBonus()
        try XCTUnwrap(fixture.router.bonusDelegate).didReceive(bonusService: bonus)
        XCTAssertTrue(fixture.input.fees.last?.bonus === bonus)
        XCTAssertEqual(fixture.input.fees.last?.amount, 1000)
        XCTAssertTrue((fixture.view.bonuses.last ?? nil)?.contains("2") == true)
        fixture.presenter.presentAdditionalBonuses()
        XCTAssertTrue(fixture.router.bonusRoutes.last?.existing === bonus)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)))
        fixture.presenter.proceed()
        XCTAssertTrue(fixture.router.routes.last?.bonus === bonus)
    }

    func testMissingDisplayInformationDoesNotOpenBonusOrLearnMoreAndRemovedInfoClearsRewards() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.presentAdditionalBonuses()
        fixture.presenter.presentLearnMore()
        XCTAssertTrue(fixture.router.bonusRoutes.isEmpty)
        XCTAssertTrue(fixture.router.urls.isEmpty)
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display()))
        XCTAssertTrue((fixture.view.rewards.last ?? nil)?.contains("20") == true)
        fixture.presenter.didReceiveDisplayInfo(result: .success(nil))
        XCTAssertNil(try XCTUnwrap(fixture.view.rewards.last))
        XCTAssertNil(try XCTUnwrap(fixture.view.bonuses.last))
    }

    func testLearnMoreUsesProjectURLAndRequiresAttachedView() throws {
        let fixture = try CrowdloanSetupFixture()
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display()))
        fixture.presenter.presentLearnMore()
        XCTAssertEqual(fixture.router.urls.map(\.absoluteString), ["https://example.invalid/project"])
        fixture.presenter.view = nil
        fixture.presenter.presentLearnMore()
        XCTAssertEqual(fixture.router.urls.count, 1)
    }

    func testDisplayWithoutCustomFlowShowsRewardButNoBonusEvenWithService() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready()
        fixture.presenter.didReceive(bonusService: CrowdloanSetupBonus())
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display(flow: nil)))
        XCTAssertTrue((fixture.view.rewards.last ?? nil)?.contains("20") == true)
        XCTAssertNil(try XCTUnwrap(fixture.view.bonuses.last))
    }

    func testLocalizationRefreshRequiresLoadedViewAndPreservesAmountAndFeeRequests() throws {
        let fixture = try CrowdloanSetupFixture()
        try fixture.ready(amount: 12)
        let requests = fixture.input.fees.count
        let funds = fixture.view.funds.count
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.funds.count, funds)
        fixture.view.loadViewIfNeeded()
        fixture.locale.selectedLocalization = "ja"
        XCTAssertEqual(fixture.view.funds.count, funds + 1)
        XCTAssertEqual(fixture.view.inputs.last?.decimalAmount, 12)
        XCTAssertEqual(fixture.input.fees.count, requests)
    }

    func testFailedInitialMetadataLogsWithoutInventingAReadyScreenAndCanRecover() throws {
        let fixture = try CrowdloanSetupFixture()
        fixture.presenter.didReceiveCrowdloan(result: .failure(fixture.failure))
        fixture.presenter.didReceiveDisplayInfo(result: .failure(fixture.failure))
        fixture.presenter.didReceiveAccountInfo(result: .failure(fixture.failure))
        fixture.presenter.didReceiveBlockNumber(result: .failure(fixture.failure))
        fixture.presenter.didReceiveBlockDuration(result: .failure(fixture.failure))
        fixture.presenter.didReceiveLeasingPeriod(result: .failure(fixture.failure))
        fixture.presenter.didReceiveLeasingOffset(result: .failure(fixture.failure))
        fixture.presenter.didReceiveMinimumBalance(result: .failure(fixture.failure))
        fixture.presenter.didReceiveMinimumContribution(result: .failure(fixture.failure))
        XCTAssertEqual(fixture.logger.errors.count, 9)
        XCTAssertTrue(fixture.view.funds.isEmpty)
        XCTAssertTrue(fixture.view.assets.isEmpty)
        try fixture.ready()
        fixture.presenter.proceed()
        XCTAssertEqual(fixture.router.routes.count, 1)
    }
}
