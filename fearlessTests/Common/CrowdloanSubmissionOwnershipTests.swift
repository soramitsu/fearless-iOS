import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrowdloanSubmissionOwnershipTests: XCTestCase {
    func testDuplicateBonusAcknowledgementsSubmitOneExtrinsicAndDeliverOneResult() async throws {
        let fixture = try CrowdloanSubmissionFixture(); let request = UUID()
        fixture.interactor.submit(contribution: 1234, requestId: request)
        fixture.interactor.submit(contribution: 9999, requestId: UUID())
        XCTAssertEqual(fixture.bonus.requests.count, 1)
        XCTAssertEqual(fixture.bonus.requests.first?.0, 1234)
        let bonus = try XCTUnwrap(fixture.bonus.requests.first).1
        bonus(.success(())); bonus(.success(())); bonus(.failure(URLError(.cancelled)))
        await fixture.drainMainQueue()
        XCTAssertEqual(fixture.extrinsic.completions.count, 1)
        let completion = try XCTUnwrap(fixture.extrinsic.completions.first)
        completion(.success("tx")); completion(.failure(URLError(.timedOut)))
        XCTAssertEqual(fixture.output.completed.map(\.0), [request])
        XCTAssertEqual(try fixture.output.completed.first?.1.get(), "tx")
    }

    func testLateBonusCallbacksCannotSubmitOrFailTheNewRetry() async throws {
        let fixture = try CrowdloanSubmissionFixture(); let old = UUID(); let current = UUID()
        fixture.interactor.submit(contribution: 1234, requestId: old)
        let firstBonus = try XCTUnwrap(fixture.bonus.requests.first).1
        firstBonus(.failure(URLError(.timedOut)))
        await fixture.drainMainQueue()
        XCTAssertEqual(fixture.output.completed.map(\.0), [old])
        fixture.interactor.submit(contribution: 5678, requestId: current)
        firstBonus(.success(())); firstBonus(.failure(URLError(.cancelled)))
        await fixture.drainMainQueue()
        XCTAssertTrue(fixture.extrinsic.completions.isEmpty)
        XCTAssertEqual(fixture.output.completed.map(\.0), [old])
        try XCTUnwrap(fixture.bonus.requests.last).1(.success(()))
        await fixture.drainMainQueue()
        XCTAssertEqual(fixture.extrinsic.completions.count, 1)
        try XCTUnwrap(fixture.extrinsic.completions.last)(.success("retry"))
        XCTAssertEqual(fixture.output.completed.map(\.0), [old, current])
    }

    func testLateExtrinsicResultsCannotFinishTheNewRetry() async throws {
        let fixture = try CrowdloanSubmissionFixture(); let old = UUID(); let current = UUID()
        fixture.interactor.submit(contribution: 1234, requestId: old)
        try XCTUnwrap(fixture.bonus.requests.first).1(.success(()))
        await fixture.drainMainQueue()
        let first = try XCTUnwrap(fixture.extrinsic.completions.first)
        first(.failure(URLError(.timedOut)))
        fixture.interactor.submit(contribution: 5678, requestId: current)
        try XCTUnwrap(fixture.bonus.requests.last).1(.success(()))
        await fixture.drainMainQueue()
        first(.success("late")); first(.failure(URLError(.cancelled)))
        XCTAssertEqual(fixture.output.completed.map(\.0), [old])
        XCTAssertEqual(fixture.extrinsic.completions.count, 2)
        try XCTUnwrap(fixture.extrinsic.completions.last)(.success("current"))
        XCTAssertEqual(fixture.output.completed.map(\.0), [old, current])
        XCTAssertEqual(try fixture.output.completed.last?.1.get(), "current")
    }
}
