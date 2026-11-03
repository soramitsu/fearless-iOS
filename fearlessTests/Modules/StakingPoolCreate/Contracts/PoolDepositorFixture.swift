import BigInt
import IrohaCrypto
import RobinHood
import SoraFoundation
import SSFModels
import SSFUtils
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PoolDepositorFixture {
    let depositor = PoolCreateContractFixture.wallet("funding", byte: 11)
    let root = PoolCreateContractFixture.wallet("root-role", byte: 22)
    let nominator = PoolCreateContractFixture.wallet("nominator-role", byte: 33)
    let bouncer = PoolCreateContractFixture.wallet("bouncer-role", byte: 44)
    let asset = SendPresenterFixture.chainAsset(chainId: "pool-depositor", symbol: "DOT", precision: 2)
    let subscriptions = RelaySubscriptionFactorySpy()
    let operationManager = BalanceOperationProbe()
    let proxy = PoolDepositorFeeProxy()
    let service = PoolDepositorService()
    let signer = PoolDepositorSigner()
    let output = PoolDepositorOutput()
    let runtime: AssetHubRuntimeFixture
    let factory: SubstrateCallFactoryDefault

    init() throws {
        runtime = try AssetHubRuntimeFixture(name: "westend")
        factory = SubstrateCallFactoryDefault(runtimeService: runtime)
    }

    func data(root: fearless.MetaAccountModel? = nil) -> StakingPoolCreateData {
        StakingPoolCreateData(
            poolId: 18, poolName: "Four roles", amount: 10, depositor: depositor,
            root: root ?? self.root, nominator: nominator, bouncer: bouncer, chainAsset: asset
        )
    }

    func confirm(_ data: StakingPoolCreateData? = nil) -> StakingPoolCreateConfirmInteractor {
        let interactor = StakingPoolCreateConfirmInteractor(
            stakingLocalSubscriptionFactory: subscriptions, extrinsicService: service,
            feeProxy: proxy, createData: data ?? self.data(), signingWrapper: signer, callFactory: factory
        )
        interactor.setup(with: output)
        return interactor
    }

    func setup() throws -> StakingPoolCreateInteractor {
        let operations = try PoolOperationFixture()
        let interactor = StakingPoolCreateInteractor(
            accountInfoSubscriptionAdapter: SendSubscriptionsProbe(), chainAsset: asset, wallet: depositor,
            extrinsicService: service, feeProxy: proxy, stakingPoolOperationFactory: operations.factory,
            operationManager: operationManager, existentialDepositService: BalanceMinimumProbe(),
            callFactory: factory
        )
        interactor.setup(with: output)
        return interactor
    }

    func drain() {
        // These operations are recorded, never enqueued. Break wrapper/completion cycles explicitly.
        let recorded = operationManager.batches.flatMap { $0 }
        recorded.forEach { $0.completionBlock = nil }
        recorded.forEach { $0.cancel() }
        operationManager.batches.removeAll()
        proxy.delegate = nil
        proxy.requests.removeAll()
        service.requests.removeAll()
    }

    func capture(_ closure: ExtrinsicBuilderClosure) throws -> PoolDepositorBuilder {
        let builder = PoolDepositorBuilder()
        _ = try closure(builder)
        return builder
    }
}

final class PoolDepositorFeeProxy: ExtrinsicFeeProxyProtocol {
    weak var delegate: ExtrinsicFeeProxyDelegate?
    var requests: [(ExtrinsicFeeId, ExtrinsicBuilderClosure)] = []
    func estimateFee(
        using _: ExtrinsicServiceProtocol, reuseIdentifier: ExtrinsicFeeId,
        setupBy closure: @escaping ExtrinsicBuilderClosure
    ) {
        requests.append((reuseIdentifier, closure))
    }

    func deliver(_ index: Int, _ result: Result<RuntimeDispatchInfo, Error>) {
        delegate?.didReceiveFee(result: result, for: requests[index].0)
    }
}

final class PoolDepositorSigner: SigningWrapperProtocol {
    var mutationAuthorization: MutationOperationAuthorization? {
        nil
    }

