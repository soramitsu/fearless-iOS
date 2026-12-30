import Foundation
import RobinHood
import SoraFoundation
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class ValidatorInfoFlowFixture {
    enum Mode: CaseIterable { case relay, pool }
    let asset = SendPresenterFixture.chainAsset(chainId: "validator-flow", symbol: "TST", precision: 2)
    let wallet = AccountGenerator.generateMetaAccount()
    let id = Data(repeating: 1, count: 32)
    let factory = ValidatorInfoOperationProbe()
    let manager = BalanceOperationProbe()
    let output = ValidatorInfoStrategyProbe()

    deinit {
        factory.operations.forEach { $0.completionBlock = nil }
    }

    func address(_ value: UInt8 = 1) throws -> String {
        try AddressFactory.address(for: Data(repeating: value, count: 32), chainFormat: asset.chain.chainFormat)
    }

    func strategy(
        _ mode: Mode, cached: ValidatorInfoProtocol? = nil, address: String?
    ) -> ValidatorInfoStrategy {
        switch mode {
        case .relay:
            return ValidatorInfoRelaychainStrategy(
                validatorInfo: cached, accountAddress: address, wallet: wallet, chainAsset: asset,
                validatorOperationFactory: factory, operationManager: manager, output: output
            )
        case .pool:
            return ValidatorInfoPoolStrategy(
                validatorInfo: cached, accountAddress: address, wallet: wallet, chainAsset: asset,
                validatorOperationFactory: factory, operationManager: manager, output: output
            )
        }
    }

    func complete(_ index: Int, _ result: Result<[SelectedValidatorInfo], Error>) throws {
        let operation = factory.operations[index]
        operation.result = result
        let completion = try XCTUnwrap(operation.completionBlock)
        operation.completionBlock = nil
        completion()
    }

    func drainMain(_ test: XCTestCase) {
        let drained = test.expectation(description: "Pending validator completion delivered")
        DispatchQueue.main.async { drained.fulfill() }
        test.wait(for: [drained], timeout: 2)
    }
}

final class ValidatorInfoOperationProbe: ValidatorOperationFactoryProtocol {
    var requested: [[AccountId]] = []
    var operations: [BaseOperation<[SelectedValidatorInfo]>] = []
    func wannabeValidatorsOperation(
        for accountIdList: [AccountId]
    ) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        requested.append(accountIdList)
        let operation = BaseOperation<[SelectedValidatorInfo]>()
        operations.append(operation)
        return CompoundOperationWrapper(targetOperation: operation)
    }

    func nomination(accountId _: AccountId) -> CompoundOperationWrapper<Nomination?> {
        XCTFail("Unrelated nomination request")
        return .createWithResult(nil)
    }

    func fetchAllValidators() -> CompoundOperationWrapper<[ElectedValidatorInfo]> {
        XCTFail("Unrelated catalogue request")
        return .createWithResult([])
    }

    func allElectedOperation() -> CompoundOperationWrapper<[ElectedValidatorInfo]> {
        XCTFail("Unrelated elected catalogue request")
        return .createWithResult([])
    }

    func allSelectedOperation(
        by _: Nomination, nominatorAddress _: AccountAddress
    ) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        XCTFail("Unrelated selected catalogue request")
        return .createWithResult([])
    }

    func activeValidatorsOperation(for _: AccountAddress) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        XCTFail("Unrelated active catalogue request")
        return .createWithResult([])
    }

    func pendingValidatorsOperation(for _: [AccountId]) -> CompoundOperationWrapper<[SelectedValidatorInfo]> {
        XCTFail("Unrelated pending catalogue request")
        return .createWithResult([])
    }
}

final class ValidatorInfoStrategyProbe: ValidatorInfoRelaychainStrategyOutput, ValidatorInfoPoolStrategyOutput {
    var values: [ValidatorInfoProtocol] = []
    var errors: [NSError] = []
    var events: [String] = []
    var deliveredOnMain: [Bool] = []
    func didReceiveValidatorInfo(_ validatorInfo: ValidatorInfoProtocol) {
        values.append(validatorInfo)
        events.append("value")
        deliveredOnMain.append(Thread.isMainThread)
    }

    func didReceiveError(_ error: Error) {
        errors.append(error as NSError)
        events.append("error")
        deliveredOnMain.append(Thread.isMainThread)
    }

    func didStartLoading() {
        events.append("loading")
    }
}
