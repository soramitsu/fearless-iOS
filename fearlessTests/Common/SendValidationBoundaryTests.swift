import BigInt
@testable import fearless
import XCTest

final class SendValidationBoundaryTests: XCTestCase {
    func testUtilityBalanceMustCoverAmountAndFeeIncludingExactBoundary() {
        let fixture = SendValidationFixture()
        for (values, expected): ([Decimal?], String?) in [
            ([10, 1, 9], nil), ([10, 1, 10], "error"), ([nil, 1, 1], "error"),
            ([10, nil, 1], "error"), ([10, 0, 10], nil)
        ] {
            fixture.check(fixture.factory.canPayFeeAndAmount(
                balanceType: .utility(balance: values[0]), feeAndTip: values[1],
                sendAmount: values[2], locale: fixture.locale
            ), expected)
        }
    }

    func testTokenBalanceAndNativeFeeBalanceAreCheckedIndependently() {
        let fixture = SendValidationFixture()
        for (values, expected): ([Decimal?], String?) in [
            ([10, 2, 2, 10], nil), ([10, 1, 2, 10], "error"), ([9, 2, 2, 10], "error"),
            ([nil, 2, 2, 1], "error"), ([10, nil, 2, 1], "error"), ([10, 2, nil, 1], "error")
        ] {
            fixture.check(fixture.factory.canPayFeeAndAmount(
                balanceType: .orml(balance: values[0], utilityBalance: values[1]), feeAndTip: values[2],
                sendAmount: values[3], locale: fixture.locale
            ), expected)
        }
    }

