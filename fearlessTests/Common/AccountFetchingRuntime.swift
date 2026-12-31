@testable import fearless
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils

final class AccountFetchingCoder: RuntimeCoderFactoryProtocol {
    let base: RuntimeCoderFactoryProtocol
    let metadata: RuntimeMetadata
    var specVersion: UInt32 { base.specVersion }
    var txVersion: UInt32 { base.txVersion }
    init() throws {
        base = try RuntimeCodingServiceStub.createWestendCodingFactory()
        let paths: [fearless.StorageCodingPath] = [.account, .tokens, .assetsAccount]
        let modules = paths.enumerated().map { index, path in
            RuntimeMetadataV1.ModuleMetadata(
                name: path.moduleName,
                storage: .init(prefix: path.moduleName, entries: [.init(
                    name: path.itemName, modifier: .optional, type: .plain(PlainEntry(stringValue: "AccountFixture")),
                    defaultValue: Data(), documentation: []
                )]), calls: nil, events: nil, constants: [], errors: [], index: UInt8(index)
            )
        }
        metadata = try RuntimeMetadata.v1(modules: modules, extrinsic: .init(version: 4, signedExtensions: []))
    }

    func createEncoder() -> DynamicScaleEncoding { base.createEncoder() }
    func createDecoder(from data: Data) throws -> DynamicScaleDecoding { AccountFetchingDecoder(data: data) }
}

final class AccountFetchingRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: RuntimeCoderFactoryProtocol
    var failure: Error?
    init(realRuntime: Bool = false) throws {
        factory = try realRuntime ? RuntimeCodingServiceStub.createWestendCodingFactory() : AccountFetchingCoder()
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot {
        throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        ClosureOperation {
            if let failure = self.failure { throw failure }
            return self.factory
        }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        if let failure = failure { throw failure }
        return factory
    }
}

final class AccountFetchingRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    var hasRuntime = true
    let runtime: AccountFetchingRuntime
    init(runtime: AccountFetchingRuntime) { self.runtime = runtime }
    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ? runtime : nil }
}
