import Foundation
import RobinHood
import XCTest
@testable import fearless

final class ReefRewardServiceFixture {
    let manager = OperationManager()
    let era = RewardEraService()
    let performer = RewardPrefixPerformer()
    let service: ReefRewardCalculatorService
    let failure = NSError(domain: "reef reward fixture", code: 19)
    init() throws {
        service = ReefRewardCalculatorService(
            chainAsset: RewardEngineFixture.asset, eraValidatorsService: era,
            operationManager: manager, chainRegistry: ChainRegistryProtocolStub(),
            storageRequestPerformer: performer
        )
        try performer.set("ErasTotalStake", value: ["1": "500", "2": "500"])
        try performer.set("ErasValidatorReward", value: ["1": "10", "2": "10"])
        let points: [String: Any] = ["total": "100", "individual": [
            [RewardEngineFixture.first.base64EncodedString(), "30"],
            [RewardEngineFixture.second.base64EncodedString(), "70"]
        ]]
        try performer.set("ErasRewardPoints", value: ["1": points, "2": points])
    }

    func calculator(start: (() -> Void)? = nil) throws -> RewardCalculatorEngineProtocol {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "reef calculator completes")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient)
        start?()
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 2), .completed)
        return try XCTUnwrap(operation.result).get()
    }

    func assertFailure(
        start: (() -> Void)? = nil,
        expected: NSError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let operation = service.fetchCalculatorOperation()
        let completed = XCTestExpectation(description: "failed reef dependency completes calculator")
        operation.completionBlock = { completed.fulfill() }
        manager.enqueue(operations: [operation], in: .transient); start?()
        let status = XCTWaiter.wait(for: [completed], timeout: 2)
        XCTAssertEqual(status, .completed, file: file, line: line)
        guard status == .completed else { return }
        guard case let .failure(error)? = operation.result else {
            XCTFail("Failed reward request must not produce an estimate", file: file, line: line); return
        }
        XCTAssertEqual(error as NSError, expected, file: file, line: line)
    }
}
