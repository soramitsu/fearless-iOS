import BigInt
import RobinHood
import SSFModels
import XCTest
@testable import fearless

@MainActor
final class SendConfirmRuntimeFixture {
    let wallet = AccountGenerator.generateMetaAccount()
    let asset: ChainAsset
    let call: SendConfirmTransferCall
    let provider = ConfirmDependencyProvider()
    let service = ConfirmTransferService()
    let deposit = ConfirmDepositService()
    let adapter = SendSubscriptionsProbe()
    let remote = ConfirmRemoteBalance()
    let output = ConfirmRuntimeOutput()
    let interactor: WalletSendConfirmInteractor

    init(asset: ChainAsset? = nil, xorless: Bool = false, equilibrium: EquilibriumTotalBalanceServiceProtocol? = nil) {
        let asset = asset ?? SendPresenterFixture.chainAsset(chainId: "confirm-runtime", symbol: "TOK", precision: 2)
        self.asset = asset
        call = xorless ? .xorlessTransfer(XorlessTransfer(
            dexId: "7", assetId: SoraAssetId(wrappedValue: "asset"), receiver: Data(repeating: 3, count: 32),
            amount: 125, desiredXorAmount: 2, maxAmountIn: 140, selectedSourceTypes: [],
            filterMode: PolkaswapCallFilterModeType(wrappedName: "Disabled", wrappedValue: nil),
            additionalData: Data("recipient".utf8)
        )) : .transfer(Transfer(chainAsset: asset, amount: 125, receiver: "recipient", tip: 9, appId: 4))
        interactor = WalletSendConfirmInteractor(
            selectedMetaAccount: wallet, chainAsset: asset, call: call,
            accountInfoSubscriptionAdapter: adapter,
            dependencyContainer: SendDepencyContainer(wallet: wallet, operationManager: OperationManagerFacade.sharedManager),
            wallet: wallet, accountInfoRemoteService: remote, prepareTransferService: { [provider] asset in try await provider.prepareDepencies(chainAsset: asset).transferService }
        )
        provider.value = SendDependencies(
            wallet: wallet, chainAsset: asset, runtimeService: nil, existentialDepositService: deposit,
            equilibruimTotalBalanceService: equilibrium, transferService: service,
            accountInfoFetching: SendAccountFetchingProbe(), polkaswapService: nil, storageRequestPerformer: nil
        )
        adapter.retainHandlers = false
        interactor.presenter = output
    }

    static func ton() -> ChainAsset {
        SendPresenterFixture.chainAsset(chainId: UniversalWalletRegistry.tonMainnetRegistryEntry.chainId, symbol: "TON", precision: 9)
    }

    func settle() async {
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
    }

    func wait(_ predicate: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(2)
        while !predicate(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(predicate(), "Expected asynchronous boundary was not reached", file: file, line: line)
    }

    func subscribe() async {
        let expected = service.listeners.count + 1
        interactor.refreshFee()
        await wait { self.service.listeners.count == expected }
    }

    func quote(_ fee: BigUInt = 33, id: String = "quote-a") async {
        interactor.didReceiveTonFee(fee: fee, presentationID: id)
        await settle()
    }

    func confirm(_ fee: BigUInt = 33) async -> Bool {
        await withCheckedContinuation { continuation in
            interactor.confirmFeePresentation(fee: fee) { accepted in
                XCTAssertTrue(Thread.isMainThread)
                continuation.resume(returning: accepted)
            }
        }
    }

    func acknowledge(_ hash: String = "transaction", identity: TonTransferIntentIdentity? = nil) async -> Bool {
        await withCheckedContinuation { continuation in
            interactor.acknowledgeSubmittedTransfer(hash: hash, recoveredIdentity: identity) { value in
                XCTAssertTrue(Thread.isMainThread)
                continuation.resume(returning: value)
            }
        }
    }
}

@MainActor
final class ConfirmDependencyProvider {
    var value: SendDependencies?
    var error: Error?
    var requested: [ChainAsset] = []
    var hold = false
    var pending: [CheckedContinuation<SendDependencies, Error>] = []
    func prepareDepencies(chainAsset: ChainAsset) async throws -> SendDependencies {
        requested.append(chainAsset)
        if hold {
            return try await withCheckedThrowingContinuation { pending.append($0) }
        }
        if let error {
            throw error
        }
        return try XCTUnwrap(value)
    }
}

final class ConfirmTransferService: TransferServiceProtocol {
    var listeners: [TransferFeeEstimationListener] = []
    var estimates: [Transfer] = []
    var submitted: [Transfer] = []
    var xorless: [XorlessTransfer] = []
    var submitResult: Result<String, Error> = .success("submitted-hash")
    var confirmations: [(String, BigUInt)] = []
    var confirmationResult = true
    var heldConfirmation: CheckedContinuation<Bool, Never>?
    var holdConfirmation = false
    var acknowledgements: [(String, Transfer)] = []
    var recovered: [(String, TonTransferIntentIdentity)] = []
    var acknowledgementResult = true
    func estimateFee(for _: Transfer) async throws -> BigUInt {
        33
    }

