import BigInt
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

final class PayoutStorageMappingTests: XCTestCase {
    func testHistoryValuesKeepRequestedEraAssociationAcrossMissingValues() throws {
        let fixture = try PayoutOperationFixture()
        try fixture.storage.put(.totalValidatorReward, value: "700")
        try fixture.storage.put(.totalValidatorReward, value: nil)
        try fixture.storage.put(.totalValidatorReward, value: "900")
        let wrapper: CompoundOperationWrapper<[EraIndex: fearless.StringScaleMapper<BigUInt>]> =
            try fixture.service.createFetchHistoryByEraOperation(
                dependingOn: fixture.base.result([7, 8, 9]), engine: fixture.engine,
                codingFactoryOperation: fixture.base.result(fixture.runtime.factory),
                path: .totalValidatorReward
            )
        let result = try fixture.execute(wrapper)
        XCTAssertEqual(result[7]?.value, 700)
        XCTAssertNil(result[8])
        XCTAssertEqual(result[9]?.value, 900)
    }

    func testEmptyHistoryDoesNotInventEras() throws {
        let fixture = try PayoutOperationFixture()
        let wrapper: CompoundOperationWrapper<[EraIndex: fearless.StringScaleMapper<BigUInt>]> =
            try fixture.service.createFetchHistoryByEraOperation(
                dependingOn: fixture.base.result([]), engine: fixture.engine,
                codingFactoryOperation: fixture.base.result(fixture.runtime.factory),
                path: .totalValidatorReward
            )
        XCTAssertTrue(try fixture.execute(wrapper).isEmpty)
    }

    func testHistoryRequestFailurePreservesError() throws {
        let fixture = try PayoutOperationFixture()
        fixture.storage.failure = NSError(domain: "history values", code: 13)
        let wrapper: CompoundOperationWrapper<[EraIndex: fearless.StringScaleMapper<BigUInt>]> =
            try fixture.service.createFetchHistoryByEraOperation(
                dependingOn: fixture.base.result([7]), engine: fixture.engine,
                codingFactoryOperation: fixture.base.result(fixture.runtime.factory),
                path: .totalValidatorReward
            )
        XCTAssertThrowsError(try fixture.execute(wrapper)) {
            XCTAssertEqual(($0 as NSError).domain, "history values")
        }
    }

    func testControllerFetchDropsOnlyAbsentValues() throws {
        let fixture = try PayoutOperationFixture()
        try fixture.storage.put(.controller, value: fixture.base.first.base64EncodedString())
        try fixture.storage.put(.controller, value: nil)
        try fixture.storage.put(.controller, value: fixture.base.second.base64EncodedString())
        let wrapper: CompoundOperationWrapper<[Data]> = try fixture.service.createFetchAndMapOperation(
            dependingOn: fixture.base
                .result([fixture.base.first, fixture.base.nominator, fixture.base.second]),
            codingFactoryOperation: fixture.base.result(fixture.runtime.factory), path: .controller
        )
        XCTAssertEqual(try fixture.execute(wrapper), [fixture.base.first, fixture.base.second])
    }

    func testMissingFetchDependencyDoesNotQueryStorage() throws {
        let fixture = try PayoutOperationFixture()
        let dependency: BaseOperation<[Data]> = fixture.base.failure()
        let wrapper: CompoundOperationWrapper<[Data]> = try fixture.service.createFetchAndMapOperation(
            dependingOn: dependency, codingFactoryOperation: fixture.base.result(fixture.runtime.factory),
            path: .controller
        )
        XCTAssertThrowsError(try fixture.execute(wrapper))
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testEraAndAccountPreferencesKeepBothKeys() throws {
        let fixture = try PayoutOperationFixture()
        try fixture.storage.put(.erasPrefs, value: ["commission": "100000000", "blocked": false])
        try fixture.storage.put(.erasPrefs, value: ["commission": "200000000", "blocked": true])
        let wrapper: CompoundOperationWrapper<[EraIndex: [Data: ValidatorPrefs]]> =
            try fixture.service.createCreateHistoryByEraAccountIdOperation(
                dependingOn: fixture.base.result([fixture.base.first: [7, 8]]),
                codingFactoryOperation: fixture.base.result(fixture.runtime.factory), path: .erasPrefs
            )
        let result = try fixture.execute(wrapper)
        XCTAssertEqual(result[7]?[fixture.base.first]?.commission, 100_000_000)
        XCTAssertEqual(result[8]?[fixture.base.first]?.commission, 200_000_000)
        XCTAssertEqual(result[8]?[fixture.base.first]?.blocked, true)
    }

    func testMissingEraPreferenceDoesNotShiftFollowingEra() throws {
        let fixture = try PayoutOperationFixture()
        try fixture.storage.put(.erasPrefs, value: nil)
        try fixture.storage.put(.erasPrefs, value: ["commission": "200000000", "blocked": true])
        let wrapper: CompoundOperationWrapper<[EraIndex: [Data: ValidatorPrefs]]> =
            try fixture.service.createCreateHistoryByEraAccountIdOperation(
                dependingOn: fixture.base.result([fixture.base.first: [7, 8]]),
                codingFactoryOperation: fixture.base.result(fixture.runtime.factory), path: .erasPrefs
            )
        let result = try fixture.execute(wrapper)
        XCTAssertNil(result[7])
        XCTAssertEqual(result[8]?[fixture.base.first]?.commission, 200_000_000)
    }

    func testPreferenceRequestFailureDoesNotBecomeEmptyMap() throws {
        let fixture = try PayoutOperationFixture()
        fixture.storage.failure = NSError(domain: "era preferences", code: 2)
        let wrapper: CompoundOperationWrapper<[EraIndex: [Data: ValidatorPrefs]]> =
            try fixture.service.createCreateHistoryByEraAccountIdOperation(
                dependingOn: fixture.base.result([fixture.base.first: [7]]),
                codingFactoryOperation: fixture.base.result(fixture.runtime.factory), path: .erasPrefs
            )
        XCTAssertThrowsError(try fixture.execute(wrapper))
    }
}
