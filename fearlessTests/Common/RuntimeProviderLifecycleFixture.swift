@testable import fearless
import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import XCTest

final class RuntimeProviderLifecycleFixture {
    let cold = RuntimeSnapshotFactoryProbe()
    let hot = RuntimeHotSnapshotFactoryProbe()
    let queue = RuntimeSnapshotQueueProbe()
    let events = RuntimeSnapshotEventProbe()
    let chain: ChainModel
    let provider: fearless.RuntimeProvider
    let metadata: fearless.RuntimeMetadataItem
    let types = Data("{\"runtime_id\":1,\"types\":{}}".utf8)
    let paths = ["System": ["Account"]]

    init(
        hasMetadata: Bool = true, hasTypes: Bool = true, hasHotFactory: Bool = true,
        timeoutScheduler: RuntimeProviderTimeoutScheduling = RuntimeProviderTimeoutScheduler()
    ) {
        chain = ChainModel(
            rank: nil, disabled: false, chainId: "runtime-chain", paraId: nil, name: "Runtime",
            xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            iosMinAppVersion: nil, identityChain: nil
        )
        metadata = fearless.RuntimeMetadataItem(
            chain: "runtime-chain", version: 1, txVersion: 3, metadata: Data([1, 2, 3])
        )
        provider = fearless.RuntimeProvider(
            chainModel: chain, snapshotOperationFactory: cold,
            snapshotHotOperationFactory: hasHotFactory ? hot : nil,
            eventCenter: events, operationQueue: queue,
            repository: AnyDataProviderRepository(CrossChainRuntimeRepository()),
            usedRuntimePaths: paths, chainMetadata: hasMetadata ? metadata : nil,
            chainTypes: hasTypes ? types : nil, timeoutScheduler: timeoutScheduler
        )
    }

    deinit {
        events.onReady = nil
        provider.cleanup()
        queue.submitted.forEach { $0.completionBlock = nil }
    }

    func snapshot(version: UInt32 = 1, txVersion: UInt32 = 3) throws -> RuntimeSnapshot {
        let base = try XCTUnwrap(StakingConstantRuntime().snapshot)
        return RuntimeSnapshot(
            typeRegistryCatalog: base.typeRegistryCatalog, specVersion: version,
            txVersion: txVersion, metadata: base.metadata
        )
    }

    func metadataEvent(
        version: UInt32 = 2, chainId: String = "runtime-chain"
    ) -> RuntimeMetadataSyncCompleted {
        RuntimeMetadataSyncCompleted(
            chainId: chainId,
            version: fearless.RuntimeVersion(specVersion: version, transactionVersion: version + 2),
            metadata: fearless.RuntimeMetadataItem(
                chain: chainId, version: version, txVersion: version + 2, metadata: Data([UInt8(version)])
            )
        )
    }

    func typesEvent(version: Int, chainId: String = "runtime-chain") -> RuntimeChainsTypesSyncCompleted {
        RuntimeChainsTypesSyncCompleted(
            versioningMap: [chainId: Data("{\"runtime_id\":\(version),\"types\":{}}".utf8)]
        )
    }
}
