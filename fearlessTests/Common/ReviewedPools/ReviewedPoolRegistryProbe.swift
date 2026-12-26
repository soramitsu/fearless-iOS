import Foundation
import SSFChainRegistry
import SSFChainConnection
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

final class ReviewedPoolRegistryProbe: ChainRegistryProtocolStub, SSFChainRegistry.ChainRegistryProtocol, @unchecked Sendable {
    var currentChain: ChainModel?
    var runtime: BridgeRuntimeProbe?
    var engine: PoolOperationEngine? = PoolOperationEngine()

    override func getChain(for _: ChainModel.Id) -> ChainModel? {
        currentChain
    }

    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? {
        runtime
    }

    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? {
        engine
    }

    func getRuntimeProvider(chainId _: ChainModel.Id, usedRuntimePaths _: [String: [String]], runtimeItem _: RuntimeMetadataItemProtocol?) async throws -> SSFRuntimeCodingService.RuntimeProviderProtocol {
        try XCTUnwrap(runtime)
    }

    func getSubstrateConnection(for _: ChainModel) throws -> SSFChainConnection.SubstrateConnection {
        XCTFail("Unexpected live connection"); throw ReviewedPoolFixtureError.remote
    }

    func getEthereumConnection(for _: ChainModel) throws -> SSFChainConnection.Web3EthConnection {
        XCTFail("Unexpected live Ethereum connection"); throw ReviewedPoolFixtureError.remote
    }

    func getChain(for _: ChainModel.Id) async throws -> ChainModel {
        try XCTUnwrap(currentChain)
    }

    func getChains() async throws -> [ChainModel] {
        currentChain.map { [$0] } ?? []
    }

    func getReadySnapshot(chainId _: ChainModel.Id, usedRuntimePaths _: [String: [String]], runtimeItem _: RuntimeMetadataItemProtocol?) async throws -> RuntimeSnapshot {
        try XCTUnwrap(runtime?.snapshot)
    }
}
