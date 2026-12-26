import UIKit
import RobinHood
import BigInt
import SSFModels

final class StakingPoolCreateInteractor {
    let accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol

    // MARK: - Private properties

    private weak var output: StakingPoolCreateInteractorOutput?
    private let stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol
    private let chainAsset: ChainAsset
    private let wallet: MetaAccountModel
    private let callFactory: SubstrateCallFactoryProtocol
    private let extrinsicService: ExtrinsicServiceProtocol
    private let feeProxy: ExtrinsicFeeProxyProtocol
    private let operationManager: OperationManagerProtocol
    private let existentialDepositService: ExistentialDepositServiceProtocol

    private var activeFeeIdentifier: ExtrinsicFeeId?

    private var balanceProvider: AnyDataProvider<DecodedAccountInfo>?

    init(
        accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapterProtocol,
        chainAsset: ChainAsset,
        wallet: MetaAccountModel,
        extrinsicService: ExtrinsicServiceProtocol,
        feeProxy: ExtrinsicFeeProxyProtocol,
        stakingPoolOperationFactory: StakingPoolOperationFactoryProtocol,
        operationManager: OperationManagerProtocol,
        existentialDepositService: ExistentialDepositServiceProtocol,
        callFactory: SubstrateCallFactoryProtocol
    ) {
        self.accountInfoSubscriptionAdapter = accountInfoSubscriptionAdapter
        self.chainAsset = chainAsset
        self.wallet = wallet
        self.extrinsicService = extrinsicService
        self.feeProxy = feeProxy
        self.stakingPoolOperationFactory = stakingPoolOperationFactory
        self.operationManager = operationManager
        self.existentialDepositService = existentialDepositService
        self.callFactory = callFactory
    }

    // MARK: - Private methods

    private func fetchRuntimeData() {
        let minCreateBondOperation = stakingPoolOperationFactory.fetchMinCreateBondOperation()
        minCreateBondOperation.targetOperation.completionBlock = { [weak self] in
            let minCreateBond = try? minCreateBondOperation.targetOperation.extractNoCancellableResultData()
            self?.output?.didReceiveMinBond(minCreateBond)
        }

        operationManager.enqueue(operations: minCreateBondOperation.allOperations, in: .transient)
    }

    private func fetchPoolMembers() {
        let accountRequest = chainAsset.chain.accountRequest()
        guard let accountId = wallet.fetch(for: accountRequest)?.accountId else {
            return
        }

        let poolMembersOperation = stakingPoolOperationFactory.fetchStakingPoolMembers(accountId: accountId)
        poolMembersOperation.targetOperation.completionBlock = { [weak self] in
            let poolMember = try? poolMembersOperation.targetOperation.extractNoCancellableResultData()
            self?.output?.didReceivePoolMember(poolMember)
        }

        operationManager.enqueue(operations: poolMembersOperation.allOperations, in: .transient)
    }

    private func fetchLastPoolId() {
        let lastPoolIdOperation = stakingPoolOperationFactory.fetchLastPoolId()
        lastPoolIdOperation.targetOperation.completionBlock = { [weak self] in
            let lastPoolId = try? lastPoolIdOperation.targetOperation.extractNoCancellableResultData()
            DispatchQueue.main.async {
                self?.output?.didReceiveLastPoolId(lastPoolId)
            }
        }

        operationManager.enqueue(operations: lastPoolIdOperation.allOperations, in: .transient)
    }
}

// MARK: - StakingPoolCreateInteractorInput

extension StakingPoolCreateInteractor: StakingPoolCreateInteractorInput {
    func setup(with output: StakingPoolCreateInteractorOutput) {
        self.output = output
        feeProxy.delegate = self

        fetchPoolMembers()
        fetchLastPoolId()

        if let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId {
            accountInfoSubscriptionAdapter.subscribe(
                chainAsset: chainAsset,
                accountId: accountId,
                handler: self
            )
        }

        existentialDepositService.fetchExistentialDeposit(chainAsset: chainAsset) { [weak self] result in
            self?.output?.didReceive(existentialDepositResult: result)
        }

        fetchRuntimeData()
    }

    func estimateFee(amount: BigUInt?, poolName: String, poolId: UInt32?, roles: StakingPoolRoles?) {
        activeFeeIdentifier = nil
        guard let amount = amount, let lastPoolId = poolId, let roles = roles,
              roles.depositor == wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else { return }
        let nextPoolId = lastPoolId.addingReportingOverflow(1)
        guard !nextPoolId.overflow,
              let plan = StakingPoolCreateCallPlan(
                  amount: amount, poolId: nextPoolId.partialValue, poolName: poolName, roles: roles
              ) else { return }
        activeFeeIdentifier = plan.feeReuseIdentifier
        feeProxy.estimateFee(
            using: extrinsicService, reuseIdentifier: plan.feeReuseIdentifier,
            setupBy: plan.builder(using: callFactory)
        )
    }
}

extension StakingPoolCreateInteractor: ExtrinsicFeeProxyDelegate {
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>, for identifier: ExtrinsicFeeId) {
        guard identifier == activeFeeIdentifier else { return }
        output?.didReceiveFee(result: result)
    }
}

extension StakingPoolCreateInteractor: AccountInfoSubscriptionAdapterHandler {
    func handleAccountInfo(result: Result<AccountInfo?, Error>, accountId _: AccountId, chainAsset _: ChainAsset) {
        output?.didReceiveAccountInfo(result: result)
    }
}
