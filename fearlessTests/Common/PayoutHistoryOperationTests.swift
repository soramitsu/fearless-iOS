import RobinHood
import SSFUtils
import XCTest
@testable import fearless

final class PayoutHistoryOperationTests: XCTestCase {
    func testHistoryRangeJoinsCurrentActiveAndDepth() throws {
        let fixture = try PayoutOperationFixture()
        try fixture.storage.put(.currentEra, value: "10")
        try fixture.storage.put(.activeEra, value: ["index": "10", "start": "50"])
        let coder = fixture.runtime.fetchCoderFactoryOperation()
        let result = try fixture.execute(
            fixture.service.createChainHistoryRangeOperationWrapper(codingFactoryOperation: coder),
            adding: [coder]
        )
        XCTAssertEqual(result.eraList, [7, 8, 9])
        XCTAssertEqual(result.activeEra, 10)
        XCTAssertEqual(result.historyDepth, 3)
    }

    func testMissingActiveEraCannotProducePayoutHistory() throws {
        let fixture = try PayoutOperationFixture(); try fixture.storage.put(.currentEra, value: "10")
        let coder = fixture.runtime.fetchCoderFactoryOperation()
        XCTAssertThrowsError(try fixture.execute(
            fixture.service.createChainHistoryRangeOperationWrapper(codingFactoryOperation: coder),
            adding: [coder]
        ))
    }

    func testMissingCurrentEraCannotProducePayoutHistory() throws {
        let fixture = try PayoutOperationFixture()
        try fixture.storage.put(.activeEra, value: ["index": "10", "start": "50"])
        let coder = fixture.runtime.fetchCoderFactoryOperation()
        XCTAssertThrowsError(try fixture.execute(
            fixture.service.createChainHistoryRangeOperationWrapper(codingFactoryOperation: coder),
            adding: [coder]
        ))
    }

    func testHistoryStorageFailurePreservesError() throws {
        let fixture = try PayoutOperationFixture()
        fixture.storage.failure = NSError(domain: "history", code: 5)
        let coder = fixture.runtime.fetchCoderFactoryOperation()
        XCTAssertThrowsError(try fixture.execute(
            fixture.service.createChainHistoryRangeOperationWrapper(codingFactoryOperation: coder),
            adding: [coder]
        )) { XCTAssertEqual(($0 as NSError).domain, "history") }
    }

    func testUnclaimedErasSubtractsClaimsWithinTheAvailableWindow() throws {
        let fixture = try PayoutOperationFixture()
        let operation = try fixture.service.createUnclaimedEraByStashOperation(
            ledgerInfoOperation: fixture.base.result([fixture.ledger(claimed: [8, 99])]),
            historyRangeOperation: fixture.base
                .result(ChainHistoryRange(currentEra: 10, activeEra: 10, historyDepth: 3))
        )
        operation.start()
        let result = try XCTUnwrap(operation.result).get()
        XCTAssertEqual(Set(result[fixture.base.first, default: []]), [7, 9])
    }

    func testSeparateStashesKeepIndependentClaimedEras() throws {
        let fixture = try PayoutOperationFixture()
        let ledger = try [
            fixture.ledger(claimed: [7]),
            fixture.ledger(stash: fixture.base.second, claimed: [8, 9])
        ]
        let operation = try fixture.service.createUnclaimedEraByStashOperation(
            ledgerInfoOperation: fixture.base.result(ledger),
            historyRangeOperation: fixture.base
                .result(ChainHistoryRange(currentEra: 10, activeEra: 10, historyDepth: 3))
        )
        operation.start()
        let result = try XCTUnwrap(operation.result).get()
        XCTAssertEqual(Set(result[fixture.base.first, default: []]), [8, 9])
        XCTAssertEqual(Set(result[fixture.base.second, default: []]), [7])
    }

    func testAllClaimedErasProduceEmptyList() throws {
        let fixture = try PayoutOperationFixture()
        let operation = try fixture.service.createUnclaimedEraByStashOperation(
            ledgerInfoOperation: fixture.base.result([fixture.ledger(claimed: [7, 8, 9])]),
            historyRangeOperation: fixture.base
                .result(ChainHistoryRange(currentEra: 10, activeEra: 10, historyDepth: 3))
        )
        operation.start()
        let result = try XCTUnwrap(operation.result).get()
        XCTAssertEqual(result[fixture.base.first], [])
    }

    func testUnavailableLedgerDoesNotBecomeEmptyPayouts() throws {
        let fixture = try PayoutOperationFixture()
        let operation = try fixture.service.createUnclaimedEraByStashOperation(
            ledgerInfoOperation: fixture.base.failure(),
            historyRangeOperation: fixture.base
                .result(ChainHistoryRange(currentEra: 10, activeEra: 10, historyDepth: 3))
        )
        operation.start()
        XCTAssertThrowsError(try XCTUnwrap(operation.result).get())
    }

    func testEraValidatorJoinRequiresMatchingEraAndAccountPreferences() throws {
        let fixture = try PayoutOperationFixture()
        let validator = try fixture.base.validator(fixture.base.first)
        let other = try fixture.base.validator(fixture.base.second)
        let operation = fixture.service.createEraValidatorsInfoOperation(
            dependingOn: fixture.base
                .result([7: [validator.accountId: validator.exposure, other.accountId: other.exposure]]),
            dependingOn: fixture.base
                .result([7: [validator.accountId: validator.prefs], 8: [other.accountId: other.prefs]])
        )
        operation.start()
        let result = try XCTUnwrap(operation.result).get()
        XCTAssertEqual(result[7]?.map(\.accountId), [validator.accountId])
        XCTAssertNil(result[8])
    }

    func testIdentityRequestDeduplicatesValidatorsAcrossEras() throws {
        let fixture = try PayoutOperationFixture()
        let validator = try fixture.base.validator(fixture.base.first)
        let other = try fixture.base.validator(fixture.base.second)
        _ = try fixture.execute(fixture.service.createIdentityFetchOperation(
            dependingOn: fixture.base.result([7: [validator], 8: [validator, other]])
        ))
        XCTAssertEqual(Set(fixture.identity.requestedAccounts), Set([validator.accountId, other.accountId]))
        XCTAssertEqual(fixture.identity.requestedAccounts.count, 2)
    }
}
