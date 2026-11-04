import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class RewardExplorerFixture {
    enum Kind: CaseIterable { case subquery, arrowsquid, giantsquid }
    static let endpoint = URL(string: "https://reward-contract.invalid/graphql")
    static let accountId = Data(repeating: 1, count: 32)
    let kind: Kind
    let chain: ChainModel
    let address: String
    let factory: RewardOperationFactoryProtocol

    init(_ kind: Kind, endpoint: URL? = RewardExplorerFixture.endpoint) throws {
        self.kind = kind
        chain = ChainModel(
            rank: nil,
            disabled: false,
            chainId: "reward-contract",
            paraId: nil,
            name: "Rewards",
            assets: [],
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            icon: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
        address = try AddressFactory.address(for: Self.accountId, chainFormat: chain.chainFormat)
        switch kind {
        case .subquery: factory = SubqueryRewardOperationFactory(url: endpoint)
        case .arrowsquid: factory = ArrowsquidRewardOperationFactory(url: endpoint)
        case .giantsquid: factory = GiantsquidRewardOperationFactory(url: endpoint, chain: chain)
        }
    }

    func remote<T>(_ operation: BaseOperation<T>) throws -> NetworkOperation<T> {
        try XCTUnwrap(operation as? NetworkOperation<T>)
    }

    func query<T>(_ operation: BaseOperation<T>) throws -> String {
        let request = try remote(operation).requestFactory.createRequest()
        XCTAssertEqual(request.url, Self.endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["query"])
        return try XCTUnwrap(json["query"] as? String)
    }

    func decode<T>(_ operation: BaseOperation<T>, _ object: [String: Any]) throws -> T {
        try decodeData(operation, JSONSerialization.data(withJSONObject: object))
    }

    func decodeData<T>(_ operation: BaseOperation<T>, _ data: Data) throws -> T {
        let response = try XCTUnwrap(HTTPURLResponse(
            url: XCTUnwrap(Self.endpoint),
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        ))
        return try remote(operation).resultFactory.createResult(data: data, response: response, error: nil).get()
    }

    func history(start: Int64? = nil, end: Int64? = nil, address: String? = nil) -> BaseOperation<RewardOrSlashResponse> {
        factory.createHistoryOperation(address: address ?? self.address, startTimestamp: start, endTimestamp: end)
    }

    func delegator(start: Int64? = nil, end: Int64? = nil, address: String? = nil) -> BaseOperation<RewardHistoryResponseProtocol> {
        factory.createDelegatorRewardsOperation(address: address ?? self.address, startTimestamp: start, endTimestamp: end)
    }

    static func completed<T>(_ result: Result<T, Error>) -> BaseOperation<T> {
        let operation = BaseOperation<T>()
        operation.result = result
        return operation
    }

    func apr(round: BaseOperation<String> = RewardExplorerFixture.completed(.success("41")), ids: @escaping () throws -> [AccountId] = { [RewardExplorerFixture.accountId] }) -> BaseOperation<CollatorAprResponse> {
        factory.createAprOperation(for: ids, dependingOn: round)
    }

    func roundEnvelope(_ nodes: [[String: Any]]) -> [String: Any] {
        ["data": ["rounds": kind == .subquery ? ["nodes": nodes] as Any : nodes]]
    }

    func aprEnvelope(_ nodes: [[String: Any]]) -> [String: Any] {
        kind == .subquery ? ["data": ["collatorRounds": ["nodes": nodes]]] : ["data": ["stakers": nodes]]
    }

    func aprNode(id: String, value: Double) -> [String: Any] {
        kind == .subquery ? ["collatorId": id, "apr": value] : ["stashId": id, "apr24h": value]
    }

    func emptyHistory() -> [String: Any] {
        switch kind {
        case .subquery: return ["data": ["historyElements": ["nodes": []]]]
        case .arrowsquid: return ["data": ["historyElements": []]]
        case .giantsquid: return ["data": ["stakingRewards": []]]
        }
    }

    func assertRejected<T>(_ operation: BaseOperation<T>, file: StaticString = #filePath, line: UInt = #line) {
        if let operation = operation as? NetworkOperation<T> {
            XCTAssertThrowsError(try operation.requestFactory.createRequest(), file: file, line: line)
        } else {
            guard let result = operation.result else {
                return XCTFail("Expected a completed rejected operation", file: file, line: line)
            }
            XCTAssertThrowsError(try result.get(), file: file, line: line)
        }
    }
}
