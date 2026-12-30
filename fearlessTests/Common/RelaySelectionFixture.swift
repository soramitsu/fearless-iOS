import BigInt
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest
@testable import fearless

final class RelaySelectionRegistry: ChainRegistryProtocolStub, @unchecked Sendable {
    let runtime: RelayValidatorRuntimeProvider
    let engine = MockConnection()
    var hasConnection = true
    var hasRuntime = true
    init(runtime: RelayValidatorRuntimeProvider) { self.runtime = runtime }
    override func getConnection(for _: ChainModel.Id) -> JSONRPCEngine? { hasConnection ? engine : nil }
    override func getRuntimeProvider(for _: ChainModel.Id) -> RuntimeProviderProtocol? { hasRuntime ?
        runtime :
        nil
    }
}

final class RelaySelectionIdentity: IdentityOperationFactoryProtocol {
    var identities: [AccountAddress: AccountIdentity] = [:]
    var failure: Error?
    private(set) var requestedAccounts: [AccountId] = []
    func createIdentityWrapper(
        for accounts: @escaping () throws -> [AccountId], engine _: JSONRPCEngine,
        runtimeService _: RuntimeCodingServiceProtocol, chain _: ChainModel
    ) -> CompoundOperationWrapper<[AccountAddress: AccountIdentity]> {
        CompoundOperationWrapper(targetOperation: ClosureOperation {
            self.requestedAccounts = try accounts()
            if let failure = self.failure { throw failure }
            return self.identities
        })
    }
}

final class RelaySelectionFixture {
    let base = RelayValidatorMergeFixture()
    let storage = PoolOperationStorage()
    let identity = RelaySelectionIdentity()
    let registry: RelaySelectionRegistry
    var validators: [EraValidatorInfo] = []
    var error: NSError { NSError(domain: "relay selection", code: 71) }
    init() throws { registry = try RelaySelectionRegistry(runtime: RelayValidatorRuntimeProvider(failing: false)) }

    var factory: RelaychainValidatorOperationFactory {
        RelaychainValidatorOperationFactory(
            asset: base.asset.asset, chain: base.asset.chain,
            eraValidatorService: EraValidatorServiceStub(info: EraStakersInfo(
                activeEra: 10,
                validators: validators
            )),
            rewardService: RewardCalculatorServiceStub(
                engine: RewardEngineFixture
                    .relay(validators: validators)
            ),
            storageRequestFactory: storage, identityOperationFactory: identity, chainRegistry: registry
        )
    }

    func execute<T>(_ wrapper: CompoundOperationWrapper<T>) throws -> T {
        let queue = OperationQueue()
        // Storage fixtures record calls on this serial queue; production operations still own dependencies.
        queue.maxConcurrentOperationCount = 1
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        return try XCTUnwrap(wrapper.targetOperation.result).get()
    }

    func nominate(_ targets: [Data], submittedIn: UInt32 = 7) throws -> Nomination {
        try JSONDecoder().decode(Nomination.self, from: JSONSerialization.data(withJSONObject: [
            "targets": targets.map { $0.base64EncodedString() }, "submittedIn": String(submittedIn)
        ]))
    }

    func prefs(_ id: Data, commission: String = "200000000", blocked: Bool = false) throws {
        try storage.put(.validatorPrefs, key: id, value: ["commission": commission, "blocked": blocked])
    }

    func slash(_ id: Data, era: UInt32) throws {
        try storage.put(
            .slashingSpans,
            key: Data(repeating: 0, count: 40) + id,
            value: ["lastNonzeroSlash": String(era), "prior": []]
        )
    }

    func select(_ targets: [Data]) throws -> [SelectedValidatorInfo] {
        try execute(factory.allSelectedOperation(
            by: nominate(targets), nominatorAddress: base.address(base.nominator)
        ))
    }
}
