import XCTest
@testable import fearless

final class SupplyConfirmValidationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MultiChainFeaturePolicy.update(.defaultConfig)
    }

    override func tearDown() {
        MultiChainFeaturePolicy.update(.defaultConfig)
        super.tearDown()
    }

    func testValidReviewedAmountsReachFakeInteractorExactlyOnce() throws {
        let fixture = try SupplyConfirmFixture(); fixture.ready()
        fixture.presenter.didTapConfirmButton()
        let submission = try XCTUnwrap(fixture.interactor.submissions.first)
        XCTAssertEqual(fixture.interactor.submissions.count, 1)
        XCTAssertEqual(submission.baseAssetAmount, 2)
        XCTAssertEqual(submission.targetAssetAmount, 4)
    }

    func testMissingFeeCannotSubmit() throws {
        let fixture = try SupplyConfirmFixture()
        fixture.presenter.didTapConfirmButton()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    func testInsufficientNativeFeeBalanceCannotSubmit() throws {
        try assertBlocked {
            $0.presenter.didReceiveAccountInfo(
                result: .success(AccountInfo(ethBalance: 99)),
                for: $0.data.native
            )
        }
    }

    func testInsufficientBaseBalanceCannotSubmit() throws {
        try assertBlocked {
            $0.presenter.didReceiveAccountInfo(
                result: .success(AccountInfo(ethBalance: 1999)),
                for: $0.data.from
            )
        }
    }

    func testInsufficientTargetBalanceCannotSubmit() throws {
        try assertBlocked {
            $0.presenter.didReceiveAccountInfo(
                result: .success(AccountInfo(ethBalance: 39999)),
                for: $0.data.toAsset
            )
        }
    }

    func testMissingBaseAccountCannotSubmit() throws {
        try assertBlocked { $0.presenter.didReceiveAccountInfo(result: .success(nil), for: $0.data.from) }
    }

    func testMissingTargetAccountCannotSubmit() throws {
        try assertBlocked { $0.presenter.didReceiveAccountInfo(result: .success(nil), for: $0.data.toAsset) }
    }

    func testFailedBaseBalanceInvalidatesOldBalance() throws {
        try assertBlocked {
            $0.presenter.didReceiveAccountInfo(result: .failure(CommonError.internal), for: $0.data.from)
        }
    }

    func testFailedTargetBalanceInvalidatesOldBalance() throws {
        try assertBlocked {
            $0.presenter.didReceiveAccountInfo(result: .failure(CommonError.internal), for: $0.data.toAsset)
        }
    }

    func testFailedNativeBalanceInvalidatesOldBalance() throws {
        try assertBlocked {
            $0.presenter.didReceiveAccountInfo(result: .failure(CommonError.internal), for: $0.data.native)
        }
    }

    func testFeeFailureInvalidatesReviewedFee() throws {
        try assertBlocked { $0.presenter.didReceiveFeeError(CommonError.internal) }
    }

    func testDeniedAuthorizationAllowsOnlyAnExplicitRetry() throws {
        let fixture = try SupplyConfirmFixture()
        fixture.ready()
        fixture.authorizer.granted = false
        fixture.presenter.didTapConfirmButton()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
        fixture.authorizer.granted = true
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.authorizer.requests, 2)
        XCTAssertEqual(fixture.interactor.submissions.count, 1)
    }

    func testDuplicateClicksCannotStartConcurrentSubmissions() throws {
        let fixture = try SupplyConfirmFixture(); fixture.ready()
        fixture.presenter.didTapConfirmButton(); fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions.count, 1)
    }

    func testSuccessfulSubmissionCannotBeRepeated() throws {
        let fixture = try SupplyConfirmFixture(); fixture.ready()
        fixture.presenter.didTapConfirmButton()
        fixture.presenter.didReceiveTransactionHash("0x123")
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions.count, 1)
    }

    func testFailedSubmissionCanBeRetriedAfterValidation() throws {
        let fixture = try SupplyConfirmFixture(); fixture.ready()
        fixture.presenter.didTapConfirmButton()
        fixture.presenter.didReceiveSubmitError(error: CommonError.internal)
        fixture.presenter.didTapConfirmButton()
        XCTAssertEqual(fixture.interactor.submissions.count, 2)
    }

    func testNegativeReviewedAmountCannotSubmit() throws {
        let fixture = try SupplyConfirmFixture(baseAmount: -2); fixture.ready()
        fixture.presenter.didTapConfirmButton()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    func testZeroReviewedAmountCannotSubmit() throws {
        let fixture = try SupplyConfirmFixture(baseAmount: 0); fixture.ready()
        fixture.presenter.didTapConfirmButton()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    func testRemotePauseStillBlocksValidSubmission() throws {
        let fixture = try SupplyConfirmFixture(); fixture.ready()
        MultiChainFeaturePolicy.update(FeatureToggleConfig(
            pendulumCaseEnabled: false, nftEnabled: true, polkaswapMutationsEnabled: false
        ))
        fixture.presenter.didTapConfirmButton()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }

    private func assertBlocked(_ update: (SupplyConfirmFixture) -> Void) throws {
        let fixture = try SupplyConfirmFixture(); fixture.ready()
        update(fixture)
        fixture.presenter.didTapConfirmButton()
        XCTAssertTrue(fixture.interactor.submissions.isEmpty)
    }
}
