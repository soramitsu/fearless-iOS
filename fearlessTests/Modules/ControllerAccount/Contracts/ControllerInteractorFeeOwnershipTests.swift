import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ControllerInteractorFeeOwnershipTests: XCTestCase {
    func testFeeRequestBuildsTheRealSetControllerCall() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.estimateFee(for: f.account(f.other))
        XCTAssertEqual(f.calls.controllers, try [f.address(f.other)])
        let request = try XCTUnwrap(f.fee.requests.last); let builder = SelectConfirmBuilder()
        XCTAssertTrue(try request.builder(builder) === builder); XCTAssertEqual(builder.calls, ["set_controller"])
    }

    func testCallConstructionFailureIsPublishedWithoutFeeRequest() throws {
        let f = try ControllerInteractorFixture(); f.calls.failure = f.failure
        try f.interactor.estimateFee(for: f.account())
        XCTAssertTrue(f.fee.requests.isEmpty)
        XCTAssertThrowsError(try XCTUnwrap(f.output.fees.last).get()) { XCTAssertEqual($0 as NSError, f.failure) }
    }

    func testBuilderFailurePropagatesToTheFeeExecutor() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.estimateFee(for: f.account()); let builder = SelectConfirmBuilder(); builder.failure = f.failure
        XCTAssertThrowsError(try XCTUnwrap(f.fee.requests.last).builder(builder)) { XCTAssertEqual($0 as NSError, f.failure) }
        XCTAssertTrue(builder.calls.isEmpty)
    }

    func testCurrentFeeSuccessAndFailureReachPresenter() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.estimateFee(for: f.account()); let id = try XCTUnwrap(f.fee.requests.last?.id)
        f.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 456)), for: id)
        XCTAssertEqual(try XCTUnwrap(f.output.fees.last).get().fee, "456")
        f.interactor.didReceiveFee(result: .failure(f.failure), for: id)
        XCTAssertThrowsError(try XCTUnwrap(f.output.fees.last).get())
    }

    func testDistinctControllerIdsDoNotShareFeeCacheEvenWhenNamesMatch() throws {
        let f = try ControllerInteractorFixture(); let a = try f.account(); let b = try f.account(f.other)
        let renamed = fearless.ChainAccountResponse(
            chainId: b.chainId,
            accountId: b.accountId,
            publicKey: b.publicKey,
            name: a.name,
            cryptoType: b.cryptoType,
            addressPrefix: b.addressPrefix,
            isEthereumBased: b.isEthereumBased,
            isChainAccount: b.isChainAccount,
            walletId: b.walletId
        )
        f.interactor.estimateFee(for: a); f.interactor.estimateFee(for: renamed)
        XCTAssertEqual(f.fee.requests.count, 2)
        XCTAssertNotEqual(f.fee.requests[0].id, f.fee.requests[1].id)
    }

    func testSupersededFeeSuccessCannotReplaceTheCurrentControllerEstimate() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.estimateFee(for: f.account()); let old = try XCTUnwrap(f.fee.requests.last?.id)
        try f.interactor.estimateFee(for: f.account(f.other)); let current = try XCTUnwrap(f.fee.requests.last?.id)
        f.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)), for: current)
        f.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 900)), for: old)
        XCTAssertEqual(f.output.fees.count, 1); XCTAssertEqual(try XCTUnwrap(f.output.fees.last).get().fee, "200")
    }

    func testSupersededFeeFailureCannotReplaceTheCurrentControllerEstimate() throws {
        let f = try ControllerInteractorFixture()
        try f.interactor.estimateFee(for: f.account()); let old = try XCTUnwrap(f.fee.requests.last?.id)
        try f.interactor.estimateFee(for: f.account(f.other)); let current = try XCTUnwrap(f.fee.requests.last?.id)
        f.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)), for: current)
        f.interactor.didReceiveFee(result: .failure(f.failure), for: old)
        XCTAssertEqual(f.output.fees.count, 1); XCTAssertEqual(try XCTUnwrap(f.output.fees.last).get().fee, "200")
    }

    func testDeletedStashRejectsOutstandingControllerLookup() throws {
        let f = try ControllerInteractorFixture(); try f.bind()
        try f.interactor.handleStashItem(result: .success(nil), for: f.address())
        let outputsAfterDeletion = f.output.controllers.count
        try f.completeAccounts(1, result: .success([f.other]))
        XCTAssertEqual(f.output.controllers.count, outputsAfterDeletion); XCTAssertTrue(f.fee.requests.isEmpty)
    }

    func testReplacedStashRejectsPreviousStashLookupAndItsSigningContext() throws {
        let f = try ControllerInteractorFixture(); try f.bind(); try f.bind(reversed: true)
        try f.completeAccounts(2, result: .success([f.other]))
        let requests = f.fee.requests.count
        try f.completeAccounts(0, result: .success([f.wallet]))
        XCTAssertEqual(f.output.stashes.count, 1)
        XCTAssertEqual(try XCTUnwrap(f.output.stashes.last).get()?.walletId, f.other.metaId)
        XCTAssertEqual(f.fee.requests.count, requests)
    }

    func testReplacedStashRejectsPreviousControllerLookup() throws {
        let f = try ControllerInteractorFixture(); try f.bind(); try f.bind(reversed: true)
        try f.completeAccounts(3, result: .success([f.wallet]))
        let requests = f.fee.requests.count
        try f.completeAccounts(1, result: .success([f.other]))
        XCTAssertEqual(f.output.controllers.count, 1)
        XCTAssertEqual(try XCTUnwrap(f.output.controllers.last).get()?.walletId, f.wallet.metaId)
        XCTAssertEqual(f.fee.requests.count, requests)
    }

    func testUnsolicitedFeeCallbackDoesNotCreateAnEstimate() throws {
        let f = try ControllerInteractorFixture()
        f.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 111)), for: "unknown")
        XCTAssertTrue(f.output.fees.isEmpty)
    }
}
