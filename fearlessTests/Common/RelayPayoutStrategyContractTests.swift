import BigInt
@testable import fearless
import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest

@MainActor
final class RelayPayoutStrategyContractTests: XCTestCase {
    typealias F = RelayPayoutFixture
    private var fixtures: [F] = []
    private func fixture(payouts: [PayoutInfo] = F.payouts, precision: UInt16 = 2, wallet: fearless.MetaAccountModel? = nil, pageArguments: [String] = ["validator_stash", "era", "page"]) throws -> F {
        let f = try F(payouts: payouts, precision: precision, wallet: wallet, pageArguments: pageArguments)
        fixtures.append(f); return f
    }

    override func tearDown() {
        for f in fixtures {
            f.queue.isSuspended = false; f.queue.cancelAllOperations(); f.strategy = nil
        }
        fixtures.removeAll(); super.tearDown()
    }

    private func fee(_ f: F, action: (() -> Void)? = nil) throws -> Result<Decimal, Error> {
        let done = expectation(description: "Actual payout fee operation completed on main")
        f.output.feeArrived = { done.fulfill() }
        if let action {
            action()
        } else {
            f.strategy.estimateFee(builderClosure: nil)
        }
        wait(for: [done], timeout: 3)
        f.output.feeArrived = nil
        XCTAssertEqual(f.output.feeWasMain.last, true)
        return try XCTUnwrap(f.output.fees.last)
    }

    private func destination(_ f: F, payee: RewardDestinationArg) throws -> Result<RewardDestination<DisplayAddress>?, Error> {
        let done = expectation(description: "Actual repository-backed reward destination completed")
        f.output.destinationArrived = { done.fulfill() }
        f.strategy.handlePayee(result: .success(payee), accountId: Data(repeating: 0x11, count: 32), chainId: f.asset.chain.chainId)
        wait(for: [done], timeout: 3)
        f.output.destinationArrived = nil
        return try XCTUnwrap(f.output.destinations.last)
    }

    private func display(_ result: Result<RewardDestination<DisplayAddress>?, Error>) throws -> DisplayAddress {
        guard case let .payout(account)? = try result.get() else { XCTFail("Expected a payout address"); throw RelayPayoutProbeError.unexpected }
        return account
    }

    private func assertFailure<T>(_ result: Result<T, Error>, same error: NSError? = nil, file: StaticString = #filePath, line: UInt = #line) {
        guard case let .failure(actual) = result else { XCTFail("Expected an explicit failure", file: file, line: line); return }
        if let error {
            XCTAssertTrue(actual as NSError === error, file: file, line: line)
        }
    }

    func testSetupPublishesExactRewardTotalAndSelectedAccountBeforeAsyncFee() throws {
        let f = try fixture()
        let result = try fee(f) { f.strategy.setup(); XCTAssertEqual(f.output.events, ["reward"]) }
        XCTAssertEqual(try result.get(), Decimal(string: "1.25"))
        XCTAssertEqual(f.output.events, ["reward", "fee"])
        let value = try XCTUnwrap(f.output.accounts.first)
        XCTAssertEqual(f.output.accounts.count, 1)
        XCTAssertEqual(value.0.accountId, Data(repeating: 0x11, count: 32))
        XCTAssertEqual(value.0.chainId, "relay-payout-chain")
        XCTAssertEqual(value.1, Decimal(string: "4.50"))
    }

    func testSetupSubscribesExactStashAddressAndBalanceIdentity() throws {
        let f = try fixture(); _ = try fee(f) { f.strategy.setup() }
        XCTAssertEqual(f.subscriptions.stashAddresses, try [f.address(f.wallet)])
        XCTAssertEqual(f.balances.requests.count, 1)
        let request = try XCTUnwrap(f.balances.requests.first)
        XCTAssertEqual(request.0.chainAssetId, f.asset.chainAssetId)
        XCTAssertEqual(request.1, Data(repeating: 0x11, count: 32))
        XCTAssertTrue(f.balances.handler === f.strategy)
    }

    func testMissingWalletAccountDoesNotInventRewardOrSubscription() throws {
        let f = try fixture(wallet: F.wallet(seed: 0x11, name: "Unavailable", available: false))
        XCTAssertNil(f.wallet.fetch(for: f.asset.chain.accountRequest()))
        XCTAssertEqual(try fee(f) { f.strategy.setup() }.get(), Decimal(string: "1.25"))
        XCTAssertTrue(f.output.accounts.isEmpty); XCTAssertTrue(f.balances.requests.isEmpty)
        XCTAssertTrue(f.subscriptions.stashAddresses.isEmpty)
    }