    func subscribeForFee(transfer: Transfer, listener: TransferFeeEstimationListener) {
        estimates.append(transfer); listeners.append(listener)
    }

    func unsubscribe() {}
    func submit(transfer: Transfer) async throws -> String {
        submitted.append(transfer); return try submitResult.get()
    }

    func submit(transfer: XorlessTransfer) async throws -> String {
        xorless.append(transfer); return try submitResult.get()
    }

    func confirmFeePresentation(id: String, fee: BigUInt) async -> Bool {
        confirmations.append((id, fee))
        if holdConfirmation {
            return await withCheckedContinuation { heldConfirmation = $0 }
        }
        return confirmationResult
    }

    func acknowledgeSubmittedTransfer(hash: String, transfer: Transfer) async -> Bool {
        acknowledgements.append((hash, transfer)); return acknowledgementResult
    }

    func acknowledgeRecoveredTransfer(hash: String, identity: TonTransferIntentIdentity) async -> Bool {
        recovered.append((hash, identity)); return acknowledgementResult
    }
}

final class ConfirmDepositService: ExistentialDepositServiceProtocol {
    var assets: [ChainAsset] = []
    var completions: [(Result<BigUInt, Error>) -> Void] = []
    func fetchExistentialDeposit(chainAsset: ChainAsset, completion: @escaping (Result<BigUInt, Error>) -> Void) {
        assets.append(chainAsset); completions.append(completion)
    }
}

final class ConfirmRemoteBalance: AccountInfoRemoteService {
    var result: Result<AccountInfo?, Error> = .success(AccountInfo(ethBalance: 87))
    var assets: [ChainAsset] = []
    var wallets: [String] = []
    func fetchAccountInfos(for _: ChainModel, wallet _: MetaAccountModel) async throws -> [ChainAssetId: AccountInfo?] {
        [:]
    }

    func fetchAccountInfo(for asset: ChainAsset, wallet: MetaAccountModel) async throws -> AccountInfo? {
        assets.append(asset); wallets.append(wallet.metaId); return try result.get()
    }
}

final class ConfirmRuntimeOutput: WalletSendConfirmInteractorOutputProtocol {
    var balances: [(Result<AccountInfo?, Error>, ChainAsset)] = []
    var minimums: [Result<BigUInt, Error>] = []
    var fees: [Result<RuntimeDispatchInfo, Error>] = []
    var transfers: [Result<String, Error>] = []
    var equilibrium: [Decimal] = []
    var deliveryThreads: [Bool] = []
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset) {
        deliveryThreads.append(Thread.isMainThread); balances.append((result, chainAsset))
    }

    func didReceiveMinimumBalance(result: Result<BigUInt, Error>) {
        deliveryThreads.append(Thread.isMainThread); minimums.append(result)
    }

    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) {
        deliveryThreads.append(Thread.isMainThread); fees.append(result)
    }

    func didReceive(eqTotalBalance: Decimal) {
        deliveryThreads.append(Thread.isMainThread); equilibrium.append(eqTotalBalance)
    }

    func didTransfer(result: Result<String, Error>) {
        deliveryThreads.append(Thread.isMainThread); transfers.append(result)
    }
}

final class ConfirmEquilibriumService: EquilibriumTotalBalanceServiceProtocol {
    var accountInfos: [ChainAssetKey: AccountInfo?] = [:]
    var oraclePricesMap: [UInt64: BigUInt] = [:]
    var requests: [(ChainAsset, Decimal)] = []
    var value: Decimal? = -17
    func fetchTotalBalance(completion: @escaping (BigUInt) -> Void) {
        completion(100)
    }

    func totalBalanceAfterTransfer(chainAsset: ChainAsset, amount: Decimal) -> Decimal? {
        requests.append((chainAsset, amount)); return value
    }
}
