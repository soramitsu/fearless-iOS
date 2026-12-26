import Foundation
import RobinHood
import XCTest
@testable import fearless

final class ValidatorSearchCompletionControl {
    let factory = ValidatorInfoOperationProbe()
    let manager = BalanceOperationProbe()
    var validators: [SelectedValidatorInfo] = []
    var requests: [AccountId] {
        factory.requested.flatMap { $0 }
    }

    deinit {
        factory.operations.forEach { $0.completionBlock = nil }
    }

    /// Call the real strategy's completion, including cancelled work whose response was already in flight.
    func complete(_ index: Int, _ result: Result<[SelectedValidatorInfo], Error>) throws {
        let operation = try XCTUnwrap(factory.operations.indices.contains(index) ? factory.operations[index] : nil)
        operation.result = result
        let completion = try XCTUnwrap(operation.completionBlock)
        operation.completionBlock = nil
        completion()
    }

    func drainMain(_ test: XCTestCase) {
        let drained = test.expectation(description: "Search operation completion delivered")
        DispatchQueue.main.async { drained.fulfill() }
        test.wait(for: [drained], timeout: 2)
    }
}
