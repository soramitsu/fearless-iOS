import BigInt
@testable import fearless
import Foundation
import IrohaCrypto
import RobinHood
import SSFModels
import SSFRuntimeCodingService
import SSFUtils
import XCTest

enum RelayPayoutProbeError: Error { case unexpected, runtime, builder, fee, repository, submit }

final class RelayPayoutRuntime: RuntimeProviderProtocol {
    var runtimeSpecVersion: RuntimeSpecVersion = .defaultVersion
    var snapshot: RuntimeSnapshot?
    init(pageArguments: [String] = ["validator_stash", "era", "page"]) throws {
        let call = RuntimeMetadataV1.FunctionMetadata(
            name: "payout_stakers_by_page",
            arguments: pageArguments.map { .init(name: $0, type: "u32") }, documentation: []
        )
        let metadata = try RuntimeMetadata.v1(
            modules: [.init(name: "Staking", storage: nil, calls: [call], events: nil, constants: [], errors: [], index: 7)],
            extrinsic: .init(version: 4, signedExtensions: [])
        )
        let catalog = try TypeRegistryCatalog.createFromTypeDefinition(
            Data("{\"types\":{}}".utf8), runtimeMetadata: metadata, usedRuntimePaths: [:]
        )
        snapshot = RuntimeSnapshot(typeRegistryCatalog: catalog, specVersion: 1, txVersion: 1, metadata: metadata)
    }

    func setup() {}
    func setupHot() {}
    func cleanup() {}
    func readySnapshot() async throws -> RuntimeSnapshot {
        try XCTUnwrap(snapshot)
    }

    func fetchCoderFactoryOperation() -> BaseOperation<RuntimeCoderFactoryProtocol> {
        XCTFail("Payout composition must not request a SCALE encoder")
        return ClosureOperation { throw RelayPayoutProbeError.runtime }
    }

    func fetchCoderFactory() async throws -> RuntimeCoderFactoryProtocol {
        XCTFail("Payout composition must not request a SCALE encoder")
        throw RelayPayoutProbeError.runtime
    }
}

final class RelayPayoutBuilder: ExtrinsicBuilderProtocol {
    struct Call: Equatable { let module: String; let name: String; let validator: Data; let era: UInt32; let page: UInt32? }
    var calls: [Call] = []
    var failAt: Int?
    let failure = NSError(domain: "RelayPayoutBuilder", code: 73)
    func adding<T: RuntimeCallable>(call: T) throws -> Self {
        if failAt == calls.count {
            throw failure
        }
        if let args = call.args as? PayoutCall {
            calls.append(Call(module: call.moduleName, name: call.callName, validator: args.validatorStash, era: args.era, page: nil))
        } else if let args = call.args as? PayoutByPageCall {
            calls.append(Call(module: call.moduleName, name: call.callName, validator: args.validatorStash, era: args.era, page: args.page))
        } else {
            XCTFail("Unexpected payout argument type"); throw RelayPayoutProbeError.builder
        }
        return self
    }

    func with<A: Codable>(address _: A) throws -> Self {
        throw RelayPayoutProbeError.unexpected
    }

    func with(nonce _: UInt32) -> Self {
        XCTFail("No nonce mutation"); return self
    }

    func with(era _: Era, blockHash _: String) -> Self {
        XCTFail("No era mutation"); return self
    }

    func with(tip _: BigUInt) -> Self {
        XCTFail("No tip mutation"); return self
    }

    func with(appId _: BigUInt) -> Self {
        XCTFail("No retired app ID"); return self
    }

    func with(shouldUseAtomicBatch _: Bool) -> Self {
        XCTFail("No batching policy mutation"); return self
    }

    func adding(rawCall _: Data) throws -> Self {
        throw RelayPayoutProbeError.unexpected
    }

    func signing(by _: (Data) throws -> Data, of _: CryptoType, using _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Self {
        XCTFail("Offline payout contracts must never sign"); throw RelayPayoutProbeError.unexpected
    }

    func build(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        XCTFail("Offline payout contracts must never build"); throw RelayPayoutProbeError.unexpected
    }

    func buildSignature(encodingBy _: DynamicScaleEncoding, metadata _: RuntimeMetadata) throws -> Data {
        XCTFail("Offline payout contracts must never build a signature"); throw RelayPayoutProbeError.unexpected
    }
}

final class RelayPayoutSigner: SigningWrapperProtocol {
    var mutationAuthorization: MutationOperationAuthorization? {
        nil
    }

