import XCTest
@testable import fearless

final class ChainCatalogDuplicateTests: XCTestCase {
    func testIdenticalWholeRecordsCoalesceRegardlessOfObjectKeyOrder() throws {
        let data = Data("[{\"chainId\":\"one\",\"unknown\":{\"b\":2,\"a\":1}},{\"unknown\":{\"a\":1,\"b\":2},\"chainId\":\"one\"},{\"chainId\":\"two\"}]".utf8)
        let result = try ChainSyncService.coalescingIdenticalChainRecords(data)
        let records = try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [[String: Any]])
        XCTAssertEqual(records.compactMap { $0["chainId"] as? String }, ["one", "two"])
        XCTAssertEqual((records[0]["unknown"] as? [String: Int])?["a"], 1)
    }

    func testConflictsInUnknownFieldsNodeOrderAndBooleanValuesRemainRejected() throws {
        for pair in [
            "{\"unknown\":1},{\"unknown\":2}",
            "{\"nodes\":[\"a\",\"b\"]},{\"nodes\":[\"b\",\"a\"]}",
            "{\"disabled\":true},{\"disabled\":1}"
        ] {
            let records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("[\(pair)]".utf8)) as? [[String: Any]])
            let data = try JSONSerialization.data(withJSONObject: records.map { $0.merging(["chainId": "one"]) { _, new in new } })
            XCTAssertThrowsError(try ChainSyncService.coalescingIdenticalChainRecords(data)) { error in
                guard case ChainSyncServiceError.duplicateRemoteChainIdentifier("one") = error else { return XCTFail("Unexpected \(error)") }
            }
        }
    }

    func testUniqueRecordsKeepOriginalBytesAndMalformedJSONFails() throws {
        let data = Data("[ { \"chainId\" : \"one\" }, { \"name\" : \"missing identifier\" } ]".utf8)
        XCTAssertEqual(try ChainSyncService.coalescingIdenticalChainRecords(data), data)
        XCTAssertThrowsError(try ChainSyncService.coalescingIdenticalChainRecords(Data("[".utf8)))
    }
}
