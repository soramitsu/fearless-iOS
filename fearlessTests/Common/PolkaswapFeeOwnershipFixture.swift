import BigInt
import RobinHood
import SoraKeystore
import SSFModels
import SSFUtils
@testable import fearless

final class PolkaswapFeeOwnershipFixture {
    let data = PolkaswapContractFixture()
    let proxy = PolkaswapFeeOwnershipProxy()
    let output = PolkaswapFeeOwnershipOutput()
    let interactor: PolkaswapAdjustmentInteractor
    init() {
        let manager = OperationManager()
        let storage = StorageRequestFactory(remoteFactory: StorageKeyFactory(), operationManager: manager)
        interactor = PolkaswapAdjustmentInteractor(
            xorChainAsset: data.native,
            subscriptionService: PolkaswapRemoteSubscriptionService(
                connection: MockConnection(),
                logger: Logger.shared
            ),
            accountInfoSubscriptionAdapter: SendSubscriptionsProbe(), feeProxy: proxy,
            settingsRepository: AnyDataProviderRepository(PolkaswapEmptySettingsRepository()),
            extrinsicService: ExtrinsicServiceStub(
                dispatchInfo: .success(RuntimeDispatchInfo(feeValue: 1)), txHash: .success("unused")
            ),
            operationFactory: PolkaswapOperationFactory(
                storageRequestFactory: storage, chainRegistry: ChainRegistryProtocolStub(), chainId: data.chain.chainId
            ),
            operationManager: manager, userDefaultsStorage: PolkaswapMemorySettings(),
            callFactory: SubstrateCallFactoryDefault(runtimeService: DummyRuntimeProvider()),
            eventCenter: EventCenter(), fallbackSettings: nil
        )
        interactor.setup(with: output)
    }

    func estimate(desired: BigUInt = 2000, slip: BigUInt = 29850) {
        interactor.estimateFee(
            dexId: "0", fromAssetId: "aaa", toAssetId: "bbb", swapVariant: .desiredInput,
            swapAmount: SwapAmount(type: .desiredInput, desired: desired, slip: slip),
            filter: .disabled, liquiditySourceType: .smart
        )
    }
}

final class PolkaswapFeeOwnershipProxy: ExtrinsicFeeProxyProtocol {
    weak var delegate: ExtrinsicFeeProxyDelegate?
    var identifiers: [ExtrinsicFeeId] = []
    func estimateFee(
        using _: ExtrinsicServiceProtocol, reuseIdentifier: ExtrinsicFeeId,
        setupBy _: @escaping ExtrinsicBuilderClosure
    ) {
        identifiers.append(reuseIdentifier)
    }

    func deliver(index: Int, value: UInt64) {
        delegate?.didReceiveFee(
            result: .success(RuntimeDispatchInfo(feeValue: BigUInt(value))), for: identifiers[index]
        )
    }
}

final class PolkaswapFeeOwnershipOutput: PolkaswapAdjustmentInteractorOutput {
    var fees: [Result<RuntimeDispatchInfo, Error>] = []
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        fees.append(result)
    }

    func didReceive(error _: Error) {}
    func didReceiveAccountInfo(result _: Result<AccountInfo?, Error>, for _: ChainAsset) {}
    func didReceiveDex(infos _: [PolkaswapDexInfo], fromAssetId _: String, toAssetId _: String) {}
    func didReceiveSwapValues(_: [SwapValues], params _: PolkaswapQuoteParams, errors _: [Error]) {}
    func didReceiveSettings(settings _: PolkaswapRemoteSettings?) {}
    func updateQuotes() {}
    func didReceiveDisclaimer(isRead _: Bool) {}
}

private final class PolkaswapMemorySettings: SettingsManagerProtocol {
    private var values: [String: Any] = [:]
    func set(value: Bool, for key: String) { values[key] = value }
    func set(value: Int, for key: String) { values[key] = value }
    func set(value: Double, for key: String) { values[key] = value }
    func set(value: String, for key: String) { values[key] = value }
    func set(value: Data, for key: String) { values[key] = value }
    func set(anyValue: Any, for key: String) { values[key] = anyValue }
    func bool(for key: String) -> Bool? { values[key] as? Bool }
    func integer(for key: String) -> Int? { values[key] as? Int }
    func double(for key: String) -> Double? { values[key] as? Double }
    func string(for key: String) -> String? { values[key] as? String }
    func data(for key: String) -> Data? { values[key] as? Data }
    func anyValue(for key: String) -> Any? { values[key] }
    func removeValue(for key: String) { values.removeValue(forKey: key) }
    func removeAll() { values.removeAll() }
}
