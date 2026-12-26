@testable import fearless
import XCTest

final class RuntimeProviderUpdateContractTests: XCTestCase {
    func testMetadataForAnotherChainCannotCancelCurrentBuild() {
        let fixture = RuntimeProviderLifecycleFixture(); fixture.provider.setup()
        fixture.provider
            .processRuntimeChainMetadataSyncCompleted(event: fixture.metadataEvent(chainId: "other"))
        XCTAssertEqual(fixture.cold.requests.count, 1)
        XCTAssertFalse(fixture.queue.submitted[0].isCancelled)
    }

    func testIdenticalMetadataDoesNotRestartBuild() {
        let fixture = RuntimeProviderLifecycleFixture(); fixture.provider.setup()
        let event = RuntimeMetadataSyncCompleted(
            chainId: fixture.chain.chainId,
            version: fearless.RuntimeVersion(specVersion: 1, transactionVersion: 3),
            metadata: fixture.metadata
        )
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: event)
        XCTAssertEqual(fixture.cold.requests.count, 1)
        XCTAssertFalse(fixture.queue.submitted[0].isCancelled)
    }

    func testNewMetadataCancelsPendingBuildAndUsesExactNewMetadata() {
        let fixture = RuntimeProviderLifecycleFixture(); fixture.provider.setup()
        let event = fixture.metadataEvent()
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: event)
        XCTAssertEqual(fixture.cold.requests.count, 2)
        XCTAssertEqual(fixture.cold.requests.last?.metadata, event.metadata)
        XCTAssertTrue(fixture.queue.submitted[0].isCancelled)
        XCTAssertFalse(fixture.queue.submitted[1].isCancelled)
    }

    func testRepeatedNewMetadataEventDoesNotDuplicateBuild() {
        let fixture = RuntimeProviderLifecycleFixture()
        let event = fixture.metadataEvent()
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: event)
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: event)
        XCTAssertEqual(fixture.cold.requests.count, 1)
        XCTAssertFalse(fixture.queue.submitted[0].isCancelled)
    }

    func testSetupAfterMetadataUpdateRetainsLatestMetadata() {
        let fixture = RuntimeProviderLifecycleFixture(); let event = fixture.metadataEvent()
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: event)
        fixture.provider.cleanup(); fixture.provider.setup()
        XCTAssertEqual(fixture.cold.requests.last?.metadata, event.metadata)
    }

    func testTypeUpdateAfterMetadataUpdateUsesLatestMetadata() {
        let fixture = RuntimeProviderLifecycleFixture(); let event = fixture.metadataEvent()
        fixture.provider.processRuntimeChainMetadataSyncCompleted(event: event)
        let types = fixture.typesEvent(version: 2)
        fixture.provider.processRuntimeChainsTypesSyncCompleted(event: types)
        XCTAssertEqual(fixture.cold.requests.last?.metadata, event.metadata)
        XCTAssertEqual(fixture.cold.requests.last?.types, types.versioningMap[fixture.chain.chainId])
    }

    func testTypesForAnotherChainCannotCancelCurrentBuild() {
        let fixture = RuntimeProviderLifecycleFixture(); fixture.provider.setup()
        fixture.provider.processRuntimeChainsTypesSyncCompleted(event: fixture.typesEvent(
            version: 2,
            chainId: "other"
        ))
        XCTAssertEqual(fixture.cold.requests.count, 1)
        XCTAssertFalse(fixture.queue.submitted[0].isCancelled)
    }

    func testUnchangedRuntimeIdentifierDoesNotRestartCurrentBuild() {
        let fixture = RuntimeProviderLifecycleFixture(); fixture.provider.setup()
        fixture.provider.processRuntimeChainsTypesSyncCompleted(event: fixture.typesEvent(version: 1))
        XCTAssertEqual(fixture.cold.requests.count, 1)
        XCTAssertFalse(fixture.queue.submitted[0].isCancelled)
    }

    func testNewRuntimeIdentifierCancelsOldBuildAndPersistsTypes() {
        let fixture = RuntimeProviderLifecycleFixture(); fixture.provider.setup()
        let event = fixture.typesEvent(version: 2)
        fixture.provider.processRuntimeChainsTypesSyncCompleted(event: event)
        XCTAssertTrue(fixture.queue.submitted[0].isCancelled)
        XCTAssertEqual(fixture.cold.requests.last?.types, event.versioningMap[fixture.chain.chainId])
        fixture.provider.cleanup(); fixture.provider.setup()
        XCTAssertEqual(fixture.cold.requests.last?.types, event.versioningMap[fixture.chain.chainId])
    }
}
