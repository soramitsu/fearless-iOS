import BigInt
import RobinHood
import SSFExtrinsicKit
import SSFModels
import XCTest
@testable import SSFXCM
@testable import fearless

@MainActor
final class CrossChainInteractorFixture {
    let form: CrossChainPresenterFixture
    let service = CrossChainFeeServiceProbe()
    let subscriptions = SendSubscriptionsProbe()
    let minimum = BalanceMinimumProbe()
    let output = CrossChainInteractorOutputProbe()
    let queue = OperationQueue()
    let interactor: CrossChainInteractor

    init() throws {
        let form = try CrossChainPresenterFixture(); self.form = form
        interactor = CrossChainInteractor(
            reviewedRoute: form.route, chainAssetFetching: SendCatalogProbe(), accountInfoSubscriptionAdapter: subscriptions,
            depsContainer: CrossChainDepsContainer(wallet: form.wallet), originFeeEstimator: service,
            runtimeItemRepository: AnyDataProviderRepository(CrossChainRuntimeRepository()), operationQueue: queue,
            logger: Logger.shared, wallet: form.wallet,
            addressChainDefiner: AddressChainDefiner(
                operationManager: OperationManagerFacade.sharedManager,
                chainModelRepository: AnyDataProviderRepository(SendEmptyChainRepository()),
                wallet: form.wallet
            ),
            existentialDepositService: minimum, storageRequestPerformer: nil
        )
        interactor.deps = CrossChainDepsContainer.CrossChainConfirmationDeps(
            xcmServices: XcmReadOnlyServices(
                extrinsic: service,
                destinationFeeFetcher: service,
                availableDestionationFetching: service
            ),
            destinationExistentialDepositService: nil, destinationStorageRequestPerformer: nil
        )
    }

    func finish() {
        output.originDelivered = nil
        output.destinationDelivered = nil
        service.releaseRemaining()
    }

    func setup(_ test: XCTestCase) async {
        let ready = test.expectation(description: "Runtime repository completion")
        output.onSetup = { ready.fulfill() }; interactor.setup(with: output)
        await test.fulfillment(of: [ready], timeout: 2); output.onSetup = nil
    }

    func request(_ amount: Decimal, test: XCTestCase) async {
        let origin = test.expectation(description: "Origin request started")
        let destination = test.expectation(description: "Destination request started")
        service.onOriginRequest = { origin.fulfill() }; output.destinationDelivered = { destination.fulfill() }
        interactor.estimateFee(originChainAsset: form.origin, destinationChainModel: form.destination, amount: amount)
        await test.fulfillment(of: [origin, destination], timeout: 2)
        service.onOriginRequest = nil; output.destinationDelivered = nil
    }

    func origin(_ value: BigUInt) -> SSFExtrinsicKit.FeeExtrinsicResult {
        .success(SSFExtrinsicKit.RuntimeDispatchInfo(
            inclusionFee: SSFExtrinsicKit.FeeDetails(baseFee: value, lenFee: 0, adjustedWeightFee: 0)
        ))
    }

    func destination(_ value: BigUInt) throws -> Result<DestXcmFee, Error> {
        let data = try JSONSerialization.data(withJSONObject: [
            "symbol": "DOT", "precision": "18", "feeInPlanks": value.description
        ])
        return .success(try JSONDecoder().decode(DestXcmFee.self, from: data))
    }
}
