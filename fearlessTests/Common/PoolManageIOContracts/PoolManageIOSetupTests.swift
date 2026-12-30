import BigInt
import XCTest
@testable import fearless

@MainActor
final class PoolManageIOSetupTests: XCTestCase {
    func testSetupSubscribesTheSelectedWalletAndFetchesItsPendingRewards() throws {
        let fixture = try PoolManageIOFixture()
        XCTAssertEqual(fixture.local.requests.map(\.kind), ["PoolMember"])
        XCTAssertEqual(fixture.local.requests.first?.account, fixture.account)
        XCTAssertEqual(fixture.local.requests.first?.chain, fixture.asset.chain.chainId)
        XCTAssertEqual(fixture.walletLocal.requests.map(\.0), [fixture.account])
        XCTAssertEqual(fixture.walletLocal.requests.first?.1.chainAssetId, fixture.asset.chainAssetId)
        XCTAssertEqual(fixture.operations.requests.first(where: { $0.0 == "pending" })?.1, fixture.account)
        XCTAssertNotNil(fixture.local.poolMember.observer)
        XCTAssertEqual(fixture.validators.electedRequests, 1)
    }

    func testMissingWalletAccountSkipsOnlyAccountBoundRequests() throws {
        let fixture = try PoolManageIOFixture(hasAccount: false)
        XCTAssertTrue(fixture.local.requests.isEmpty)
        XCTAssertTrue(fixture.walletLocal.requests.isEmpty)
        XCTAssertTrue(fixture.operations.requests.isEmpty)
        fixture.execute()
        XCTAssertEqual(fixture.validators.electedRequests, 1)
        XCTAssertEqual(fixture.output.eras.map(\.activeEra), [9])
        XCTAssertEqual(fixture.output.durations.map(\.era), [86400])
    }

    func testSetupPublishesIndependentDurationEraValidatorAndPendingValues() throws {
        let fixture = try PoolManageIOFixture()
        fixture.execute()
        XCTAssertEqual(fixture.output.eras.map(\.activeEra), [9])
        XCTAssertEqual(fixture.output.durations.map(\.session), [14400])
        XCTAssertEqual(fixture.output.durations.map(\.era), [86400])
        XCTAssertEqual(fixture.output.durations.map(\.unlocking), [2_419_200])
        XCTAssertEqual(fixture.output.pending, [19])
        XCTAssertEqual(try XCTUnwrap(fixture.output.validators.last).get().count, 0)
        XCTAssertEqual(try XCTUnwrap(fixture.output.countdowns.last).get().activeEra, 3)
    }

    func testMissingPendingRewardIsDeliveredAsAnExplicitEmptyValue() throws {
        let fixture = try PoolManageIOFixture(start: false)
        fixture.operations.pending = nil
        fixture.setup()
        fixture.execute()
        XCTAssertEqual(fixture.output.pending.count, 1)
        XCTAssertNil(fixture.output.pending[0])
        XCTAssertTrue(fixture.output.pendingErrors.isEmpty)
    }

    func testPendingRewardFailureDoesNotSuppressUnrelatedEraAndDuration() throws {
        let fixture = try PoolManageIOFixture(start: false)
        fixture.operations.failures["pending"] = fixture.failure
        fixture.setup()
        fixture.execute()
        XCTAssertEqual(fixture.output.pendingErrors, [fixture.failure])
        XCTAssertTrue(fixture.output.pending.isEmpty)
        XCTAssertEqual(fixture.output.eras.map(\.activeEra), [9])
        XCTAssertEqual(fixture.output.durations.count, 1)
    }

    func testDurationFailureIsReportedWithoutSuppressingPendingRewards() throws {
        let fixture = try PoolManageIOFixture(start: false)
        fixture.duration.failure = fixture.failure
        fixture.setup()
        fixture.execute()
        XCTAssertEqual(fixture.output.errors, [fixture.failure])
        XCTAssertTrue(fixture.output.durations.isEmpty)
        XCTAssertEqual(fixture.output.pending, [19])
    }

