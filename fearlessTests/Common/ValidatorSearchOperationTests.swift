import Foundation
import XCTest
@testable import fearless

final class ValidatorSearchOperationTests: XCTestCase {
    func testSearchRequestsOnlyTheSpecifiedAccountAndEnqueuesItsOperation() {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        XCTAssertEqual(fixture.factory.requested, [[fixture.first]])
        XCTAssertEqual(fixture.manager.batches.count, 1)
        XCTAssertTrue(fixture.manager.batches[0].last === fixture.factory.operations[0])
        XCTAssertTrue(fixture.output.values.isEmpty)
    }

    func testSuccessfulSearchPublishesTheProviderRecordOnMain() throws {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .success([SelectedValidatorInfo(address: "first", commission: 0.15)]))
        fixture.drain(self)
        XCTAssertEqual(fixture.output.values.compactMap { $0?.address }, ["first"])
        XCTAssertEqual(fixture.output.values.compactMap { $0?.commission }, [Decimal(15) / 100])
        XCTAssertEqual(fixture.output.deliveredOnMain, [true])
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testEmptyProviderResultPublishesOneMissWithoutAnError() throws {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .success([]))
        fixture.drain(self)
        XCTAssertEqual(fixture.output.values.count, 1)
        XCTAssertNil(fixture.output.values[0])
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testProviderFailurePreservesItsIdentityAndPublishesOnMain() throws {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .failure(NSError(domain: "validator-provider", code: 72)))
        fixture.drain(self)
        XCTAssertEqual(fixture.output.errors.map(\.domain), ["validator-provider"])
        XCTAssertEqual(fixture.output.errors.map(\.code), [72])
        XCTAssertEqual(fixture.output.deliveredOnMain, [true])
        XCTAssertTrue(fixture.output.values.isEmpty)
    }

    func testFailureCanBeRetriedWithANewOperation() throws {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .failure(NSError(domain: "validator-provider", code: 72)))
        fixture.drain(self)
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(1, .success([SelectedValidatorInfo(address: "retry")]))
        fixture.drain(self)
        XCTAssertEqual(fixture.factory.requested, [[fixture.first], [fixture.first]])
        XCTAssertEqual(fixture.output.values.compactMap { $0?.address }, ["retry"])
        XCTAssertEqual(fixture.output.errors.count, 1)
    }

    func testNewSearchCancelsThePreviouslyOwnedOperation() {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        strategy.performValidatorSearch(accountId: fixture.second)
        XCTAssertTrue(fixture.factory.operations[0].isCancelled)
        XCTAssertFalse(fixture.factory.operations[1].isCancelled)
        XCTAssertEqual(fixture.factory.requested, [[fixture.first], [fixture.second]])
    }

    func testOlderQueuedSuccessCannotReplaceTheNewSearch() throws {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .success([SelectedValidatorInfo(address: "old")]))
        strategy.performValidatorSearch(accountId: fixture.second)
        try fixture.complete(1, .success([SelectedValidatorInfo(address: "current")]))
        fixture.drain(self)
        XCTAssertEqual(fixture.output.values.compactMap { $0?.address }, ["current"])
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testOlderQueuedFailureCannotPublishIntoTheNewSearch() throws {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .failure(NSError(domain: "old-request", code: 8)))
        strategy.performValidatorSearch(accountId: fixture.second)
        try fixture.complete(1, .success([]))
        fixture.drain(self)
        XCTAssertTrue(fixture.output.errors.isEmpty)
        XCTAssertEqual(fixture.output.values.count, 1)
    }

    func testOlderCompletionCannotDetachTheCurrentOperationFromCancellation() throws {
        let fixture = ValidatorSearchOperationFixture()
        let strategy = fixture.strategy()
        defer { withExtendedLifetime(strategy) {} }
        strategy.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .success([]))
        strategy.performValidatorSearch(accountId: fixture.second)
        fixture.drain(self)
        strategy.performValidatorSearch(accountId: Data(repeating: 3, count: 32))
        XCTAssertTrue(fixture.factory.operations[1].isCancelled)
        XCTAssertFalse(fixture.factory.operations[2].isCancelled)
        XCTAssertTrue(fixture.output.values.isEmpty)
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }

    func testReleasingStrategyBeforeQueuedDeliveryCannotPublish() throws {
        let fixture = ValidatorSearchOperationFixture()
        var strategy: ValidatorSearchRelaychainStrategy? = fixture.strategy()
        weak var weakStrategy = strategy
        strategy?.performValidatorSearch(accountId: fixture.first)
        try fixture.complete(0, .success([]))
        strategy = nil
        fixture.drain(self)
        XCTAssertNil(weakStrategy)
        XCTAssertTrue(fixture.output.values.isEmpty)
        XCTAssertTrue(fixture.output.errors.isEmpty)
    }
}
