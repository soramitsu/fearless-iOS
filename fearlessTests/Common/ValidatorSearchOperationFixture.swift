import Foundation
import RobinHood
import XCTest
@testable import fearless

final class ValidatorSearchOperationFixture {
    let factory = ValidatorInfoOperationProbe()
    let manager = BalanceOperationProbe()
    let output = ValidatorSearchOperationOutput()
    let first = Data(repeating: 1, count: 32)
    let second = Data(repeating: 2, count: 32)

    deinit {
        factory.operations.forEach { $0.completionBlock = nil }
    }

    func strategy() -> ValidatorSearchRelaychainStrategy {
        ValidatorSearchRelaychainStrategy(
            validatorOperationFactory: factory, operationManager: manager, output: output
        )
    }

    func complete(_ index: Int, _ result: Result<[SelectedValidatorInfo], Error>) throws {
        let operation = factory.operations[index]
        operation.result = result
        let completion = try XCTUnwrap(operation.completionBlock)
        operation.completionBlock = nil
        completion()
    }

    func drain(_ test: XCTestCase) {
        let completed = test.expectation(description: "Search completion delivered on main")
        DispatchQueue.main.async { completed.fulfill() }
        test.wait(for: [completed], timeout: 2)
    }
}

final class ValidatorSearchOperationOutput: ValidatorSearchRelaychainStrategyOutput {
    var values: [SelectedValidatorInfo?] = []
    var errors: [NSError] = []
    var deliveredOnMain: [Bool] = []

    func didReceiveValidatorInfo(_ validatorInfo: SelectedValidatorInfo?) {
        values.append(validatorInfo)
        deliveredOnMain.append(Thread.isMainThread)
    }

    func didReceiveError(_ error: Error) {
        errors.append(error as NSError)
        deliveredOnMain.append(Thread.isMainThread)
    }
}