    func testMissingFeeRequestsRefreshAndKnownZeroFeeIsAccepted() {
        let fixture = SendValidationFixture()
        var refreshes = 0
        fixture.check(
            fixture.factory.has(fee: nil, locale: fixture.locale, onError: { refreshes += 1 }),
            "error"
        )
        fixture.check(fixture.factory.has(fee: 0, locale: fixture.locale, onError: { refreshes += 1 }), nil)
        XCTAssertEqual(refreshes, 1)
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testFeeRefreshStillRunsAfterTheViewIsReleased() {
        let fixture = SendValidationFixture()
        fixture.factory.view = nil
        var refreshes = 0
        fixture.check(
            fixture.factory.has(fee: nil, locale: fixture.locale, onError: { refreshes += 1 }),
            "error"
        )
        XCTAssertEqual(refreshes, 1)
        XCTAssertTrue(fixture.presenter.messages.isEmpty)
    }

    func testExistentialDepositAcceptsExactRemainingBalance() {
        let fixture = SendValidationFixture()
        fixture.check(fixture.deposit(spending: 9), nil)
        XCTAssertTrue(fixture.presenter.actions.isEmpty)
    }

    func testExistentialProceedResumesValidationExactlyOnce() throws {
        let fixture = SendValidationFixture()
        var proceeds = 0
        var completed = 0
        let runner = DataValidationRunner(validators: [fixture.deposit(proceed: { proceeds += 1 })])
        runner.runValidation { completed += 1 }
        XCTAssertEqual(completed, 0)
        let action = try XCTUnwrap(fixture.presenter.actions.first?.handler)
        action()
        action()
        XCTAssertEqual(proceeds, 1)
        XCTAssertEqual(completed, 1)
    }

    func testExistentialCancelDoesNotResumeOrAllowALaterProceed() throws {
        let fixture = SendValidationFixture()
        var proceeds = 0
        var cancellations = 0
        var completed = 0
        let runner = DataValidationRunner(validators: [fixture.deposit(
            proceed: { proceeds += 1 }, cancel: { cancellations += 1 }
        )])
        runner.runValidation { completed += 1 }
        let proceed = try XCTUnwrap(fixture.presenter.actions.first?.handler)
        let cancel = try XCTUnwrap(fixture.presenter.actions.last?.handler)
        cancel()
        cancel()
        proceed()
        XCTAssertEqual(cancellations, 1)
        XCTAssertEqual(proceeds, 0)
        XCTAssertEqual(completed, 0)
    }

    func testExistentialMaximumSelectsOnceWithoutConfirmingOldAmount() throws {
        let fixture = SendValidationFixture()
        var maximums = 0
        var completed = 0
        let runner = DataValidationRunner(validators: [fixture.deposit(maximum: { maximums += 1 })])
        runner.runValidation { completed += 1 }
        let action = try XCTUnwrap(fixture.presenter.actions.dropFirst().first?.handler)
        action()
        action()
        XCTAssertEqual(maximums, 1)
        XCTAssertEqual(completed, 0)
    }

    func testBlockingExistentialErrorDoesNotAlsoOfferProceed() {
        let fixture = SendValidationFixture()
        fixture.check(fixture.deposit(canProceed: false), "warning")
        XCTAssertTrue(fixture.presenter.actions.isEmpty)
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testExplicitSendAllAllowsDustOnlyWhenProceedIsPermitted() {
        let fixture = SendValidationFixture()
        fixture.check(fixture.deposit(sendAll: true), nil)
        fixture.check(fixture.deposit(canProceed: false, sendAll: true), "warning")
        XCTAssertTrue(fixture.presenter.actions.isEmpty)
    }

    func testDestinationAmountMustReachExistentialDeposit() {
        let fixture = SendValidationFixture()
        for (amount, expected): (Decimal, String?) in [(0, "warning"), (1, nil), (2, nil)] {
            fixture.check(fixture.factory.destinationExistentialDepositIsNotViolated(
                willReceived: amount, minimumBalance: 1, locale: fixture.locale, chainAsset: fixture.asset
            ), expected)
        }
        XCTAssertEqual(fixture.presenter.messages.count, 1)
    }

    func testUnrelatedBridgeRouteDoesNotWarnAboutFeeDeduction() {
        let fixture = SendValidationFixture()
        fixture.check(fixture.factory.soraBridgeAmountLessFeeViolated(
            originCHainId: "unrelated", destChainId: "other", amount: 0, fee: 2, locale: fixture.locale
        ), nil)
        XCTAssertTrue(fixture.presenter.messages.isEmpty)
    }

    func testUnknownBridgeFeeOrDestinationRequiresAcknowledgement() throws {
        let fixture = SendValidationFixture()
        for (destination, fee): (String?, Decimal?) in [(nil, 1), ("other", nil)] {
            fixture.check(fixture.factory.soraBridgeAmountLessFeeViolated(
                originCHainId: "unrelated", destChainId: destination, amount: 1,
                fee: fee, locale: fixture.locale
            ), "warning")
        }
        try XCTUnwrap(fixture.presenter.actions.first?.handler)()
        XCTAssertEqual(fixture.delegate.completions, 1)
    }
}

struct SendValidationFixture {
    let presenter = StakingValidatorPresenter()
    let view = StakingValidatorView()
    let delegate = StakingValidatorDelegate()
    let factory: SendDataValidatingFactory
    let locale = Locale(identifier: "en")
    let asset = SendPresenterFixture.chainAsset(chainId: "relay", symbol: "DOT", precision: 2)

    init() {
        factory = SendDataValidatingFactory(presentable: presenter)
        factory.view = view
        view.onPresent = { [weak presenter] text in presenter?.messages.append(text) }
    }

    func deposit(
        spending: Decimal = 10, canProceed: Bool = true, sendAll: Bool = false,
        proceed: @escaping () -> Void = {}, maximum: @escaping () -> Void = {},
        cancel: @escaping () -> Void = {}
    ) -> DataValidating {
        factory.exsitentialDepositIsNotViolated(
            spending: spending, balance: 10, minimumBalance: 1, chainAsset: asset,
            locale: locale, canProceedIfViolated: canProceed, sendAllEnabled: sendAll,
            proceedAction: proceed, setMaxAction: maximum, cancelAction: cancel
        )
    }

    func check(
        _ validator: DataValidating,
        _ expected: String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let actual = validator.validate(notifying: delegate).map { value -> String in
            switch value {
            case .error: "error"
            case .warning: "warning"
            }
        }
        XCTAssertEqual(actual, expected, file: file, line: line)
    }
}