    func testEmptyPayoutSetupReportsZeroRewardAndFeeErrorWithoutFeeRequest() throws {
        let f = try fixture(payouts: []); f.strategy.setup()
        XCTAssertEqual(f.output.events, ["fee", "reward"])
        XCTAssertEqual(f.output.accounts.first?.1, 0)
        try assertFailure(XCTUnwrap(f.output.fees.first))
        XCTAssertTrue(f.fee.closures.isEmpty)
    }

    func testFeeConvertsAtomicAmountUsingAssetPrecision() throws {
        let f = try fixture(precision: 12)
        f.fee.result = [.success(RuntimeDispatchInfo(feeValue: 1_234_567_890_123))]
        XCTAssertEqual(try fee(f).get(), Decimal(string: "1.234567890123"))
        XCTAssertEqual(f.fee.counts, [1])
    }

    func testLegitimateZeroFeeRemainsSuccessful() throws {
        let f = try fixture(); f.fee.result = [.success(RuntimeDispatchInfo(feeValue: 0))]
        XCTAssertEqual(try fee(f).get(), 0)
    }

    func testFeeResultFailurePreservesExactErrorIdentity() throws {
        let f = try fixture(); let error = NSError(domain: "fee-result", code: 91)
        f.fee.result = [.failure(error)]; try assertFailure(fee(f), same: error)
        XCTAssertTrue(f.output.hashes.isEmpty)
    }

    func testFeeOperationFailurePreservesExactErrorIdentity() throws {
        let f = try fixture(); let error = NSError(domain: "fee-operation", code: 92)
        f.fee.operationError = error; try assertFailure(fee(f), same: error)
    }

    func testEmptyFeeResultArrayFailsInsteadOfReportingFreeTransaction() throws {
        let f = try fixture(); f.fee.result = []; try assertFailure(fee(f))
    }

    func testUnrepresentableFeeFailsInsteadOfFabricatingZero() throws {
        let f = try fixture()
        let amount = try XCTUnwrap(BigUInt(String(repeating: "9", count: 200)))
        let converted = Decimal.fromSubstrateAmount(amount, precision: 2)
        XCTAssertTrue(converted == nil || converted?.isNaN == true)
        f.fee.result = [.success(RuntimeDispatchInfo(feeValue: amount))]
        try assertFailure(fee(f))
    }

