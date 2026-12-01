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

    private func checkReefMissingCursor(
        _ category: String,
        cursor: String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        var info: [String: Any] = ["hasNextPage": true]
        info["endCursor"] = cursor
        let page = try fixture.resolveReef(
            fixture.wrapper(),
            connections: [category: ["edges": [], "pageInfo": info]]
        )
        XCTAssertNil(
            page.context,
            "hasNextPage without a usable end cursor cannot advance",
            file: file,
            line: line
        )
    }

    func testReefTransferMissingCursorCannotAdvance() throws {
        try checkReefMissingCursor("transfersConnection", cursor: nil)
    }

    func testReefStakingMissingCursorCannotAdvance() throws {
        try checkReefMissingCursor("stakingsConnection", cursor: nil)
    }

    func testReefExtrinsicMissingCursorCannotAdvance() throws {
        try checkReefMissingCursor("extrinsicsConnection", cursor: nil)
    }

    func testReefTransferEmptyCursorCannotAdvance() throws {
        try checkReefMissingCursor("transfersConnection", cursor: "")
    }

    func testReefStakingEmptyCursorCannotAdvance() throws {
        try checkReefMissingCursor("stakingsConnection", cursor: "")
    }

    func testReefExtrinsicEmptyCursorCannotAdvance() throws {
        try checkReefMissingCursor("extrinsicsConnection", cursor: "")
    }

    func testMissingCursorPreservesAnotherCategoryValidContinuation() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(fixture.wrapper(), connections: [
            "transfersConnection": ["edges": [], "pageInfo": ["hasNextPage": true]],
            "extrinsicsConnection": ["edges": [], "pageInfo": ["endCursor": "valid", "hasNextPage": true]]
        ])
        XCTAssertEqual(page.context, ["extrinsicCursor": "valid"])
    }

    func testTerminalCategoryCursorCannotMaskMissingActiveCursor() throws {
        let fixture = try SubqueryHistoryPipelineFixture(kind: .reef)
        let page = try fixture.resolveReef(fixture.wrapper(), connections: [
            "transfersConnection": ["edges": [], "pageInfo": ["hasNextPage": true]],
            "extrinsicsConnection": ["edges": [], "pageInfo": ["endCursor": "last", "hasNextPage": false]]
        ])
        XCTAssertNil(page.context)
    }
}
