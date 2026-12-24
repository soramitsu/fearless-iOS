import UIKit
import SSFPools
import SSFPolkaswap
import SSFModels
import BigInt
import SSFStorageQueryKit

protocol LiquidityPoolSupplyInteractorOutput: AnyObject {
    func didReceiveFee(_ fee: BigUInt)
    func didReceiveFeeError(_ error: Error)
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>, for chainAsset: ChainAsset)
    func didReceivePoolAPY(apyInfo: PoolApyInfo?)
    func didReceivePoolApyError(error: Error)
    func didReceiveLiquidityPairs(pairs: [LiquidityPair]?)
    func didReceiveLiquidityPairsError(error: Error)
    func didReceivePoolReserves(reserves: PolkaswapPoolReservesInfo?)
    func didReceivePoolReservesError(error: Error)
}

final class LiquidityPoolSupplyInteractor {
    // MARK: - Private properties

    private weak var output: LiquidityPoolSupplyInteractorOutput?
    private var feeRequestId = UUID()
    private var feeTask: Task<Void, Never>?
    private let lpOperationService: PoolsOperationService
    private let lpDataService: PolkaswapLiquidityPoolService
    private let liquidityPair: LiquidityPair
    private let chain: ChainModel
    private let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol

    init(
        lpOperationService: PoolsOperationService,
        lpDataService: PolkaswapLiquidityPoolService,
        liquidityPair: LiquidityPair,
        chain: ChainModel,
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol
    ) {
        self.lpOperationService = lpOperationService
        self.lpDataService = lpDataService
        self.liquidityPair = liquidityPair
        self.chain = chain
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
    }

    private func subscribeToAccountInfo() {
        let chainAssets = chain.chainAssets
        accountInfoSubscriptionAdapter.subscribe(
            chainsAssets: chainAssets,
            handler: self,
            deliveryOn: .main
        )
    }
}

// MARK: - LiquidityPoolSupplyInteractorInput

extension LiquidityPoolSupplyInteractor: LiquidityPoolSupplyInteractorInput {
    func setup(with output: LiquidityPoolSupplyInteractorOutput) {
        self.output = output
        subscribeToAccountInfo()
        fetchApy()
        fetchReserves()
    }

    func cancelFeeEstimate() {
        feeRequestId = UUID()
        feeTask?.cancel()
        feeTask = nil
    }

    func estimateFee(supplyLiquidityInfo: SupplyLiquidityInfo) {
        cancelFeeEstimate()
        let requestId = feeRequestId
        feeTask = Task { [weak self, lpOperationService] in
            do {
                let fee = try await lpOperationService.estimateFee(
                    liquidityOperation: .substrateSupplyLiquidity(supplyLiquidityInfo)
                )
                await MainActor.run {
                    guard let self, self.feeRequestId == requestId, !Task.isCancelled else { return }
                    self.output?.didReceiveFee(fee)
                }
            } catch {
                await MainActor.run {
                    guard let self, self.feeRequestId == requestId,
                          !Task.isCancelled, !(error is CancellationError) else { return }
                    self.output?.didReceiveFeeError(error)
                }
            }
        }
    }

    func fetchPools() {
        Task {
            do {
                let availablePoolsStream = try await lpDataService.subscribeAvailablePools()

                for await availablePools in availablePoolsStream {
                    await MainActor.run {
                        output?.didReceiveLiquidityPairs(pairs: availablePools.value)
                    }
                }
            } catch {
                await MainActor.run {
                    output?.didReceiveLiquidityPairsError(error: error)
                }
            }
        }
    }

    func fetchApy() {
        guard let reservesId = liquidityPair.reservesId else {
            output?.didReceivePoolAPY(apyInfo: nil)
            return
        }

        Task {
            do {
                let address = try LiquidityPoolReservesId.address(from: reservesId, chain: chain)
                let apyStream = try await lpDataService.subscribePoolsAPY(poolIds: [address])

                for await apy in apyStream {
                    await MainActor.run {
                        let match = apy.first { ($0.value ?? nil)?.poolId == address }
                        output?.didReceivePoolAPY(apyInfo: match?.value ?? nil)
                    }
                }
            } catch {
                await MainActor.run {
                    output?.didReceivePoolApyError(error: error)
                }
            }
        }
    }

    private func fetchReserves() {
        let assetIdPair = AssetIdPair(baseAssetIdCode: liquidityPair.baseAssetId, targetAssetIdCode: liquidityPair.targetAssetId)

        LiquidityReadRetry.start(while: { [weak self] in self?.output != nil }, read: { [self] in
            let reservesStream = try await lpDataService.subscribePoolReserves(assetIdPair: assetIdPair)

            for await reserves in reservesStream {
                await MainActor.run {
                    output?.didReceivePoolReserves(reserves: reserves.value)
                }
            }
        }, onFailure: { [weak self] in self?.output?.didReceivePoolReservesError(error: $0) })
    }
}

// MARK: - AccountInfoSubscriptionAdapterHandler

extension LiquidityPoolSupplyInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(
        result: Result<AccountInfo?, Error>,
        accountId _: AccountId,
        chainAsset: ChainAsset
    ) {
        output?.didReceiveAccountInfo(result: result, for: chainAsset)
    }
}
