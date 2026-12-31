import Foundation
import XCTest
@testable import fearless

final class ValidatorInfoStrategyFlowTests: XCTestCase {
    func testCachedValidatorPublishesWithoutLoadingOrStorageReads() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let cached = try SelectedValidatorInfo(address: fixture.address())
            let strategy = fixture.strategy(mode, cached: cached, address: nil)
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup()
            XCTAssertEqual(fixture.output.values.map(\.address), [cached.address])
            XCTAssertEqual(fixture.output.events, ["value"])
            XCTAssertTrue(fixture.factory.requested.isEmpty)
            XCTAssertTrue(fixture.manager.batches.isEmpty)
        }
    }

    func testMissingAddressFailsWithoutEnqueueingOrSpinning() {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            fixture.strategy(mode, address: nil).setup()
            XCTAssertEqual(fixture.output.events, ["error"])
            XCTAssertEqual(fixture.output.errors.count, 1)
            XCTAssertTrue(fixture.manager.batches.isEmpty)
        }
    }

    func testMalformedAddressFailsBeforeAnyRuntimeRequest() {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            fixture.strategy(mode, address: "not-an-address").setup()
            XCTAssertEqual(fixture.output.events, ["error"])
            XCTAssertTrue(fixture.factory.requested.isEmpty)
        }
    }

    func testFetchUsesDecodedRequestedIdentityAndOneOwnedOperation() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let strategy = try fixture.strategy(mode, address: fixture.address())
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup()
            XCTAssertEqual(fixture.factory.requested, [[fixture.id]])
            XCTAssertEqual(fixture.output.events, ["loading"])
            XCTAssertEqual(fixture.manager.batches.count, 1)
            XCTAssertTrue(fixture.manager.batches[0].last === fixture.factory.operations[0])
        }
    }

    func testSuccessfulFetchDeliversDetailsOnMainAfterLoading() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let address = try fixture.address()
            let strategy = fixture.strategy(mode, address: address)
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup()
            try fixture.complete(0, .success([SelectedValidatorInfo(address: address, commission: 0.15)]))
            fixture.drainMain(self)
            XCTAssertEqual(fixture.output.events, ["loading", "value"])
            XCTAssertEqual(fixture.output.values.first?.commission, Decimal(15) / 100)
            XCTAssertEqual(fixture.output.deliveredOnMain, [true])
        }
    }

    func testEmptyFetchPreservesRequestedAddressWithoutInventingElection() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let address = try fixture.address()
            let strategy = fixture.strategy(mode, address: address)
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup()
            try fixture.complete(0, .success([]))
            fixture.drainMain(self)
            let value = try XCTUnwrap(fixture.output.values.first)
            XCTAssertEqual(value.address, address)
            XCTAssertNil(value.stakeInfo)
            XCTAssertFalse(value.elected)
        }
    }

    func testFailureRetainsErrorIdentityAndAllowsExplicitReload() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let strategy = try fixture.strategy(mode, address: fixture.address())
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup()
            try fixture.complete(0, .failure(NSError(domain: "storage", code: 913)))
            fixture.drainMain(self)
            XCTAssertEqual(fixture.output.errors.map(\.domain), ["storage"])
            XCTAssertEqual(fixture.output.errors.map(\.code), [913])
            strategy.reload()
            try fixture.complete(1, .success([]))
            fixture.drainMain(self)
            XCTAssertEqual(fixture.output.events, ["loading", "error", "loading", "value"])
        }
    }

    func testOlderSuccessfulRefreshCannotReplaceNewerDetails() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let address = try fixture.address()
            let strategy = fixture.strategy(mode, address: address)
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup(); strategy.reload()
            try fixture.complete(1, .success([SelectedValidatorInfo(address: address, commission: 0.2)]))
            fixture.drainMain(self)
            try fixture.complete(0, .success([SelectedValidatorInfo(address: address, commission: 0.1)]))
            fixture.drainMain(self)
            XCTAssertEqual(fixture.output.values.map(\.commission), [Decimal(2) / 10])
        }
    }

    func testOlderFailedRefreshCannotReplaceNewerSuccessWithAnError() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let strategy = try fixture.strategy(mode, address: fixture.address())
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup(); strategy.reload()
            try fixture.complete(1, .success([])); fixture.drainMain(self)
            try fixture.complete(0, .failure(NSError(domain: "old-request", code: 7))); fixture.drainMain(self)
            XCTAssertEqual(fixture.output.values.count, 1)
            XCTAssertTrue(fixture.output.errors.isEmpty)
        }
    }

    func testFactoryResultSelectsRequestedAccountInsteadOfUnrelatedFirstItem() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let address = try fixture.address()
            let strategy = fixture.strategy(mode, address: address)
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup()
            try fixture.complete(0, .success([
                SelectedValidatorInfo(address: fixture.address(2), commission: 0.9),
                SelectedValidatorInfo(address: address, commission: 0.1)
            ]))
            fixture.drainMain(self)
            XCTAssertEqual(fixture.output.values.map(\.address), [address])
            XCTAssertEqual(fixture.output.values.first?.commission, Decimal(1) / 10)
        }
    }

    func testMissingRequestedResultDoesNotShowAnotherValidatorsStake() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            let address = try fixture.address()
            let strategy = fixture.strategy(mode, address: address)
            defer { withExtendedLifetime(strategy) {} }
            strategy.setup()
            try fixture.complete(0, .success([SelectedValidatorInfo(address: fixture.address(2))]))
            fixture.drainMain(self)
            XCTAssertEqual(fixture.output.values.map(\.address), [address])
            XCTAssertNil(fixture.output.values.first?.stakeInfo)
        }
    }

    func testReleasedStrategyCannotDeliverHeldCompletion() throws {
        for mode in ValidatorInfoFlowFixture.Mode.allCases {
            let fixture = ValidatorInfoFlowFixture()
            var strategy: ValidatorInfoStrategy? = try fixture.strategy(mode, address: fixture.address())
            strategy?.setup()
            try fixture.complete(0, .success([]))
            strategy = nil
            fixture.drainMain(self)
            XCTAssertTrue(fixture.output.values.isEmpty)
            XCTAssertTrue(fixture.output.errors.isEmpty)
        }
    }
}
