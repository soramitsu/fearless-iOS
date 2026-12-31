import SSFUtils
import XCTest
@testable import fearless

final class RewardDestInteractorFeeTests: XCTestCase {
    func testFeeWaitsForBothStashAndSigningAccountThenBuildsRealSetPayeeCall() throws {
        let fixture = RewardDestInteractorFixture()
        fixture.interactor.estimateFee(rewardDestination: .restake)
        XCTAssertTrue(fixture.fee.requests.isEmpty)
        try fixture.bind(); XCTAssertTrue(fixture.fee.requests.isEmpty)
        try fixture.completeAccounts(1, result: .success([fixture.other]))
        let request = try XCTUnwrap(fixture.fee.requests.first)
        let builder = SelectConfirmBuilder()
        XCTAssertTrue(try request.builder(builder) === builder)
        XCTAssertEqual(builder.calls, ["set_payee"])
    }

    func testInvalidPayoutAddressReportsCallConstructionFailureWithoutFeeRequest() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind(); fixture.installService()
        fixture.interactor.estimateFee(rewardDestination: .payout(account: "not-an-address"))
        XCTAssertTrue(fixture.fee.requests.isEmpty)
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.fees.last).get())
    }

    func testRestakePayeeReportsRestakeWithoutWalletLookup() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind(); fixture.installService()
        fixture.interactor.handlePayee(
            result: .success(.staked),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        let destination = try XCTUnwrap(fixture.output.destinations.last).get()
        XCTAssertEqual(destination?.accountAddress, .restake)
        XCTAssertEqual(fixture.accountOperations.count, 2); XCTAssertEqual(fixture.fee.requests.count, 1)
    }

    func testSoraLegacyRestakeIsPresentedAsStashPayout() throws {
        let fixture = RewardDestInteractorFixture(sora: true); XCTAssertTrue(fixture.asset.chain.isSora)
        try fixture.bind(); fixture.installService()
        fixture.interactor.handlePayee(
            result: .success(.staked),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        try fixture.completeAccounts(2, result: .success([fixture.wallet]))
        XCTAssertEqual(
            try XCTUnwrap(fixture.output.destinations.last).get()?.payoutAccount?.walletId,
            fixture.wallet.metaId
        )
    }

    func testKnownControllerPayeeResolvesItsWallet() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind()
        fixture.interactor.handlePayee(
            result: .success(.controller),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        try fixture.completeAccounts(2, result: .success([fixture.other]))
        XCTAssertEqual(
            try XCTUnwrap(fixture.output.destinations.last).get()?.payoutAccount?.walletId,
            fixture.other.metaId
        )
    }

    func testUnknownAndFailedPayeeLookupKeepTheExternalPayoutAddress() throws {
        for failed in [false, true] {
            let fixture = RewardDestInteractorFixture(); try fixture.bind()
            let address = try XCTUnwrap(fixture.account(fixture.other).toAddress())
            fixture.interactor.handlePayee(
                result: .success(.address(address)),
                accountId: Data(),
                chainId: fixture.asset.chain.chainId
            )
            try fixture.completeAccounts(2, result: failed ? .failure(fixture.failure) : .success([]))
            XCTAssertEqual(try XCTUnwrap(fixture.output.addresses.last).get(), .payout(account: address))
        }
    }

    func testMissingPayeeAndPayeeFailureProduceErrorsWithoutEstimating() throws {
        let fixture = RewardDestInteractorFixture()
        fixture.interactor.handlePayee(
            result: .success(.staked),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.destinations.last).get())
        try fixture.bind()
        fixture.interactor.handlePayee(
            result: .success(nil),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.destinations.last).get())
        fixture.interactor.handlePayee(
            result: .failure(fixture.failure),
            accountId: Data(),
            chainId: fixture.asset.chain.chainId
        )
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.destinations.last).get())
        XCTAssertTrue(fixture.fee.requests.isEmpty)
    }

    func testCurrentFeeSuccessAndFailureAreForwarded() throws {
        let fixture = RewardDestInteractorFixture(); try fixture.bind(); fixture.installService()
        fixture.interactor.estimateFee(rewardDestination: .restake)
        let id = try XCTUnwrap(fixture.fee.requests.last?.id)
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)), for: id)
        XCTAssertEqual(try XCTUnwrap(fixture.output.fees.last).get().fee, "123")
        fixture.interactor.didReceiveFee(result: .failure(fixture.failure), for: id)
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.fees.last).get())
    }
}
