import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class SubqueryHistoryPipelineFixture {
    enum Kind: String { case subquery, sora, reef }
    let repository = ExplorerHistoryRepository()
    let registry: ParachainOperationRegistry
    let chain: ChainModel
    let asset: AssetModel
    let owner: String
    let peer: String
    let factory: HistoryOperationFactoryProtocol

    init(hasEndpoint: Bool = true, kind: Kind = .subquery) throws {
        registry = try ParachainOperationRegistry()
        asset = AssetModel(
            id: "0", name: "TOK", symbol: "TOK", precision: 2,
            currencyId: kind == .sora ? "xor" : nil, isUtility: true, isNative: true, type: .normal
        )
        let endpoint = try XCTUnwrap(URL(string: "https://history.invalid/graphql"))
        chain = ChainModel(
            rank: nil, disabled: false, chainId: "history", paraId: nil, name: "History",
            assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            externalApi: hasEndpoint ? .init(history: .init(type: kind.rawValue, url: endpoint)) : nil,
            iosMinAppVersion: nil, identityChain: nil
        )
        owner = try AddressFactory.address(for: RewardEngineFixture.first, chainFormat: chain.chainFormat)
        peer = try AddressFactory.address(for: RewardEngineFixture.second, chainFormat: chain.chainFormat)
        switch kind {
        case .subquery:
            factory = SubqueryHistoryOperationFactory(
                txStorage: AnyDataProviderRepository(repository), chainRegistry: registry
            )
        case .sora:
            factory = SoraSubsquidHistoryOperationFactory(
                txStorage: AnyDataProviderRepository(repository), chainRegistry: registry
            )
        case .reef:
            factory = ReefSubsquidHistoryOperationFactory(txStorage: AnyDataProviderRepository(repository))
        }
    }

    func wrapper(
        context: [String: String]? = nil,
        filters: [WalletTransactionHistoryFilter] = WalletTransactionHistoryFilter.defaultFilters()
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        factory.fetchTransactionHistoryOperation(
            asset: asset, chain: chain, address: owner, filters: filters,
            pagination: Pagination(count: 25, context: context)
        )
    }

    func httpResponse() throws -> HTTPURLResponse {
        let url = try XCTUnwrap(URL(string: "https://history.invalid/graphql"))
        return try XCTUnwrap(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        ))
    }

    func remote(_ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>)
        throws -> NetworkOperation<SubqueryHistoryData> {
        try XCTUnwrap(wrapper.dependencies.compactMap { $0 as? NetworkOperation<SubqueryHistoryData> }.first)
    }

    func query(_ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>) throws -> String {
        let request = try remote(wrapper).requestFactory.createRequest()
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let json = try XCTUnwrap(
            JSONSerialization
                .jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
        )
        return try XCTUnwrap(json["query"] as? String)
    }

    func resolve(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>,
        nodes: [[String: Any]] = [], pageInfo: [String: Any] = [:]
    ) throws -> AssetTransactionPageData {
        let remote = try remote(wrapper)
        remote.result = try remote.resultFactory.createResult(
            data: JSONSerialization.data(withJSONObject: ["data": ["historyElements": [
                "pageInfo": pageInfo, "nodes": nodes
            ]]]), response: httpResponse(), error: nil
        )
        return try execute(wrapper)
    }

    func typedRemote<Remote>(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>, _: Remote.Type
    ) throws -> NetworkOperation<Remote> {
        try XCTUnwrap(wrapper.dependencies.compactMap { $0 as? NetworkOperation<Remote> }.first)
    }

    func resolveSora(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>,
        nodes: [[String: Any]] = [], pageInfo: [String: Any] = [:]
    ) throws -> AssetTransactionPageData {
        let remote = try typedRemote(wrapper, SoraSubsquidHistoryConnectionResponse.self)
        remote.result = try remote.resultFactory.createResult(
            data: JSONSerialization.data(withJSONObject: ["data": ["historyElementsConnection": [
                "pageInfo": pageInfo, "edges": nodes.map { ["node": $0] }, "totalCount": nodes.count
            ]]]), response: httpResponse(), error: nil
        )
        return try execute(wrapper)
    }

    func resolveReef(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>,
        connections: [String: Any] = [:]
    ) throws -> AssetTransactionPageData {
        let remote = try typedRemote(wrapper, ReefResponseData.self)
        remote.result = try remote.resultFactory.createResult(
            data: JSONSerialization.data(withJSONObject: ["data": connections]), response: httpResponse(),
            error: nil
        )
        return try execute(wrapper)
    }

    func soraNode(
        module: String = "assets",
        method: String = "transfer",
        success: Bool = true,
        assetId: String = "xor"
    ) -> [String: Any] {
        ["id": "tx", "address": owner, "module": module, "method": method,
         "timestamp": 1_700_000_000, "networkFee": "25", "execution": ["success": success],
         "data": ["assetId": assetId, "amount": "123.45", "from": owner, "to": peer]]
    }

    func execute(_ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>) throws
        -> AssetTransactionPageData {
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        let result = try XCTUnwrap(wrapper.targetOperation.result)
        let page = try result.get()
        return try XCTUnwrap(page)
    }

    func transfer(id: String = "tx", incoming: Bool = false, success: Bool = true) -> [String: Any] {
        ["id": id, "timestamp": "1700000000", "address": owner, "transfer": [
            "amount": "12345", "from": incoming ? peer : owner, "to": incoming ? owner : peer,
            "fee": "25", "success": success, "extrinsicHash": id
        ]]
    }

    func local(
        id: String, timestamp: Int64 = 1_700_000_010,
        status: TransactionHistoryItem.Status = .pending, blockNumber: UInt64? = nil
    ) -> TransactionHistoryItem {
        TransactionHistoryItem(
            sender: owner, receiver: peer, status: status, txHash: id, timestamp: timestamp,
            fee: "25", blockNumber: blockNumber, txIndex: nil, callPath: .transfer, call: nil
        )
    }
}
