import Foundation
import RobinHood
import SSFChainConnection
import SSFChainRegistry
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import Web3
import XCTest
import enum SSFExtrinsicKit.ExtrinsicGenesisHashError
@testable import SSFXCM

/// The extrinsic service SSFXCM prepares for the origin chain of a route is bound to the catalog id
/// of that chain: a node that serves another network cannot get a fee quote or a signature from it.
final class XcmGenesisBindingTests: XCTestCase {
    private let kusama = "b0a8d493285c2df73290dfb7e61f870f17b41801197a149ca93654499ea3dafe"

    func testPreparedServiceIsBoundToTheOriginChainId() async throws {
        let origin = ChainModelGenerator.generate(count: 1)[0]
        let originId = origin.chainId
        let engine = ScriptedNodeEngine(genesis: kusama)
        let registry = StubXcmChainRegistry(chain: origin, connection: engine)
        let container = XcmDependencyContainer(
            chainRegistry: registry,
            fromChainData: XcmAssembly.FromChainData(
                chainId: originId,
                cryptoType: .sr25519,
                chainMetadata: nil,
                accountId: Data(repeating: 1, count: 32),
                signingWrapperData: XcmAssembly.SigningWrapperData(
                    publicKeyData: Data(),
                    secretKeyData: Data()
                ),
                chainType: .substrate
            )
        )

        let dependencies = try await container.prepareDeps()

        let finished = expectation(description: "fee estimate finished")
        var outcome: Error?
        dependencies.extrinsicService.estimateFee({ $0 }, runningIn: .main) { result in
            if case let .failure(error) = result {
                outcome = error
            }
            finished.fulfill()
        }

        await fulfillment(of: [finished], timeout: 30)
        XCTAssertEqual(
            outcome as? ExtrinsicGenesisHashError,
            .mismatch(expected: "0x" + originId.lowercased(), reported: "0x" + kusama)
        )
        XCTAssertTrue(engine.requests(for: RPCMethod.paymentInfo).isEmpty)
    }
}

private final class StubXcmChainRegistry: SSFChainRegistry.ChainRegistryProtocol {
    struct Unsupported: Error {}

    private let chain: ChainModel
    private let connection: JSONRPCEngine
    private let runtime = UnavailableRuntimeProvider()

    init(chain: ChainModel, connection: JSONRPCEngine) {
        self.chain = chain
        self.connection = connection
    }

    func getRuntimeProvider(
        chainId _: ChainModel.Id,
        usedRuntimePaths _: [String: [String]],
        runtimeItem _: RuntimeMetadataItemProtocol?
    ) async throws -> RuntimeProviderProtocol {
        runtime
    }

    func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? {
        runtime
    }

    func getSubstrateConnection(for _: ChainModel) throws -> SubstrateConnection {
        connection
    }

    func getEthereumConnection(for _: ChainModel) throws -> Web3EthConnection {
        throw Unsupported()
    }

    func getChain(for _: ChainModel.Id) async throws -> ChainModel {
        chain
    }

    func getChains() async throws -> [ChainModel] {
        [chain]
    }

    func getReadySnapshot(
        chainId _: ChainModel.Id,
        usedRuntimePaths _: [String: [String]],
        runtimeItem _: RuntimeMetadataItemProtocol?
    ) async throws -> RuntimeSnapshot {
        throw Unsupported()
    }
}

/// A runtime that is not loaded. A node of another network must be refused without it, and a real
/// provider would wait twenty seconds for metadata that never arrives.
private final class UnavailableRuntimeProvider: RuntimeProviderProtocol {
    struct Unavailable: Error {}

    var runtimeSpecVersion: RuntimeSpecVersion { .defaultVersion }
    var snapshot: RuntimeSnapshot? { nil }

    func setup() {}
    func cleanup() {}
    func setupHot() {}

    func readySnapshot() async throws -> RuntimeSnapshot {
        throw Unavailable()
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        let operation = BaseOperation<RuntimeCoderFactoryProtocol>()
        operation.result = .failure(Unavailable())
        return operation
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        throw Unavailable()
    }
}