    func sign(_: Data) throws -> IRSignatureProtocol {
        XCTFail("Offline payout contracts must never sign"); throw RelayPayoutProbeError.unexpected
    }
}

final class RelayPayoutFeeFactory: ExtrinsicOperationFactoryProtocol {
    var closures: [ExtrinsicBuilderIndexedClosure] = []
    var counts: [Int] = []
    var result: [FeeExtrinsicResult] = [.success(RuntimeDispatchInfo(feeValue: 125))]
    var operationError: Error?
    let builder = RelayPayoutBuilder()
    func estimateFeeOperation(_ closure: @escaping ExtrinsicBuilderIndexedClosure, numberOfExtrinsics: Int) -> CompoundOperationWrapper<[FeeExtrinsicResult]> {
        closures.append(closure); counts.append(numberOfExtrinsics)
        let result = result
        let error = operationError
        return CompoundOperationWrapper(targetOperation: ClosureOperation {
            _ = try closure(self.builder, 0)
            if let error {
                throw error
            }
            return result
        })
    }

    func submit(_: @escaping ExtrinsicBuilderIndexedClosure, signer _: SigningWrapperProtocol, numberOfExtrinsics _: Int) -> CompoundOperationWrapper<[SubmitExtrinsicResult]> {
        XCTFail("Submission must use the injected service")
        return .createWithError(RelayPayoutProbeError.unexpected)
    }

    func submitAndWatch(_: @escaping ExtrinsicBuilderClosure, signer _: SigningWrapperProtocol) -> CompoundOperationWrapper<SubmitAndWatchExtrinsicResult> {
        XCTFail("No watch operation expected"); return .createWithError(RelayPayoutProbeError.unexpected)
    }

    func createGenesisBlockHashOperation() -> BaseOperation<String> {
        XCTFail("No genesis lookup expected"); return ClosureOperation { throw RelayPayoutProbeError.unexpected }
    }
}

final class RelayPayoutExtrinsic: ExtrinsicServiceProtocol {
    var closures: [ExtrinsicBuilderClosure] = []
    var signers: [SigningWrapperProtocol] = []
    var queues: [DispatchQueue] = []
    var completions: [ExtrinsicSubmitClosure] = []
    var onSubmit: (() -> Void)?
    func submit(_ closure: @escaping ExtrinsicBuilderClosure, signer: SigningWrapperProtocol, runningIn queue: DispatchQueue, completion: @escaping ExtrinsicSubmitClosure) {
        closures.append(closure); signers.append(signer); queues.append(queue); completions.append(completion); onSubmit?()
    }

    func estimateFee(_: @escaping ExtrinsicBuilderClosure, runningIn _: DispatchQueue, completion _: @escaping EstimateFeeClosure) {
        XCTFail("Fee uses operation factory")
    }

    func estimateFee(_: @escaping ExtrinsicBuilderIndexedClosure, runningIn _: DispatchQueue, numberOfExtrinsics _: Int, completion _: @escaping EstimateFeeIndexedClosure) {
        XCTFail("No indexed fee service")
    }

    func submit(_: @escaping ExtrinsicBuilderIndexedClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue, numberOfExtrinsics _: Int, completion _: @escaping ExtrinsicSubmitIndexedClosure) {
        XCTFail("No indexed submit service")
    }

    func submitAndWatch(_: @escaping ExtrinsicBuilderClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue, completion _: @escaping ExtrinsicSubmitAndWatchClosure) {
        XCTFail("No watch service")
    }
}

final class RelayPayoutOutput: StakingPayoutConfirmationrelaychainStrategyOutput {
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, chainAsset _: ChainAsset) {
        didReceiveAccountInfo(result: result)
    }

    var events: [String] = []
    var accounts: [(fearless.ChainAccountResponse, Decimal)] = []
    var balances: [Result<AccountInfo?, Error>] = []
    var destinations: [Result<RewardDestination<DisplayAddress>?, Error>] = []
    var fees: [Result<Decimal, Error>] = []
    var hashes: [[String]] = []
    var errors: [Error] = []
    var feeArrived: (() -> Void)?
    var destinationArrived: (() -> Void)?
    var feeWasMain: [Bool] = []
    func didRecieve(account: fearless.ChainAccountResponse, rewardAmount: Decimal) {
        events.append("reward"); accounts.append((account, rewardAmount))
    }

    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>) {
        balances.append(result)
    }

    func didReceiveRewardDestination(result: Result<RewardDestination<DisplayAddress>?, Error>) {
        destinations.append(result); destinationArrived?()
    }

    func didReceiveFee(result: Result<Decimal, Error>) {
        events.append("fee"); fees.append(result); feeWasMain.append(Thread.isMainThread); feeArrived?()
    }

    func didStartPayout() {
        events.append("start")
    }

    func didCompletePayout(txHashes: [String]) {
        events.append("complete"); hashes.append(txHashes)
    }

    func didFailPayout(error: Error) {
        events.append("failure"); errors.append(error)
    }
}