    func testValidWireFeeComponentsAreSummedBeforePrecisionConversion() throws {
        let f = try fixture()
        let wire = Data(#"{"inclusionFee":{"baseFee":"0x64","lenFee":"0x14","adjustedWeightFee":"0x05"}}"#.utf8)
        let info = try JSONDecoder().decode(RuntimeDispatchInfo.self, from: wire)
        XCTAssertEqual(info.fee, "125")
        f.fee.result = [.success(info)]
        XCTAssertEqual(try fee(f).get(), Decimal(string: "1.25"))
    }

    func testMalformedWireFeeComponentIsRejectedBeforeStrategyCanLoseItsProvenance() throws {
        // RuntimeDispatchInfo.fee is derived from BigUInt fields: malformed text is a decoder boundary, not a reachable strategy string.
        let wire = Data(#"{"inclusionFee":{"baseFee":"not-hex","lenFee":"0x00","adjustedWeightFee":"0x00"}}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RuntimeDispatchInfo.self, from: wire))
        let zero = Data(#"{"inclusionFee":{"baseFee":"0x00","lenFee":"0x00","adjustedWeightFee":"0x00"}}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(RuntimeDispatchInfo.self, from: zero).fee, "0")
    }

    func testFeeBuilderKeepsExactValidatorEraAndPageOrder() throws {
        let f = try fixture(); _ = try fee(f)
        XCTAssertEqual(f.fee.builder.calls, [
            .init(module: "Staking", name: "payout_stakers", validator: Data(repeating: 0x22, count: 32), era: 19, page: nil),
            .init(module: "Staking", name: "payout_stakers_by_page", validator: Data(repeating: 0x33, count: 32), era: 7, page: 0),
            .init(module: "Staking", name: "payout_stakers_by_page", validator: Data(repeating: 0x22, count: 32), era: 19, page: 4),
        ])
    }

    func testDuplicatePayoutEntriesRemainDistinctBuilderCalls() throws {
        let payout = try XCTUnwrap(F.payouts.first)
        let f = try fixture(payouts: [payout, payout]); _ = try fee(f)
        XCTAssertEqual(f.fee.builder.calls.count, 2)
        XCTAssertEqual(f.fee.builder.calls.first, f.fee.builder.calls.last)
        XCTAssertEqual(f.fee.builder.calls.first?.validator, Data(repeating: 0x22, count: 32))
    }

    func testFeeClosureIsDeferredUntilRealOperationRuns() throws {
        let f = try fixture(); f.queue.isSuspended = true
        let result = try fee(f) {
            f.strategy.estimateFee(builderClosure: nil)
            XCTAssertEqual(f.fee.closures.count, 1)
            XCTAssertTrue(f.fee.builder.calls.isEmpty)
            XCTAssertTrue(f.output.fees.isEmpty)
            f.queue.isSuspended = false
        }
        XCTAssertEqual(try result.get(), Decimal(string: "1.25"))
        XCTAssertEqual(f.fee.builder.calls.count, 3)
    }

    func testMissingRuntimeMetadataFailsPagedCallWithoutDroppingIt() throws {
        let f = try fixture(); f.runtime.snapshot = nil
        try assertFailure(fee(f))
        XCTAssertEqual(f.fee.builder.calls.count, 1)
        XCTAssertEqual(f.fee.builder.calls.first?.name, "payout_stakers")
    }

    func testWrongRuntimePagedCallArgumentsFailInsteadOfUsingLegacyPayout() throws {
        let f = try fixture(pageArguments: ["era", "validator_stash", "page"])
        try assertFailure(fee(f)); XCTAssertEqual(f.fee.builder.calls.count, 1)
    }

    func testBuilderFailureStopsSubsequentPayoutCallsAndPreservesError() throws {
        let f = try fixture(); f.fee.builder.failAt = 1
        try assertFailure(fee(f), same: f.fee.builder.failure)
        XCTAssertEqual(f.fee.builder.calls.count, 1)
        XCTAssertEqual(f.fee.builder.calls.first?.era, 19)
    }

    func testSubmitAndFeeUseIdenticalExactPayoutCalls() throws {
        let f = try fixture(); _ = try fee(f); f.strategy.submitPayout(builderClosure: nil)
        let builder = RelayPayoutBuilder()
        let returned = try XCTUnwrap(f.extrinsic.closures.first)(builder)
        XCTAssertTrue(returned === builder)
        XCTAssertEqual(builder.calls, f.fee.builder.calls)
        XCTAssertEqual(builder.calls.count, 3)
    }

    func testSubmitStartsBeforeServiceAndWaitsForActualCompletion() throws {
        let f = try fixture()
        f.extrinsic.onSubmit = { XCTAssertEqual(f.output.events, ["start"]) }
        f.strategy.submitPayout(builderClosure: nil)
        XCTAssertEqual(f.output.events, ["start"]); XCTAssertTrue(f.output.hashes.isEmpty)
        try XCTUnwrap(f.extrinsic.completions.first)(.success("0xactual-payout-hash"))
        XCTAssertEqual(f.output.events, ["start", "complete"])
        XCTAssertEqual(f.output.hashes, [["0xactual-payout-hash"]])
    }

    func testSubmitFailurePreservesErrorAndDoesNotFabricateSuccess() throws {
        let f = try fixture(); let error = NSError(domain: "payout-submit", code: 94)
        f.strategy.submitPayout(builderClosure: nil)
        try XCTUnwrap(f.extrinsic.completions.first)(.failure(error))
        XCTAssertEqual(f.output.events, ["start", "failure"])
        XCTAssertTrue(try XCTUnwrap(f.output.errors.first) as NSError === error)
        XCTAssertTrue(f.output.hashes.isEmpty)
    }

    func testSubmitUsesInjectedSignerAndMainDeliveryQueue() throws {
        let f = try fixture(); f.strategy.submitPayout(builderClosure: nil)
        XCTAssertEqual(f.extrinsic.closures.count, 1)
        XCTAssertTrue(try XCTUnwrap(f.extrinsic.signers.first) as AnyObject === f.signer)
        XCTAssertTrue(try XCTUnwrap(f.extrinsic.queues.first) === DispatchQueue.main)
    }

    func testEmptyPayoutSubmissionDoesNotStartOrInvokeService() throws {
        let f = try fixture(payouts: []); f.strategy.submitPayout(builderClosure: nil)
        XCTAssertTrue(f.output.events.isEmpty); XCTAssertTrue(f.extrinsic.closures.isEmpty)
    }

    func testAccountInfoSuccessForwardsExactBalance() throws {
        let f = try fixture(); let info = AccountInfo(ethBalance: 1_234_567)
        f.strategy.handleAccountInfo(result: .success(info), accountId: Data(repeating: 0x11, count: 32), chainAsset: f.asset)
        XCTAssertEqual(f.output.balances.count, 1)
        XCTAssertEqual(try XCTUnwrap(f.output.balances.first).get(), info)
    }

    func testAccountInfoNilIsForwardedAsMissingNotZeroBalance() throws {
        let f = try fixture()
        f.strategy.handleAccountInfo(result: .success(nil), accountId: Data(), chainAsset: f.asset)
        XCTAssertNil(try XCTUnwrap(f.output.balances.first).get())
    }

    func testAccountInfoFailurePreservesExactError() throws {
        let f = try fixture(); let error = NSError(domain: "balance", code: 95)
        f.strategy.handleAccountInfo(result: .failure(error), accountId: Data(), chainAsset: f.asset)
        try assertFailure(XCTUnwrap(f.output.balances.first), same: error)
    }

    func testStashSubscriptionUsesDecodedAccountAndUtilityAsset() throws {
        let f = try fixture(); _ = try f.installStash()
        XCTAssertEqual(f.subscriptions.payeeRequests.count, 1)
        let request = try XCTUnwrap(f.subscriptions.payeeRequests.first)
        XCTAssertEqual(request.0, Data(repeating: 0x11, count: 32))
        XCTAssertEqual(request.1.chainAssetId, f.asset.chainAssetId)
        XCTAssertTrue(try XCTUnwrap(f.subscriptions.payees.first).observer === f.strategy)
    }

    func testReplacingStashRemovesPreviousPayeeObserver() throws {
        let f = try fixture(); _ = try f.installStash()
        let old = try XCTUnwrap(f.subscriptions.payees.first)
        let next = F.wallet(seed: 0x55, name: "Next stash")
        let address = try f.address(next)
        f.strategy.handleStashItem(result: .success(StashItem(stash: address, controller: address)), for: address)
        XCTAssertEqual(old.removals, 1); XCTAssertNil(old.observer)
        XCTAssertEqual(f.subscriptions.payeeRequests.last?.0, Data(repeating: 0x55, count: 32))
        XCTAssertTrue(try XCTUnwrap(f.subscriptions.payees.last).observer === f.strategy)
    }

    func testMissingStashClearsPayeeAndPublishesMissingDestination() throws {
        let f = try fixture(); let stash = try f.installStash(); let old = try XCTUnwrap(f.subscriptions.payees.first)
        f.strategy.handleStashItem(result: .success(nil), for: stash.stash)
        XCTAssertEqual(old.removals, 1); XCTAssertNil(old.observer)
        XCTAssertNil(try XCTUnwrap(f.output.destinations.last).get())
    }

    func testInvalidStashAddressClearsPriorSubscriptionWithoutInventingPayee() throws {
        let f = try fixture(); _ = try f.installStash(); let old = try XCTUnwrap(f.subscriptions.payees.first)
        f.strategy.handleStashItem(result: .success(StashItem(stash: "not-an-address", controller: "also-invalid")), for: "not-an-address")
        XCTAssertEqual(old.removals, 1); XCTAssertEqual(f.subscriptions.payeeRequests.count, 1)
        XCTAssertNil(try XCTUnwrap(f.output.destinations.last).get())
    }

    func testStashFailurePreservesRepositoryError() throws {
        let f = try fixture(); let error = NSError(domain: "stash", code: 96)
        f.strategy.handleStashItem(result: .failure(error), for: "address")
        try assertFailure(XCTUnwrap(f.output.destinations.first), same: error)
    }

    func testPayeeBeforeStashReportsFailureThenValidStashRestakes() throws {
        let f = try fixture(); try assertFailure(destination(f, payee: .staked))
        _ = try f.installStash()
        guard case .restake? = try destination(f, payee: .staked).get() else { return XCTFail("Expected restake after stash arrives") }
    }

    func testNilPayeeDoesNotPublishDestinationAndLaterPayeeStillWorks() throws {
        let f = try fixture(); _ = try f.installStash()
        f.strategy.handlePayee(result: .success(nil), accountId: Data(), chainId: f.asset.chain.chainId)
        XCTAssertTrue(f.output.destinations.isEmpty)
        guard case .restake? = try destination(f, payee: .staked).get() else { return XCTFail("Expected restake") }
    }

    func testPayeeFailurePreservesExactError() throws {
        let f = try fixture(); let error = NSError(domain: "payee", code: 97)
        f.strategy.handlePayee(result: .failure(error), accountId: Data(), chainId: f.asset.chain.chainId)
        try assertFailure(XCTUnwrap(f.output.destinations.first), same: error)
    }

    func testStashPayoutLooksUpActualWalletLabel() throws {
        let f = try fixture(); let stash = try f.installStash(); f.repository.items = [f.wallet]
        let value = try display(destination(f, payee: .stash))
        XCTAssertEqual(value.address, stash.stash); XCTAssertEqual(value.username, "Payout wallet")
    }

    func testControllerPayoutUsesControllerRepositoryLabel() throws {
        let f = try fixture(); let stash = try f.installStash()
        f.repository.items = [f.wallet, F.wallet(seed: 0x44, name: "Controller")]
        let value = try display(destination(f, payee: .controller))
        XCTAssertEqual(value.address, stash.controller); XCTAssertEqual(value.username, "Controller")
    }

    func testExplicitAccountPayeeConvertsAccountIdAndUsesMatchingRepositoryEntry() throws {
        let f = try fixture(); _ = try f.installStash()
        let recipient = F.wallet(seed: 0x66, name: "Recipient")
        f.repository.items = [f.wallet, recipient]
        let value = try display(destination(f, payee: .account(Data(repeating: 0x66, count: 32))))
        XCTAssertEqual(value.address, try f.address(recipient)); XCTAssertEqual(value.username, "Recipient")
    }

    func testExplicitAddressPayeePreservesAddressAndRepositoryLabel() throws {
        let f = try fixture(); _ = try f.installStash(); f.repository.items = [f.wallet]
        let address = try f.address(f.wallet)
        let value = try display(destination(f, payee: .address(address)))
        XCTAssertEqual(value.address, address); XCTAssertEqual(value.username, "Payout wallet")
    }

    func testDestinationRepositoryFailureReachesOutputWithoutSuccess() throws {
        let f = try fixture(); _ = try f.installStash(); let error = NSError(domain: "wallet-repository", code: 98)
        f.repository.failure = error; try assertFailure(destination(f, payee: .stash), same: error)
        XCTAssertEqual(f.output.destinations.count, 1)
    }

    func testActualPayeeSubscriptionCallbackUsesCurrentStash() throws {
        let f = try fixture(); _ = try f.installStash()
        let provider = try XCTUnwrap(f.subscriptions.payees.first)
        let update = try XCTUnwrap(provider.update)
        update([.insert(newItem: DecodedPayee(identifier: "payee", item: .staked))])
        guard case .restake? = try XCTUnwrap(f.output.destinations.first).get() else { return XCTFail("Expected actual subscriber forwarding") }
        let error = NSError(domain: "subscription", code: 99)
        try XCTUnwrap(provider.failure)(error)
        try assertFailure(XCTUnwrap(f.output.destinations.last), same: error)
        XCTAssertEqual(f.output.destinations.count, 2)
    }

    func testEveryMalformedFeeComponentReportsItsExactDecodingKey() throws {
        for key in ["baseFee", "lenFee", "adjustedWeightFee"] {
            var fields = ["baseFee": "0x64", "lenFee": "0x14", "adjustedWeightFee": "0x05"]
            fields[key] = "not-hex"
            let wire = try JSONSerialization.data(withJSONObject: ["inclusionFee": fields])
            do {
                _ = try JSONDecoder().decode(RuntimeDispatchInfo.self, from: wire)
                XCTFail("Malformed \(key) must not become a zero fee")
            } catch DecodingError.dataCorrupted(let context) {
                XCTAssertEqual(context.codingPath.map(\.stringValue), ["inclusionFee", key])
            } catch {
                XCTFail("Expected keyed corruption, received \(error)")
            }
        }
    }

}