    func testEraFailureDoesNotStartCountdownAndReportsTheOriginalError() throws {
        let fixture = try PoolManageIOFixture(start: false)
        fixture.era.failure = fixture.failure
        fixture.setup()
        fixture.execute()
        XCTAssertEqual(fixture.output.eraErrors, [fixture.failure])
        XCTAssertTrue(fixture.output.eras.isEmpty)
        XCTAssertTrue(fixture.countdown.operations.isEmpty)
        XCTAssertTrue(fixture.output.countdowns.isEmpty)
    }

    func testCountdownReportsMissingRuntimeAfterDeliveringTheEra() throws {
        let fixture = try PoolManageIOFixture()
        fixture.registry.hasRuntime = false
        fixture.execute()
        XCTAssertEqual(fixture.output.eras.map(\.activeEra), [9])
        let result = try XCTUnwrap(fixture.output.countdowns.last)
        XCTAssertThrowsError(try result.get()) { error in
            guard case ChainRegistryError.runtimeMetadaUnavailable = error else {
                return XCTFail("Unexpected countdown error: \(error)")
            }
        }
        XCTAssertTrue(fixture.countdown.operations.isEmpty)
    }

    func testCountdownReportsMissingConnectionWithoutStartingAnOperation() throws {
        let fixture = try PoolManageIOFixture()
        fixture.registry.hasConnection = false
        fixture.execute()
        let result = try XCTUnwrap(fixture.output.countdowns.last)
        XCTAssertThrowsError(try result.get()) { error in
            guard case ChainRegistryError.connectionUnavailable = error else {
                return XCTFail("Unexpected countdown error: \(error)")
            }
        }
        XCTAssertTrue(fixture.countdown.operations.isEmpty)
    }

    func testCountdownOperationFailureIsReportedAfterSuccessfulEra() throws {
        let fixture = try PoolManageIOFixture()
        fixture.countdown.failure = fixture.failure
        fixture.execute()
        XCTAssertEqual(fixture.output.eras.map(\.activeEra), [9])
        let result = try XCTUnwrap(fixture.output.countdowns.last)
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as NSError, fixture.failure) }
    }

    func testRecommendedValidatorFailureRetainsItsFailureChannel() throws {
        let fixture = try PoolManageIOFixture(start: false)
        fixture.validators.electedFailure = fixture.failure
        fixture.setup()
        fixture.execute()
        let result = try XCTUnwrap(fixture.output.validators.last)
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as NSError, fixture.failure) }
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testExistentialDepositCompletionForwardsSuccessAndFailureExactlyOnce() throws {
        let fixture = try PoolManageIOFixture()
        let complete = try XCTUnwrap(fixture.minimum.completions.first)
        complete(.success(200))
        complete(.failure(fixture.failure))
        XCTAssertEqual(fixture.output.deposits.count, 2)
        XCTAssertEqual(try fixture.output.deposits[0].get(), 200)
        XCTAssertThrowsError(try fixture.output.deposits[1].get()) {
            XCTAssertEqual($0 as NSError, fixture.failure)
        }
    }

    func testRuntimeFailureReachesPalletConsumerWithoutBreakingOtherSetupWork() throws {
        let fixture = try PoolManageIOFixture(start: false)
        fixture.runtime.failure = fixture.failure
        fixture.setup()
        fixture.execute()
        let result = try XCTUnwrap(fixture.output.pallets.last)
        XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as NSError, fixture.failure) }
        XCTAssertEqual(fixture.output.pending, [19])
    }

    func testReleasedInteractorCannotReceiveHeldExistentialDepositCompletion() throws {
        let fixture = try PoolManageIOFixture()
        let complete = try XCTUnwrap(fixture.minimum.completions.first)
        weak var released = fixture.interactor
        fixture.interactor = nil
        XCTAssertNil(released)
        complete(.success(200))
        fixture.flush()
        XCTAssertTrue(fixture.output.deposits.isEmpty)
    }
}
