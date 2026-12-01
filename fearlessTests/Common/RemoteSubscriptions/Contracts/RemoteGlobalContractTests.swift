import Foundation
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class RemoteGlobalContractTests: XCTestCase {
    func testRelayGlobalSubscriptionRequestsAllSixPathsAndStoresTheirChainScopedUpdate() async throws {
        let fixture = try RemoteContractFixture(in: self)
        let service = StakingRemoteSubscriptionService(
            chainRegistry: fixture.registry, repository: AnyDataProviderRepository(fixture.repository),
            operationManager: fixture.manager, logger: fixture.logger
        )
        fixture.service = service
        let completion = RemoteContractCompletion()
        let identifier = service.attachToGlobalData(
            for: fixture.asset.chain.chainId,
            queue: .main,
            closure: completion.receive,
            stakingType: .relaychain
        )
        XCTAssertNotNil(identifier)
        await fulfillment(of: [completion.received], timeout: 3)
        let paths: [fearless.StorageCodingPath] = [
            .activeEra, .currentEra, .totalIssuance, .minNominatorBond, .maxNominatorsCount, .counterForNominators
        ]
        XCTAssertEqual(fixture.engine.requests.last?.keys, [try paths.map {
            try RemoteContractMetadata.remote($0).toHex(includePrefix: true)
        }])
        let remote = try RemoteContractMetadata.remote(.activeEra).toHex(includePrefix: true)
        try await fixture.performBatch(in: self) { try fixture.engine.emit([[remote, "0x07"]], to: fixture.latestId()) }
        let local = try LocalStorageKeyFactory().createFromStoragePath(.activeEra, chainId: fixture.asset.chain.chainId)
        XCTAssertEqual(fixture.repository.values, [ChainStorageItem(identifier: local, data: Data([7]))])
    }

    func testParachainAndRelayGlobalConsumersDoNotShareDifferentRemoteKeySets() async throws {
        let fixture = try RemoteContractFixture(in: self)
        let service = StakingRemoteSubscriptionService(
            chainRegistry: fixture.registry, repository: AnyDataProviderRepository(fixture.repository),
            operationManager: fixture.manager, logger: fixture.logger
        )
        fixture.service = service
        let para = RemoteContractCompletion()
        let relay = RemoteContractCompletion()
        _ = service.attachToGlobalData(
            for: fixture.asset.chain.chainId,
            queue: .main,
            closure: para.receive,
            stakingType: .parachain
        )
        await fulfillment(of: [para.received], timeout: 3)
        _ = service.attachToGlobalData(
            for: fixture.asset.chain.chainId,
            queue: .main,
            closure: relay.receive,
            stakingType: .relaychain
        )
        await fulfillment(of: [relay.received], timeout: 3)
        XCTAssertEqual(fixture.engine.requests.map { $0.keys.first?.count }, [1, 6])
        XCTAssertEqual(fixture.runtime.fetchCount, 2)
    }

    func testCrowdloanBlockSubscriptionDeliversRealStorageUpdatesAndAcknowledgesDetach() async throws {
        let fixture = try RemoteContractFixture(in: self)
        let service = CrowdloanRemoteSubscriptionService(
            chainRegistry: fixture.registry, repository: AnyDataProviderRepository(fixture.repository),
            operationManager: fixture.manager, logger: fixture.logger
        )
        fixture.service = service
        let attached = RemoteContractCompletion()
        let identifier = try XCTUnwrap(service.attach(
            for: fixture.asset.chain.chainId,
            runningCompletionIn: .main,
            completion: attached.receive
        ))
        await fulfillment(of: [attached.received], timeout: 3)
        let remote = try RemoteContractMetadata.remote(.blockNumber).toHex(includePrefix: true)
        XCTAssertEqual(fixture.engine.requests.last?.keys, [[remote]])
        try await fixture.performBatch(in: self) { try fixture.engine.emit([[remote, "0x0a"]], to: fixture.latestId()) }
        let local = try LocalStorageKeyFactory().createFromStoragePath(
            .blockNumber, chainId: fixture.asset.chain.chainId
        )
        XCTAssertEqual(fixture.repository.values.first?.identifier, local)
        XCTAssertEqual(fixture.repository.values.first?.data, Data([10]))
        let detached = RemoteContractCompletion()
        service.detach(
            for: identifier,
            chainId: fixture.asset.chain.chainId,
            runningCompletionIn: .main,
            completion: detached.receive
        )
        await fulfillment(of: [detached.received], timeout: 3)
        XCTAssertEqual(detached.outcomes, ["success"])
    }
}
