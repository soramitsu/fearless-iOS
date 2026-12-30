import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class SendInteractorFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let provider = SendDependenciesProbe()
    let adapter = SendSubscriptionsProbe()
    let scam = SendScamProbe()
    let catalog = SendCatalogProbe()
    let output = SendInteractorOutputProbe()
    let interactor: SendInteractor

    init() {
        let manager = OperationManagerFacade.sharedManager
        interactor = SendInteractor(
            accountInfoSubscriptionAdapter: adapter,
            operationManager: manager,
            scamInfoFetching: scam,
            chainAssetFetching: catalog,
            dependencyContainer: SendDepencyContainer(wallet: wallet, operationManager: manager),
            addressChainDefiner: AddressChainDefiner(
                operationManager: manager,
                chainModelRepository: AnyDataProviderRepository(SendEmptyChainRepository()),
                wallet: wallet
            ),
            runtimeItemRepository: AsyncAnyRepository(SendRuntimeRepository()),
            accountInfoRemoteService: SendRemoteBalanceProbe(),
            prepareDependencies: provider.prepareDepencies(chainAsset:)
        )
        interactor.setup(with: output)
    }

    func dependencies(_ asset: ChainAsset, service: SendTransferProbe) -> SendDependencies {
        SendDependencies(
            wallet: wallet, chainAsset: asset, runtimeService: nil,
            existentialDepositService: SendExistentialDepositProbe(), equilibruimTotalBalanceService: nil,
            transferService: service, accountInfoFetching: SendAccountFetchingProbe(),
            polkaswapService: nil, storageRequestPerformer: nil
        )
    }

    func start(_ asset: ChainAsset, test: XCTestCase) async {
        let started = test.expectation(description: "Dependencies requested for \(asset.identifier)")
        provider.onRequest = { _ in started.fulfill() }
        interactor.updateSubscriptions(for: asset)
        await test.fulfillment(of: [started], timeout: 1)
        provider.onRequest = nil
    }

    func load(_ asset: ChainAsset, service: SendTransferProbe, test: XCTestCase) async {
        await start(asset, test: test)
        let loaded = test.expectation(description: "Current dependencies installed")
        output.onDependencies = { _ in loaded.fulfill() }
        provider.finish(asset, dependencies: dependencies(asset, service: service))
        await test.fulfillment(of: [loaded], timeout: 1)
        output.onDependencies = nil
    }
}

@MainActor
final class SendDependenciesProbe {
    var onRequest: ((ChainAsset) -> Void)?
    private var continuations: [String: CheckedContinuation<SendDependencies, Error>] = [:]
    func prepareDepencies(chainAsset: ChainAsset) async throws -> SendDependencies {
        try await withCheckedThrowingContinuation { continuation in
            continuations[chainAsset.identifier] = continuation
            onRequest?(chainAsset)
        }
    }

    func finish(_ asset: ChainAsset, dependencies: SendDependencies) {
        continuations.removeValue(forKey: asset.identifier)?.resume(returning: dependencies)
    }
}

final class SendTransferProbe: TransferServiceProtocol {
    var transfers: [Transfer] = []
    var listeners: [TransferFeeEstimationListener] = []
    var unsubscribeCount = 0
    func subscribeForFee(transfer: Transfer, listener: TransferFeeEstimationListener) {
        transfers.append(transfer)
        listeners.append(listener)
    }

    func unsubscribe() {
        unsubscribeCount += 1
    }

    func estimateFee(for _: Transfer) async throws -> BigUInt {
        1
    }

    func submit(transfer _: Transfer) async throws -> String {
        "unused"
    }
}

final class SendInteractorOutputProbe: SendInteractorOutput {
    func didReceiveDependenciesError(_: Error, for _: ChainAsset) {}

    var fees: [Result<RuntimeDispatchInfo, Error>] = []
    var scams: [ScamInfo?] = []
    var dependencies: [ChainAsset] = []
    var balances: [ChainAsset] = []
    var onDependencies: ((ChainAsset) -> Void)?
    var onScam: (() -> Void)?
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        fees.append(result)
    }

    func didReceive(scamInfo: ScamInfo?) {
        scams.append(scamInfo)
        onScam?()
    }

    func didReceiveDependencies(for chainAsset: ChainAsset) {
        dependencies.append(chainAsset)
        onDependencies?(chainAsset)
    }

    func didReceiveAccountInfo(result _: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        balances.append(chainAsset)
    }

    func didReceiveMinimumBalance(result _: Result<BigUInt, Error>) {}
    func didReceiveTip(result _: Result<BigUInt, Error>) {}
    func didReceive(possibleChains _: [ChainModel]?) {}
    func didReceive(eqTotalBalance _: Decimal) {}
    func didReceiveAssetAccountInfo(assetAccountInfo _: AssetAccountInfo?) {}
    func didReceiveAssetAccountInfoError(error _: Error) {}
}
