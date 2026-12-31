import SSFRuntimeCodingService
import XCTest
@testable import fearless

@MainActor
final class DeprecatedAccountDiscoveryTests: XCTestCase {
    func testEmptyChainCatalogDoesNotRequestRuntimeOrStorage() async throws {
        let fixture = try DeprecatedAccountFixture(in: self, chains: [])
        let issue = try await fixture.result()
        XCTAssertNil(issue)
        XCTAssertTrue(fixture.registry.requestedRuntimeChains.isEmpty)
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testNonStakingAssetsAreNotScannedForMigration() async throws {
        let fixture = try DeprecatedAccountFixture(in: self, chains: [DeprecatedAccountFixture.chain(staking: false)])
        let issue = try await fixture.result()
        XCTAssertNil(issue)
        XCTAssertTrue(fixture.registry.requestedRuntimeChains.isEmpty)
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testLegacyRuntimeWithControllerArgumentDoesNotReadStakingStorage() async throws {
        let fixture = try DeprecatedAccountFixture(in: self, legacy: true)
        let issue = try await fixture.result()
        XCTAssertNil(issue)
        XCTAssertEqual(fixture.registry.requestedRuntimeChains, [fixture.chain.chainId])
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testUnavailableRuntimeFailsInsteadOfClaimingTheWalletWasScanned() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        fixture.registry.hasRuntime = false
        do {
            _ = try await fixture.result()
            XCTFail("Runtime absence must remain an explicit failure")
        } catch {
            guard case fearless.RuntimeProviderError.providerUnavailable = error else {
                return XCTFail("Unexpected runtime error: \(error)")
            }
        }
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testRuntimeOperationFailureIsReportedAsUnavailable() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        fixture.registry.runtime.failure = DeprecatedAccountFailure.runtime
        do {
            _ = try await fixture.result()
            XCTFail("Failed runtime retrieval must not be a successful scan")
        } catch {
            guard case fearless.RuntimeProviderError.providerUnavailable = error else {
                return XCTFail("Unexpected runtime error: \(error)")
            }
        }
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }

    func testTwoStakingAssetsShareOneRuntimeLookupForTheirChain() async throws {
        let chain = DeprecatedAccountFixture.chain(assets: 2)
        let fixture = try DeprecatedAccountFixture(in: self, chains: [chain])
        let issue = try await fixture.result()
        XCTAssertNil(issue)
        XCTAssertEqual(fixture.registry.requestedRuntimeChains, [chain.chainId])
        XCTAssertEqual(fixture.storage.requestedPaths.filter { $0.itemName == "Bonded" }.count, 2)
        XCTAssertEqual(fixture.storage.requestedPaths.filter { $0.itemName == "Ledger" }.count, 2)
    }

    func testDifferentStakingChainsEachUseTheirOwnRuntimeLookup() async throws {
        let chains = [DeprecatedAccountFixture.chain("migration-one"), DeprecatedAccountFixture.chain("migration-two")]
        let fixture = try DeprecatedAccountFixture(in: self, chains: chains)
        let issue = try await fixture.result()
        XCTAssertNil(issue)
        XCTAssertEqual(Set(fixture.registry.requestedRuntimeChains), Set(chains.map(\.chainId)))
        XCTAssertEqual(fixture.registry.requestedRuntimeChains.count, 2)
    }

    func testASecondScanReadsTheUpdatedCatalogRatherThanReusingOldChains() async throws {
        let fixture = try DeprecatedAccountFixture(in: self, chains: [])
        let first = try await fixture.result()
        XCTAssertNil(first)
        try fixture.chains.replace([fixture.chain])
        try fixture.controller(DeprecatedAccountFixture.account(2))
        let second = try await fixture.result()
        guard case .controller = second else { return XCTFail("New catalog entry was not scanned") }
        XCTAssertEqual(fixture.chains.fetchAllCount, 2)
    }

    func testFailedCatalogReadCannotInventAMigrationWarning() async throws {
        let fixture = try DeprecatedAccountFixture(in: self)
        fixture.chains.failure = DeprecatedAccountFailure.repository
        let issue = try? await fixture.result()
        XCTAssertNil(issue)
        XCTAssertEqual(fixture.chains.fetchAllCount, 1)
        XCTAssertTrue(fixture.registry.requestedRuntimeChains.isEmpty)
        XCTAssertTrue(fixture.storage.requestedPaths.isEmpty)
    }
}
