import Foundation
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

enum RemoteContractError: Error { case runtime, subscription, read, write, unexpectedCall }

enum RemoteContractMetadata {
    static let accountPaths: [fearless.StorageCodingPath] = [
        .account, .controller, .stakingLedger, .nominators, .validatorPrefs, .payee,
        .delegatorState, .delegationScheduledRequests, .stakingPoolMembers
    ]
    static let globalPaths: [fearless.StorageCodingPath] = [
        .activeEra, .currentEra, .totalIssuance, .minNominatorBond,
        .maxNominatorsCount, .counterForNominators, .blockNumber
    ]

    static func coder(legacyHex: Bool = false, omit: fearless.StorageCodingPath? = nil) throws
        -> RuntimeCoderFactoryProtocol {
        let accountType = legacyHex ? "H256" : "AccountId32"
        let paths = (accountPaths + globalPaths).filter { $0 != omit }
        let groups = Dictionary(grouping: paths, by: { $0.moduleName })
        let modules = groups.keys.sorted().enumerated().map { index, name in
            let entries = groups[name, default: []].map { path in
                let type: StorageEntryType
                if accountPaths.contains(path) {
                    type = .map(MapEntry(
                        hasher: .identity,
                        key: accountType,
                        value: "u32",
                        unused: false
                    ))
                } else {
                    type = .plain(PlainEntry(stringValue: "u32"))
                }
                return RuntimeMetadataV1.StorageEntryMetadata(
                    name: path.itemName, modifier: .optional, type: type,
                    defaultValue: Data(), documentation: []
                )
            }
            return RuntimeMetadataV1.ModuleMetadata(
                name: name, storage: .init(prefix: name, entries: entries), calls: nil,
                events: nil, constants: [], errors: [], index: UInt8(index)
            )
        }
        let metadata = try RuntimeMetadata.v1(modules: modules, extrinsic: .init(version: 4, signedExtensions: []))
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            Data(#"{"types":{"AccountId32":"[u8; 32]"}}"#.utf8), runtimeMetadata: metadata, usedRuntimePaths: [:]
        )
        let factory = TestRuntimeCoderFactory(catalog: catalog, specVersion: 1, txVersion: 1, metadata: metadata)
        try validateAccountEncoding(factory, type: accountType, legacyHex: legacyHex)
        return factory
    }

    private static func validateAccountEncoding(
        _ factory: RuntimeCoderFactoryProtocol, type: String, legacyHex: Bool
    ) throws {
        let account = Data((0 ..< 32).map { UInt8($0) })
        let json: JSON
        if legacyHex {
            json = try account.toHex(includePrefix: true).toScaleCompatibleJSON()
        } else {
            json = try account.toScaleCompatibleJSON()
        }
        let encoder = factory.createEncoder()
        try encoder.append(json: json, type: type)
        let encoded = try encoder.encode()
        XCTAssertEqual(encoded, account, "Account alias must encode exactly the independent 32-byte SCALE key")
        let decoder = try factory.createDecoder(from: encoded)
        XCTAssertEqual(try decoder.read(type: type), json)
        XCTAssertEqual(decoder.remained, 0)
    }

    static func remote(_ path: fearless.StorageCodingPath, account: Data? = nil) throws -> Data {
        let prefix = try StorageKeyFactory().createStorageKey(moduleName: path.moduleName, storageName: path.itemName)
        return prefix + (account ?? Data())
    }
}

final class RemoteContractRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    let factory: RuntimeCoderFactoryProtocol
    var failure: Error?
    var holdNext = false
    private let lock = NSLock()
    private var gates: [BlockOperation] = []
    private(set) var fetchCount = 0

    init(legacyHex: Bool = false, omit: fearless.StorageCodingPath? = nil) throws {
        factory = try RemoteContractMetadata.coder(legacyHex: legacyHex, omit: omit)
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot { throw RemoteContractError.unexpectedCall }
    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol { factory }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        lock.lock()
        defer { lock.unlock() }
        fetchCount += 1
        let capturedFailure = failure
        let operation = ClosureOperation<RuntimeCoderFactoryProtocol> { [factory] in
            if let error = capturedFailure { throw error }
            return factory
        }
        if holdNext {
            holdNext = false
            let gate = BlockOperation {}
            gates.append(gate)
            operation.addDependency(gate)
        }
        return operation
    }

    func releaseGates() {
        lock.lock()
        let pending = gates
        gates.removeAll()
        lock.unlock()
        pending.forEach { $0.start() }
    }
}

final class RemoteContractRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let runtime: RemoteContractRuntime
    var engine = RemoteContractEngine()
    var hasRuntime = true
    var hasConnection = true
    init(runtime: RemoteContractRuntime) { self.runtime = runtime }
    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ? runtime : nil }
    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { hasConnection ? engine : nil }
}
