import UIKit
import RobinHood
import BigInt
import SSFModels
import SSFRuntimeCodingService

final class CrowdloanContributionConfirmInteractor: CrowdloanContributionInteractor, AccountFetching {
    var confirmPresenter: CrowdloanContributionConfirmInteractorOutputProtocol? {
        presenter as? CrowdloanContributionConfirmInteractorOutputProtocol
    }

    private let submissionState = CrowdloanSubmissionState()
    let signingWrapper: SigningWrapperProtocol
    let bonusService: CrowdloanBonusServiceProtocol?

    init(
        paraId: ParaId,
        selectedMetaAccount: MetaAccountModel,
        chainAsset: ChainAsset,
        runtimeService: RuntimeCodingServiceProtocol,
        feeProxy: ExtrinsicFeeProxyProtocol,
        extrinsicService: ExtrinsicServiceProtocol,
        crowdloanLocalSubscriptionFactory: CrowdloanLocalSubscriptionFactoryProtocol,
        walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryProtocol,
        jsonLocalSubscriptionFactory: JsonDataProviderFactoryProtocol,
        signingWrapper: SigningWrapperProtocol,
        bonusService: CrowdloanBonusServiceProtocol?,
        operationManager: OperationManagerProtocol,
        existentialDepositService: ExistentialDepositServiceProtocol,
        callFactory: SubstrateCallFactoryProtocol
    ) {
        self.signingWrapper = signingWrapper
        self.bonusService = bonusService

        super.init(
            paraId: paraId,
            selectedMetaAccount: selectedMetaAccount,
            chainAsset: chainAsset,
            runtimeService: runtimeService,
            feeProxy: feeProxy,
            extrinsicService: extrinsicService,
            crowdloanLocalSubscriptionFactory: crowdloanLocalSubscriptionFactory,
            accountInfoSubscriptionAdapter: AccountInfoSubscriptionAdapter(
                walletLocalSubscriptionFactory: walletLocalSubscriptionFactory,
                selectedMetaAccount: selectedMetaAccount
            ),
            jsonLocalSubscriptionFactory: jsonLocalSubscriptionFactory,
            operationManager: operationManager,
            existentialDepositService: existentialDepositService,
            callFactory: callFactory
        )
    }

    override func setup() {
        super.setup()

        do {
            if let accountResponse = selectedMetaAccount.fetch(for: chainAsset.chain.accountRequest()) {
                let displayAddress = try accountResponse.toDisplayAddress()
                confirmPresenter?.didReceiveDisplayAddress(result: .success(displayAddress))
            } else {
                confirmPresenter?.didReceiveDisplayAddress(
                    result: .failure(ChainAccountFetchingError.accountNotExists)
                )
            }
        } catch {
            confirmPresenter?.didReceiveDisplayAddress(result: .failure(error))
        }
    }

    private func submitExtrinsic(for contribution: BigUInt, requestId: UUID) {
        guard submissionState.beginExtrinsic(requestId) else { return }
        let call = callFactory.contribute(to: paraId, amount: contribution, multiSignature: nil)

        let builderClosure: ExtrinsicBuilderClosure = { builder in
            let nextBuilder = try builder.adding(call: call)
            return try self.bonusService?.applyOnchainBonusForContribution(
                amount: contribution,
                using: nextBuilder
            ) ?? nextBuilder
        }

        extrinsicService.submit(
            builderClosure,
            signer: signingWrapper,
            runningIn: .main,
            completion: { [weak self] result in
                guard let self, self.submissionState.completeExtrinsic(requestId) else { return }
                self.confirmPresenter?.didSubmitContribution(result: result, requestId: requestId)
            }
        )
    }
}

extension CrowdloanContributionConfirmInteractor: CrowdloanContributionConfirmInteractorInputProtocol {
    func submit(contribution: BigUInt, requestId: UUID) {
        guard submissionState.begin(requestId) else { return }
        if let bonusService = bonusService {
            bonusService.applyOffchainBonusForContribution(amount: contribution) { [weak self] result in
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        self?.submitExtrinsic(for: contribution, requestId: requestId)
                    case let .failure(error):
                        guard let self, self.submissionState.failPreparation(requestId) else { return }
                        self.confirmPresenter?.didSubmitContribution(result: .failure(error), requestId: requestId)
                    }
                }
            }
        } else {
            submitExtrinsic(for: contribution, requestId: requestId)
        }
    }

    func estimateFee(for contribution: BigUInt) {
        estimateFee(for: contribution, bonusService: bonusService)
    }
}
