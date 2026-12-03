import UIKit
import SSFPools
import SSFPolkaswap
import SSFModels
import BigInt

protocol LiquidityPoolRemoveLiquidityInteractorOutput: AnyObject {
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset)
    func didReceiveUserPool(pool: AccountPool?)
    func didReceiveUserPoolError(error: Error)
    func didReceiveFee(_ fee: BigUInt)
    func didReceiveFeeError(_ error: Error)
    func didReceivePoolReserves(reserves: PolkaswapPoolReservesInfo?)
    func didReceivePoolReservesError(error: Error)
    func didReceiveTotalIssuance(totalIssuance: BigUInt?)
    func didReceiveTotalIssuanceError(error: Error)
    func didReceiveTransactionHash(_ hash: String)
    func didReceiveSubmitError(error: Error)
}

final class LiquidityPoolRemoveLiquidityInteractor {
    // MARK: - Private properties

    private weak var output: LiquidityPoolRemoveLiquidityInteractorOutput?
    private let lpOperationService: PoolsOperationService
    private let lpDataService: PolkaswapLiquidityPoolService
    private let liquidityPair: LiquidityPair
    private let chain: ChainModel
    private let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol
    private let wallet: MetaAccountModel
    private var feeRequestId = UUID()
    private var feeTask: Task<Void, Never>?

    init(
        lpOperationService: PoolsOperationService,
        lpDataService: PolkaswapLiquidityPoolService,
        liquidityPair: LiquidityPair,
        chain: ChainModel,
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol,
        wallet: MetaAccountModel
    ) {
        self.lpOperationService = lpOperationService
        self.lpDataService = lpDataService
        self.liquidityPair = liquidityPair
        self.chain = chain
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.wallet = wallet
    }

    deinit {
        feeTask?.cancel()
    }

    private func subscribeToAccountInfo() {
        let chainAssets = chain.chainAssets
        accountInfoSubscriptionAdapter.subscribe(
            chainsAssets: chainAssets,
            handler: self,
            deliveryOn: .main
        )
    }

    private func fetchReserves() {
        Task {
            do {
                let assetIdPair = AssetIdPair(baseAssetIdCode: liquidityPair.baseAssetId, targetAssetIdCode: liquidityPair.targetAssetId)
                let reservesStream = try await lpDataService.subscribePoolReserves(assetIdPair: assetIdPair)

                for await reserves in reservesStream {
                    await MainActor.run {
                        output?.didReceivePoolReserves(reserves: reserves.value)
                    }
                }
            } catch {
                await MainActor.run {
                    output?.didReceivePoolReservesError(error: error)
                }
            }
        }
    }

    private func fetchUserPool() {
        guard let accountId = wallet.fetch(for: chain.accountRequest())?.accountId else {
            output?.didReceiveUserPoolError(error: ChainAccountFetchingError.accountNotExists)
            return
        }

        Task {
            do {
                let assetIdPair = AssetIdPair(baseAssetIdCode: liquidityPair.baseAssetId, targetAssetIdCode: liquidityPair.targetAssetId)
                let accountPool = try await lpDataService.fetchUserPool(assetIdPair: assetIdPair, accountId: accountId)
                await MainActor.run {
                    output?.didReceiveUserPool(pool: accountPool)
                }
            } catch {
                await MainActor.run {
                    output?.didReceiveUserPoolError(error: error)
                }
            }
        }
    }

    private func fetchTotalIssuance() {
        guard let reservesIdString = liquidityPair.reservesId else {
            return
        }

        guard let reservesId = try? LiquidityPoolReservesId.accountId(from: reservesIdString, chain: chain) else {
            output?.didReceiveTotalIssuanceError(error: CommonError.internal)
            return
        }

        Task {
            do {
                let totalIssuance = try await lpDataService.fetchTotalIssuance(reservesId: reservesId)
                await MainActor.run {
                    output?.didReceiveTotalIssuance(totalIssuance: totalIssuance)
                }
            } catch {
                await MainActor.run {
                    output?.didReceiveTotalIssuanceError(error: error)
                }
            }
        }
    }
}

// MARK: - LiquidityPoolRemoveLiquidityInteractorInput

extension LiquidityPoolRemoveLiquidityInteractor: LiquidityPoolRemoveLiquidityInteractorInput {
    func setup(with output: LiquidityPoolRemoveLiquidityInteractorOutput) {
        self.output = output
        fetchReserves()
        fetchUserPool()
        fetchTotalIssuance()
        subscribeToAccountInfo()
    }

    func cancelFeeEstimate() {
        feeRequestId = UUID()
        feeTask?.cancel()
        feeTask = nil
    }

    func estimateFee(removeLiquidityInfo: RemoveLiquidityInfo) {
        cancelFeeEstimate()
        let requestId = feeRequestId
        feeTask = Task { [weak self, lpOperationService] in
            do {
                let fee = try await lpOperationService.estimateFee(
                    liquidityOperation: .substrateRemoveLiquidity(removeLiquidityInfo)
                )
                try Task.checkCancellation()
                await MainActor.run {
                    guard self?.feeRequestId == requestId else { return }
                    self?.output?.didReceiveFee(fee)
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                await MainActor.run {
                    guard self?.feeRequestId == requestId else { return }
                    self?.output?.didReceiveFeeError(error)
                }
            }
        }
    }

    func submit(removeLiquidityInfo: RemoveLiquidityInfo) {
        guard MultiChainFeaturePolicy.current.polkaswapMutationsEnabled else {
            output?.didReceiveSubmitError(
                error: NSError(
                    domain: "jp.co.soramitsu.fearless.liquidity",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Liquidity actions are temporarily disabled by the remote safety switch."
                    ]
                )
            )
            return
        }
        guard ReviewedLiquidityPoolExecutionAuthority.allowsSubmission(remoteEnabled: true) else {
            output?.didReceiveSubmitError(
                error: NSError(
                    domain: "jp.co.soramitsu.fearless.liquidity",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey: ReviewedLiquidityPoolExecutionAuthority.unavailableReason
                    ]
                )
            )
            return
        }
        Task {
            do {
                let hash = try await lpOperationService.submit(liquidityOperation: .substrateRemoveLiquidity(removeLiquidityInfo))
                await MainActor.run {
                    output?.didReceiveTransactionHash(hash)
                }
            } catch {
                await MainActor.run {
                    output?.didReceiveSubmitError(error: error)
                }
            }
        }
    }
}

// MARK: - AccountInfoSubscriptionAdapterHandler

extension LiquidityPoolRemoveLiquidityInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(
        result: Result<AccountInfo?, Error>,
        accountId: AccountId,
        chainAsset: ChainAsset
    ) {
        guard chainAsset.chain.chainId == chain.chainId,
              wallet.fetch(for: chain.accountRequest())?.accountId == accountId else {
            return
        }
        output?.didReceiveAccountInfo(result: result, for: chainAsset)
    }
}
