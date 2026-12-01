import RobinHood
import SSFRuntimeCodingService
import XCTest
@testable import fearless

final class RelaySlashWindowContractTests: XCTestCase {
    func testEstablishedChainQueriesTheInclusiveDeferredWindow() throws {
        XCTAssertEqual(try requestedEras(active: 10, deferred: 2), ["8", "9", "10"])
    }

    func testYoungChainQueriesEveryExistingEraWithoutUnderflow() throws {
        XCTAssertEqual(try requestedEras(active: 2, deferred: 10), ["0", "1", "2"])
    }

    func testEqualEraAndDeferDurationIncludesGenesis() throws {
        XCTAssertEqual(try requestedEras(active: 2, deferred: 2), ["0", "1", "2"])
    }

    func testZeroDeferDurationIncludesCurrentEra() throws {
        XCTAssertEqual(try requestedEras(active: 5, deferred: 0), ["5"])
    }

    func testGenesisIncludesEraZero() throws {
        XCTAssertEqual(try requestedEras(active: 0, deferred: 0), ["0"])
    }

    func testActiveEraFailurePropagatesWithoutIssuingStorageRequest() throws {
        let fixture = RelayValidatorMergeFixture()
        let storage = RelaySlashStorage()
        let factory = fixture.factory(registry: RelaySlashRegistry(), storage: storage)
        let wrapper = factory.createUnappliedSlashesWrapper(
            dependingOn: { throw NSError(domain: "active era", code: 1) },
            runtime: fixture.failure(), slashDefer: fixture.result(2)
        )
        XCTAssertThrowsError(try fixture.execute(wrapper)) { error in
            XCTAssertEqual((error as NSError).domain, "active era")
        }
        XCTAssertTrue(storage.requestedEras.isEmpty)
    }

    func testDeferredDurationFailurePropagatesWithoutQuery() throws {
        let fixture = RelayValidatorMergeFixture()
        let storage = RelaySlashStorage()
        let factory = fixture.factory(registry: RelaySlashRegistry(), storage: storage)
        let wrapper = factory.createUnappliedSlashesWrapper(
            dependingOn: { 10 }, runtime: fixture.failure(), slashDefer: fixture.failure()
        )
        XCTAssertThrowsError(try fixture.execute(wrapper)) { error in
            XCTAssertEqual((error as NSError).domain, "fixture")
        }
        XCTAssertTrue(storage.requestedEras.isEmpty)
    }

    private func requestedEras(active: UInt32, deferred: UInt32) throws -> [String] {
        let fixture = RelayValidatorMergeFixture()
        let storage = RelaySlashStorage()
        let factory = fixture.factory(registry: RelaySlashRegistry(), storage: storage)
        let wrapper = factory.createUnappliedSlashesWrapper(
            dependingOn: { active }, runtime: fixture.failure(), slashDefer: fixture.result(deferred)
        )
        let result = try fixture.execute(wrapper)
        XCTAssertTrue(result.isEmpty)
        return storage.requestedEras
    }
}
