import BigInt
import SoraFoundation
import XCTest
@testable import fearless

@MainActor
final class PoolCreatePresenterStateTests: XCTestCase {
    func testLoadWiresOutputAndPublishesEmptyNameAmountRolesAndPendingFee() throws {
        let fixture = try PoolCreateContractFixture()
        XCTAssertEqual(fixture.input.setups, 1)
        XCTAssertTrue(fixture.input.output === fixture.presenter)
        XCTAssertEqual(fixture.input.estimates.count, 1)
        XCTAssertEqual(fixture.input.estimates.last?.amount, 0)
        XCTAssertEqual(fixture.view.names.last?.inputHandler.value, "")
        XCTAssertFalse(try XCTUnwrap(fixture.view.amounts.last).isValid)
        XCTAssertNil(fixture.view.latestFee)
        XCTAssertEqual(fixture.view.models.last?.depositor, "depositor")
    }

    func testInitialAbsoluteAmountReachesRealInputAndAtomicFeeEstimate() throws {
        let fixture = try PoolCreateContractFixture(amount: Decimal(string: "12.34"))
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, Decimal(string: "12.34"))
        XCTAssertEqual(fixture.input.estimates.last?.amount, 1234)
    }

    func testEachRoleRoutesItsOwnContextAndPresenterCallback() throws {
        let fixture = try PoolCreateContractFixture()
        fixture.presenter.nominatorDidTapped()
        fixture.presenter.bouncerDidTapped()
        fixture.presenter.rootDidTapped()
        XCTAssertEqual(fixture.router.tags, [0, 1, 2])
        XCTAssertEqual(fixture.router.outputs.count, 3)
        XCTAssertTrue(fixture.router.outputs.allSatisfy { $0 === fixture.presenter })
    }

    func testRoleSelectionsRemainIndependentOfTheDepositor() throws {
        let fixture = try PoolCreateContractFixture()
        for (tag, name) in [(0, "nom"), (1, "bounce"), (2, "root")] {
            fixture.presenter.selectedWallet(
                PoolCreateContractFixture.wallet(name, byte: UInt8(tag + 2)),
                for: tag
            )
        }
        let model = try XCTUnwrap(fixture.view.models.last)
        XCTAssertEqual(model.depositor, "depositor")
        XCTAssertEqual(model.naminator, "nom")
        XCTAssertEqual(model.bouncer, "bounce")
        XCTAssertEqual(model.root, "root")
    }

    func testUnknownRoleContextCannotPublishOrReplaceASelection() throws {
        let fixture = try PoolCreateContractFixture()
        let count = fixture.view.models.count
        fixture.presenter.selectedWallet(PoolCreateContractFixture.wallet("other", byte: 2), for: 99)
        XCTAssertEqual(fixture.view.models.count, count)
        XCTAssertEqual(fixture.view.models.last?.root, "depositor")
    }

    func testBackDismissesExactlyOnce() throws {
        let fixture = try PoolCreateContractFixture()
        fixture.presenter.backDidTapped()
        XCTAssertEqual(fixture.router.dismissals, 1)
        XCTAssertTrue(fixture.router.confirmations.isEmpty)
    }

    func testAbsentMembershipDoesNotPresentAnExitAlert() throws {
        let fixture = try PoolCreateContractFixture()
        fixture.presenter.didReceivePoolMember(nil)
        fixture.flush()
        XCTAssertTrue(fixture.router.alerts.isEmpty)
    }

    func testExistingMembershipPresentsTheRealCancelableExitAlert() throws {
        let fixture = try PoolCreateContractFixture()
        fixture.presenter.didReceivePoolMember(try PoolMainModelFixture().member())
        fixture.flush()
        let alert = try XCTUnwrap(fixture.router.alerts.last)
        XCTAssertEqual(
            alert.title,
            R.string.localizable.stakingPoolCreateMissingNameTitle(preferredLanguages: ["en"])
        )
        XCTAssertEqual(alert.actions.count, 1)
        try XCTUnwrap(alert.actions.first?.handler)()
        XCTAssertEqual(fixture.router.dismissals, 1)
    }

    func testLastPoolIdentityRefreshesBothDisplayAndEstimate() throws {
        let fixture = try PoolCreateContractFixture()
        fixture.presenter.didReceiveLastPoolId(22)
        XCTAssertEqual(fixture.view.models.last?.poolId, 23)
        XCTAssertEqual(fixture.input.estimates.last?.poolId, 22)
        fixture.presenter.didReceiveLastPoolId(nil)
        XCTAssertNil(fixture.view.models.last?.poolId)
        XCTAssertNil(fixture.input.estimates.last?.poolId)
    }

    func testAbsoluteEditingRefreshesFeeWithoutReplacingTheEditingModel() throws {
        let fixture = try PoolCreateContractFixture()
        let count = fixture.view.amounts.count
        fixture.presenter.updateAmount(Decimal(1234) / 100)
        XCTAssertEqual(fixture.input.estimates.last?.amount, 1234)
        XCTAssertEqual(fixture.view.amounts.count, count)
        XCTAssertEqual(fixture.view.assets.last?.symbol, "DOT")
    }

    func testPercentageUsesBalanceLessFeeAndExistentialDeposit() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(fee: 200)
        fixture.presenter.selectAmountPercentage(0.5)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, Decimal(string: "48.5"))
        XCTAssertEqual(fixture.input.estimates.last?.amount, 4850)
    }

    func testPercentageNeverCreatesNegativeAmountWhenCostsExceedBalance() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(balance: 100, fee: 200)
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 0)
        XCTAssertEqual(fixture.input.estimates.last?.amount, 0)
        XCTAssertFalse(try XCTUnwrap(fixture.view.amounts.last).isValid)
    }

    func testNewFeeRecalculatesAnExistingPercentageInput() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.selectAmountPercentage(1)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 98)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 300)))
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 96)
    }

    func testNewFeeDoesNotOverwriteAnAbsoluteAmount() throws {
        let fixture = try PoolCreateContractFixture(amount: 10)
        try fixture.ready()
        let count = fixture.view.amounts.count
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 300)))
        XCTAssertEqual(fixture.view.amounts.count, count)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 10)
    }

    func testDepositRefreshKeepsPercentageDisplayAndEstimatedAmountInAgreement() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.selectAmountPercentage(1)
        fixture.presenter.didReceive(existentialDepositResult: .success(200))
        XCTAssertEqual(fixture.input.estimates.last?.amount, 9700)
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 97)
    }

    func testBalanceRefreshUpdatesAnExistingPercentageSelection() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.selectAmountPercentage(1)
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 20000)))
        XCTAssertEqual(fixture.view.amounts.last?.decimalAmount, 198)
    }

    func testFeeFailureClearsThePreviouslyDisplayedFee() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        XCTAssertNotNil(fixture.view.latestFee)
        fixture.presenter.didReceiveFee(result: .failure(fixture.failure))
        XCTAssertNil(fixture.view.latestFee)
        XCTAssertEqual(fixture.logger.errors.count, 1)
    }

    func testFeeCanRecoverAfterAnInitialFailure() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(fee: nil)
        fixture.presenter.didReceiveFee(result: .failure(fixture.failure))
        XCTAssertNil(fixture.view.latestFee)
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)))
        XCTAssertNotNil(fixture.view.latestFee)
        XCTAssertEqual(fixture.view.latestFee?.amount, fixture.balanceFactory.balanceFromPrice(
            Decimal(123) / 100, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "en")).amount)
    }

    func testLocaleRefreshReformatsAnAlreadyDisplayedFee() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready(fee: 123)
        fixture.locale.selectedLocalization = "de"
        fixture.presenter.applyLocalization()
        XCTAssertEqual(fixture.view.latestFee?.amount, fixture.balanceFactory.balanceFromPrice(
            Decimal(123) / 100, priceData: nil, usageCase: .detailsCrypto
        ).value(for: Locale(identifier: "de")).amount)
    }

    func testMissingAccountPublishesZeroBalanceWithoutInventingAPrice() throws {
        let fixture = try PoolCreateContractFixture()
        try fixture.ready()
        fixture.presenter.didReceiveAccountInfo(result: .success(nil))
        let model = try XCTUnwrap(fixture.view.assets.last)
        XCTAssertEqual(Decimal(string: try XCTUnwrap(model.balance), locale: Locale(identifier: "en")), 0)
        XCTAssertNil(model.price)
        XCTAssertNil(model.iconViewModel)
    }
}
