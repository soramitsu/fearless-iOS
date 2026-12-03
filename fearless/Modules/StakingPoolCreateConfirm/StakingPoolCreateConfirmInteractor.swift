import UIKit
import RobinHood
import SSFModels

// swiftlint:disable opening_brace multiple_closures_with_trailing_closure
final class StakingPoolCreateConfirmInteractor {
    // MARK: - Private properties

    private(set) var stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol
    private weak var output: StakingPoolCreateConfirmInteractorOutput?
    private let chainAsset: ChainAsset
    private let callFactory: SubstrateCallFactoryProtocol
    private let extrinsicService: ExtrinsicServiceProtocol
    private let feeProxy: ExtrinsicFeeProxyProtocol
    private let createData: StakingPoolCreateData
    private var activeFeeIdentifier: ExtrinsicFeeId?
    private let signingWrapper: SigningWrapperProtocol
    private var poolMemberProvider: AnyDataProvider<DecodedPoolMember>?

    init(
        stakingLocalSubscriptionFactory: RelaychainStakingLocalSubscriptionFactoryProtocol,
        extrinsicService: ExtrinsicServiceProtocol,
        feeProxy: ExtrinsicFeeProxyProtocol,
        createData: StakingPoolCreateData,
        signingWrapper: SigningWrapperProtocol,
        callFactory: SubstrateCallFactoryProtocol
    ) {
        chainAsset = createData.chainAsset
        self.stakingLocalSubscriptionFactory = stakingLocalSubscriptionFactory
        self.extrinsicService = extrinsicService
        self.feeProxy = feeProxy
        self.createData = createData
        self.signingWrapper = signingWrapper
        self.callFactory = callFactory
    }

    private func subscribeToPoolMembers() {
        let accountRequest = createData.chainAsset.chain.accountRequest()
        guard let accountId = createData.depositor.fetch(for: accountRequest)?.accountId else {
            return
        }

        poolMemberProvider = subscribeToPoolMembers(
            for: accountId,
            chainAsset: createData.chainAsset
        )
    }
}

// MARK: - StakingPoolCreateConfirmInteractorInput

extension StakingPoolCreateConfirmInteractor: StakingPoolCreateConfirmInteractorInput {
    func setup(with output: StakingPoolCreateConfirmInteractorOutput) {
        self.output = output

        feeProxy.delegate = self
        subscribeToPoolMembers()
    }

    func estimateFee() {
        guard let plan = createData.callPlan else { return }
        let identifier = plan.feeReuseIdentifier
        activeFeeIdentifier = identifier
        feeProxy.estimateFee(
            using: extrinsicService,
            reuseIdentifier: identifier,
            setupBy: plan.builder(using: callFactory)
        )
    }

    func submit() {
        guard let plan = createData.callPlan else { return }

        extrinsicService.submit(
            plan.builder(using: callFactory),
            signer: signingWrapper,
            runningIn: .main
        ) { [weak self] result in
            guard let strongSelf = self else { return }
            strongSelf.output?.didReceive(extrinsicResult: result)
        }
    }
}

extension StakingPoolCreateConfirmInteractor: ExtrinsicFeeProxyDelegate {
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>, for identifier: ExtrinsicFeeId) {
        guard activeFeeIdentifier == identifier else { return }
        output?.didReceiveFee(result: result)
    }
}

extension StakingPoolCreateConfirmInteractor:
    RelaychainStakingLocalStorageSubscriber,
    RelaychainStakingLocalSubscriptionHandler {
    func handlePoolMember(
        result: Result<StakingPoolMember?, Error>,
        accountId: AccountId,
        chainId: ChainModel.Id
    ) {
        guard chainId == chainAsset.chain.chainId,
              accountId == createData.depositor.fetch(for: chainAsset.chain.accountRequest())?.accountId else { return }
        DispatchQueue.main.async { [weak self] in
            self?.output?.didReceive(stakingPoolMembers: result)
        }
    }
}
