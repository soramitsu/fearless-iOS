import XCTest
@testable import fearless

final class HistoryContinuationBoundaryTests: XCTestCase {
    func testSubqueryEmptyEndCursorCannotAdvance() throws {
        let fixture = try SubqueryHistoryPipelineFixture()
        let page = try fixture.resolve(
            fixture.wrapper(),
            pageInfo: [
                "startCursor": "first",
                "endCursor": "",
                "hasNextPage": true
            ]
        )
        XCTAssertNil(page.context)
    }

    func testSoraEmptyEndCursorCannotAdvance() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .sora)
        let page = try fixture.resolveSora(
            fixture.wrapper(),
            pageInfo: [
                "startCursor": "first",
                "endCursor": "",
                "hasNextPage": true
            ]
        )
        XCTAssertNil(page.context)
    }
}
