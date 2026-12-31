import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
@testable import fearless

final class EraPagingCoder: RuntimeCoderFactoryProtocol {
    let base: RuntimeCoderFactoryProtocol
    let metadata: RuntimeMetadata
    var specVersion: UInt32 { base.specVersion }
    var txVersion: UInt32 { base.txVersion }
    init(paths: [String]) throws {
        let keys = [
            "ErasStakers": "u32", "ErasStakersOverview": "EraOverviewKey",
            "ErasStakersPaged": "EraPagedKey", "Validators": "EraAccount"
        ]
        let entries = paths.map { path in
            RuntimeMetadataV1.StorageEntryMetadata(
                name: path, modifier: .optional,
                type: .map(MapEntry(
                    hasher: .twox64Concat,
                    key: keys[path] ?? "u32",
                    value: "u32",
                    unused: false
                )),
                defaultValue: Data(), documentation: []
            )
        }
        metadata = try RuntimeMetadata.v1(
            modules: [.init(
                name: "Staking",
                storage: .init(prefix: "Staking", entries: entries),
                calls: nil,
                events: nil,
                constants: [],
                errors: [],
                index: 1
            )],
            extrinsic: .init(version: 4, signedExtensions: [])
        )
        let definitions = try JSONSerialization.data(withJSONObject: ["types": [
            "EraAccount": "[u8; 32]",
            "EraOverviewKey": "(u32, EraAccount)",
            "EraPagedKey": "(u32, EraAccount, u32)"
        ]])
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            definitions, runtimeMetadata: metadata, usedRuntimePaths: [:]
        )
        base = TestRuntimeCoderFactory(catalog: catalog, specVersion: 1, txVersion: 1, metadata: metadata)
    }

    func createEncoder() -> DynamicScaleEncoding { base.createEncoder() }
    func createDecoder(from data: Data) throws -> DynamicScaleDecoding {
        // Runtime values are injected as JSON; key tuples use the real SCALE decoder.
        if data.first == "{".utf8.first { return AccountFetchingDecoder(data: data) }
        return try base.createDecoder(from: data)
    }
}

final class EraPagingRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: EraPagingCoder
    var factoryError: Error?
    init(paths: [String]) throws { factory = try EraPagingCoder(paths: paths) }
    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot {
        throw SSFRuntimeCodingService.RuntimeProviderError.providerUnavailable
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        ClosureOperation {
            if let error = self.factoryError { throw error }
            return self.factory
        }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol { factory }
}

final class EraPagingLogger: LoggerProtocol {
    private let lock = NSLock()
    private var messages: [String] = []
    private var handler: (() -> Void)?
    var onError: (() -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return handler }
        set { lock.lock(); defer { lock.unlock() }; handler = newValue }
    }

    var errors: [String] {
        lock.lock(); defer { lock.unlock() }; return messages
    }

    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
    func error(message: String, file _: String, function _: String, line _: Int) {
        lock.lock()
        messages.append(message)
        let callback = handler
        lock.unlock()
        callback?()
    }

    func customError(error: Error, file: String, function: String, line: Int) {
        self.error(message: String(describing: error), file: file, function: function, line: line)
    }
}