final class RelayPayoutFixture {
    let runtime: RelayPayoutRuntime
    let fee = RelayPayoutFeeFactory()
    let extrinsic = RelayPayoutExtrinsic()
    let signer = RelayPayoutSigner()
    let output = RelayPayoutOutput()
    let subscriptions = RelayPayoutSubscriptions()
    let balances = RelayPayoutBalances()
    let repository = RelayPayoutRepository<fearless.MetaAccountModel>()
    let queue = OperationQueue()
    let asset: ChainAsset
    let wallet: fearless.MetaAccountModel
    var strategy: StakingPayoutConfirmationRelayachainStrategy!
    init(
        payouts: [PayoutInfo] = RelayPayoutFixture.payouts, precision: UInt16 = 2,
        wallet: fearless.MetaAccountModel? = nil, pageArguments: [String] = ["validator_stash", "era", "page"],
        chainAsset: ChainAsset? = nil, strategyOutput: StakingPayoutConfirmationrelaychainStrategyOutput? = nil
    ) throws {
        runtime = try RelayPayoutRuntime(pageArguments: pageArguments)
        asset = chainAsset ?? Self.asset(precision: precision)
        self.wallet = wallet ?? Self.wallet(seed: 0x11, name: "Payout wallet")
        queue.maxConcurrentOperationCount = 2
        strategy = StakingPayoutConfirmationRelayachainStrategy(
            stakingLocalSubscriptionFactory: subscriptions, accountInfoSubscriptionAdapter: balances,
            extrinsicService: extrinsic, extrinsicOperationFactory: fee, runtimeService: runtime,
            signer: signer, operationManager: OperationManager(operationQueue: queue),
            wallet: self.wallet, payouts: payouts, chainAsset: asset,
            accountRepository: AnyDataProviderRepository(repository), output: strategyOutput ?? output,
            callFactory: SubstrateCallFactoryDefault(runtimeService: runtime)
        )
    }

    static let payouts = [
        PayoutInfo(era: 19, validator: Data(repeating: 0x22, count: 32), reward: Decimal(string: "1.25")!, identity: nil, page: nil),
        PayoutInfo(era: 7, validator: Data(repeating: 0x33, count: 32), reward: Decimal(string: "2.50")!, identity: nil, page: 0),
        PayoutInfo(era: 19, validator: Data(repeating: 0x22, count: 32), reward: Decimal(string: "0.75")!, identity: nil, page: 4),
    ]
    static func wallet(seed: UInt8, name: String, available: Bool = true) -> fearless.MetaAccountModel {
        fearless.MetaAccountModel(metaId: "relay-payout-\(seed)", name: name,
                                  substrateAccountId: available ? Data(repeating: seed, count: 32) : nil,
                                  substrateCryptoType: 0, substratePublicKey: available ? Data(repeating: seed, count: 32) : nil,
                                  ethereumAddress: nil, ethereumPublicKey: nil, chainAccounts: [], assetKeysOrder: nil,
                                  canExportEthereumMnemonic: false, unusedChainIds: nil, selectedCurrency: Currency.defaultCurrency(),
                                  networkManagmentFilter: nil, assetsVisibility: [], hasBackup: false, favouriteChainIds: [])
    }

    static func asset(precision: UInt16) -> ChainAsset {
        let asset = AssetModel(id: "0", name: "Payout", symbol: "PAY", precision: precision, icon: nil, currencyId: nil, existentialDeposit: nil, color: nil, isUtility: true, isNative: true, staking: nil, purchaseProviders: nil, type: nil, ethereumType: nil, priceProvider: nil, coingeckoPriceId: nil)
        let chain = ChainModel(rank: nil, disabled: false, chainId: "relay-payout-chain", paraId: nil, name: "Payout chain", assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil, iosMinAppVersion: nil, identityChain: nil)
        return ChainAsset(chain: chain, asset: asset)
    }

    func address(_ wallet: fearless.MetaAccountModel) throws -> String {
        try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest())?.toAddress())
    }

    func installStash() throws -> StashItem {
        let stash = try StashItem(stash: address(wallet), controller: address(Self.wallet(seed: 0x44, name: "Controller")))
        strategy.handleStashItem(result: .success(stash), for: stash.stash)
        return stash
    }
}