    func sign(_: Data) throws -> IRSignatureProtocol {
        XCTFail("Offline contracts must never sign")
        throw URLError(.unsupportedURL)
    }
}

final class PoolDepositorService: ExtrinsicServiceProtocol {
    struct Submission {
        let builder: ExtrinsicBuilderClosure
        let signer: SigningWrapperProtocol
        let completion: ExtrinsicSubmitClosure
    }

    var requests: [Submission] = []
    func submit(
        _ closure: @escaping ExtrinsicBuilderClosure, signer: SigningWrapperProtocol, runningIn _: DispatchQueue,
        completion: @escaping ExtrinsicSubmitClosure
    ) {
        requests.append(Submission(builder: closure, signer: signer, completion: completion))
    }

    func estimateFee(
        _: @escaping ExtrinsicBuilderClosure, runningIn _: DispatchQueue,
        completion _: @escaping EstimateFeeClosure
    ) {
        XCTFail("The recording fee proxy must own fee callbacks")
    }

    func estimateFee(
        _: @escaping ExtrinsicBuilderIndexedClosure, runningIn _: DispatchQueue, numberOfExtrinsics _: Int,
        completion _: @escaping EstimateFeeIndexedClosure
    ) {
        XCTFail("Creation must be one atomic extrinsic")
    }

    func submit(
        _: @escaping ExtrinsicBuilderIndexedClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue,
        numberOfExtrinsics _: Int, completion _: @escaping ExtrinsicSubmitIndexedClosure
    ) {
        XCTFail("Creation must be one atomic extrinsic")
    }

    func submitAndWatch(
        _: @escaping ExtrinsicBuilderClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue,
        completion _: @escaping ExtrinsicSubmitAndWatchClosure
    ) {
        XCTFail("Unexpected transport endpoint")
    }
}

final class PoolDepositorOutput: StakingPoolCreateInteractorOutput, StakingPoolCreateConfirmInteractorOutput {
    var fees: [Result<RuntimeDispatchInfo, Error>] = []
    var submissions: [SubmitExtrinsicResult] = []
    var members: [Result<StakingPoolMember?, Error>] = []
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        fees.append(result)
    }

    func didReceive(extrinsicResult: SubmitExtrinsicResult) {
        submissions.append(extrinsicResult)
    }

    func didReceive(stakingPoolMembers: Result<StakingPoolMember?, Error>) {
        members.append(stakingPoolMembers)
    }

    func didReceiveAccountInfo(result _: Result<AccountInfo?, Error>) {}
    func didReceiveMinBond(_: BigUInt?) {}
    func didReceivePoolMember(_: StakingPoolMember?) {}
    func didReceiveLastPoolId(_: UInt32?) {}
    func didReceive(existentialDepositResult _: Result<BigUInt, Error>) {}
}

final class PoolDepositorBuilder: ExtrinsicBuilderProtocol {
    var calls: [String] = []
    var arguments: [Data] = []
    var atomic: [Bool] = []
    var failOnCall: Int?
    func adding<T: RuntimeCallable>(call: T) throws -> Self {
        if failOnCall == calls.count {
            throw URLError(.cannotParseResponse)
        }
        calls.append(call.callName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try arguments.append(encoder.encode(call.args))
        return self
    }

    func with(shouldUseAtomicBatch: Bool) -> Self {
        atomic.append(shouldUseAtomicBatch)
        return self
    }

    func with<A: Codable>(address _: A) throws -> Self {
        self
    }

    func with(nonce _: UInt32) -> Self {
        self
    }

    func with(era _: Era, blockHash _: String) -> Self {
        self
    }

    func with(tip _: BigUInt) -> Self {
        self
    }

    func with(appId _: BigUInt) -> Self {
        self
    }

    func adding(rawCall _: Data) throws -> Self {
        throw URLError(.unsupportedURL)
    }

    func signing(
        by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata
    ) throws -> Self {
        throw URLError(.unsupportedURL)
    }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw URLError(.unsupportedURL)
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        throw URLError(.unsupportedURL)
    }
}
