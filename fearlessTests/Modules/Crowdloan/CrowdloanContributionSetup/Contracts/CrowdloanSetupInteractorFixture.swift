import BigInt
import RobinHood
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class CrowdloanSetupInteractorFixture {
    let data: CrowdloanSetupFixture
    let fee = CrowdloanSetupFeeProxy()
    let output = CrowdloanSetupOutput()
    let interactor: CrowdloanContributionSetupInteractor
    init() throws {
        data = try CrowdloanSetupFixture()
        let runtime = DummyRuntimeProvider()
        interactor = CrowdloanContributionSetupInteractor(
            paraId: 2000, selectedMetaAccount: data.wallet, chainAsset: data.asset,
            runtimeService: runtime, feeProxy: fee,
            extrinsicService: ExtrinsicServiceStub(
                dispatchInfo: .success(RuntimeDispatchInfo(feeValue: 1)),
                txHash: .success("unused")
            ),
            crowdloanLocalSubscriptionFactory: CrowdloanLocalSubscriptionFactoryStub(),
            accountInfoSubscriptionAdapter: SendSubscriptionsProbe(),
            jsonLocalSubscriptionFactory: JsonDataProviderFactoryStub(sources: [:]),
            operationManager: BalanceOperationProbe(), existentialDepositService: BalanceMinimumProbe(),
            callFactory: SubstrateCallFactoryDefault(runtimeService: runtime)
        )
        interactor.presenter = output
    }
}

final class CrowdloanSetupFeeProxy: ExtrinsicFeeProxyProtocol {
    struct Request {
        let id: ExtrinsicFeeId
        let builder: ExtrinsicBuilderClosure
    }

    weak var delegate: ExtrinsicFeeProxyDelegate?
    var requests: [Request] = []
    func estimateFee(
        using _: ExtrinsicServiceProtocol,
        reuseIdentifier: ExtrinsicFeeId,
        setupBy closure: @escaping ExtrinsicBuilderClosure
    ) {
        requests.append(Request(id: reuseIdentifier, builder: closure))
    }
}

final class CrowdloanSetupOutput: CrowdloanContributionInteractorOutputProtocol {
    var funds: [Result<Crowdloan, Error>] = []
    var display: [Result<CrowdloanDisplayInfo?, Error>] = []
    var balances: [Result<AccountInfo?, Error>] = []
    var blocks: [Result<BlockNumber?, Error>] = []
    var fees: [Result<RuntimeDispatchInfo, Error>] = []
    func didReceiveCrowdloan(result: Result<Crowdloan, Error>) { funds.append(result) }
    func didReceiveDisplayInfo(result: Result<CrowdloanDisplayInfo?, Error>) { display.append(result) }
    func didReceiveAccountInfo(result: Result<AccountInfo?, Error>) { balances.append(result) }
    func didReceiveBlockNumber(result: Result<BlockNumber?, Error>) { blocks.append(result) }
    func didReceiveFee(result: Result<RuntimeDispatchInfo, Error>) { fees.append(result) }
    func didReceiveBlockDuration(result _: Result<BlockTime, Error>) {
        XCTFail("No constant fetch in callback contracts")
    }

    func didReceiveLeasingPeriod(result _: Result<LeasingPeriod, Error>) {
        XCTFail("No constant fetch in callback contracts")
    }

    func didReceiveMinimumBalance(result _: Result<BigUInt, Error>) {
        XCTFail("No deposit service in callback contracts")
    }

    func didReceiveMinimumContribution(result _: Result<BigUInt, Error>) {
        XCTFail("No constant fetch in callback contracts")
    }

    func didReceiveLeasingOffset(result _: Result<LeasingOffset, Error>) {
        XCTFail("No constant fetch in callback contracts")
    }
}
