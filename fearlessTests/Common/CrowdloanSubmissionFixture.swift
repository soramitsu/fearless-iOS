import BigInt
import IrohaCrypto
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class CrowdloanSubmissionFixture {
    let bonus = CrowdloanSubmissionBonus()
    let extrinsic = CrowdloanSubmissionExtrinsic()
    let output = CrowdloanSubmissionOutput()
    let interactor: CrowdloanContributionConfirmInteractor

    init() throws {
        let data = try CrowdloanConfirmFixture()
        let runtime = DummyRuntimeProvider()
        interactor = CrowdloanContributionConfirmInteractor(
            paraId: 2000, selectedMetaAccount: data.wallet, chainAsset: data.asset,
            runtimeService: runtime, feeProxy: ExtrinsicFeeProxy(), extrinsicService: extrinsic,
            crowdloanLocalSubscriptionFactory: CrowdloanLocalSubscriptionFactoryStub(),
            walletLocalSubscriptionFactory: WalletLocalSubscriptionFactoryStub(),
            jsonLocalSubscriptionFactory: JsonDataProviderFactoryStub(sources: [:]),
            signingWrapper: CrowdloanSubmissionSigner(), bonusService: bonus,
            operationManager: BalanceOperationProbe(), existentialDepositService: BalanceMinimumProbe(),
            callFactory: SubstrateCallFactoryDefault(runtimeService: runtime)
        )
        interactor.presenter = output
    }

    func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}

final class CrowdloanSubmissionOutput: CrowdloanContributionConfirmInteractorOutputProtocolStub {
    var completed: [(UUID, Result<String, Error>)] = []
    override func didSubmitContribution(result: Result<String, Error>, requestId: UUID) {
        completed.append((requestId, result))
    }
}

final class CrowdloanSubmissionBonus: CrowdloanBonusServiceProtocol {
    let bonusRate: Decimal = 0
    let termsURL: URL? = nil
    let referralCode: String? = nil
    var requests: [(BigUInt?, (Result<Void, Error>) -> Void)] = []
    func save(referralCode _: String, completion _: @escaping (Result<Void, Error>) -> Void) {
        XCTFail("Referral persistence is outside contribution submission")
    }

    func applyOffchainBonusForContribution(amount: BigUInt?, with closure: @escaping (Result<Void, Error>) -> Void) {
        requests.append((amount, closure))
    }

    func applyOnchainBonusForContribution(
        amount _: BigUInt?, using builder: ExtrinsicBuilderProtocol
    ) throws -> ExtrinsicBuilderProtocol {
        builder
    }
}

private final class CrowdloanSubmissionSigner: SigningWrapperProtocol {
    var mutationAuthorization: MutationOperationAuthorization? {
        nil
    }

    func sign(_: Data) throws -> IRSignatureProtocol {
        XCTFail("Offline contribution controls must never sign")
        throw URLError(.unsupportedURL)
    }
}

final class CrowdloanSubmissionExtrinsic: ExtrinsicServiceProtocol {
    var completions: [ExtrinsicSubmitClosure] = []
    func submit(
        _: @escaping ExtrinsicBuilderClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue,
        completion completionClosure: @escaping ExtrinsicSubmitClosure
    ) {
        completions.append(completionClosure)
    }

    func estimateFee(
        _: @escaping ExtrinsicBuilderClosure, runningIn _: DispatchQueue,
        completion _: @escaping EstimateFeeClosure
    ) {
        XCTFail("No fee estimate is expected while submitting")
    }

    func estimateFee(
        _: @escaping ExtrinsicBuilderIndexedClosure, runningIn _: DispatchQueue, numberOfExtrinsics _: Int,
        completion _: @escaping EstimateFeeIndexedClosure
    ) {
        XCTFail("No batched fee estimate is expected")
    }

    func submit(
        _: @escaping ExtrinsicBuilderIndexedClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue,
        numberOfExtrinsics _: Int, completion _: @escaping ExtrinsicSubmitIndexedClosure
    ) {
        XCTFail("Contribution must use a single extrinsic")
    }

    func submitAndWatch(
        _: @escaping ExtrinsicBuilderClosure, signer _: SigningWrapperProtocol, runningIn _: DispatchQueue,
        completion _: @escaping ExtrinsicSubmitAndWatchClosure
    ) {
        XCTFail("Contribution must use the submit endpoint")
    }
}
