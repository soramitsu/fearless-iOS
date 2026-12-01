import Foundation
import RobinHood
import SSFModels
import SSFUtils
import XCTest
@testable import fearless

final class SquidHistoryFixture {
    enum Kind: String, CaseIterable {
        case subsquid, arrowsquid, giantsquid
        static let offsetKinds: [Kind] = [.subsquid, .arrowsquid]
    }

    let kind: Kind
    let repository = ExplorerHistoryRepository()
    let chain: ChainModel
    let asset: AssetModel
    let owner: String
    let peer: String
    let factory: HistoryOperationFactoryProtocol

    init(_ kind: Kind, hasEndpoint: Bool = true, utility: Bool = true) throws {
        self.kind = kind
        asset = AssetModel(
            id: utility ? "0" : "7", name: "TOK", symbol: "TOK", precision: 2,
            isUtility: utility, isNative: utility, type: .normal
        )
        let endpoint = try XCTUnwrap(URL(string: "https://history.invalid/\(kind.rawValue)"))
        // Both offset schemas use the registry's subsquid explorer type.
        let apiType = kind == .arrowsquid ? Kind.subsquid.rawValue : kind.rawValue
        let history = hasEndpoint ? try XCTUnwrap(ChainModel.BlockExplorer(type: apiType, url: endpoint)) : nil
        chain = ChainModel(
            rank: nil, disabled: false, chainId: "history", paraId: nil, name: "History",
            assets: [asset], xcm: nil, nodes: [], addressPrefix: 42, icon: nil,
            externalApi: history.map { .init(history: $0) },
            iosMinAppVersion: nil, identityChain: nil
        )
        owner = try AddressFactory.address(for: RewardEngineFixture.first, chainFormat: chain.chainFormat)
        peer = try AddressFactory.address(for: RewardEngineFixture.second, chainFormat: chain.chainFormat)
        let storage = AnyDataProviderRepository(repository)
        switch kind {
        case .subsquid: factory = SubsquidHistoryOperationFactory(txStorage: storage)
        case .arrowsquid: factory = ArrowsquidHistoryOperationFactory(txStorage: storage)
        case .giantsquid: factory = GiantsquidHistoryOperationFactory(txStorage: storage)
        }
    }

    func wrapper(
        count: Int = 2, context: [String: String]? = nil,
        filters: [WalletTransactionHistoryFilter] = WalletTransactionHistoryFilter.defaultFilters()
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        factory.fetchTransactionHistoryOperation(
            asset: asset, chain: chain, address: owner, filters: filters,
            pagination: Pagination(count: count, context: context)
        )
    }

    func remote<Remote>(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>, _: Remote.Type
    ) throws -> NetworkOperation<Remote> {
        try XCTUnwrap(wrapper.dependencies.compactMap { $0 as? NetworkOperation<Remote> }.first)
    }

    func request(_ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>) throws -> URLRequest {
        switch kind {
        case .subsquid: return try remote(wrapper, SubsquidHistoryResponse.self).requestFactory
            .createRequest()
        case .arrowsquid: return try remote(wrapper, ArrowsquidHistoryResponse.self).requestFactory
            .createRequest()
        case .giantsquid: return try remote(wrapper, GiantsquidResponseData.self).requestFactory
            .createRequest()
        }
    }

    func query(_ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>) throws -> String {
        let body = try XCTUnwrap(request(wrapper).httpBody)
        let dictionary = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        return try XCTUnwrap(dictionary["query"] as? String)
    }

    func resolve(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>, nodes: [[String: Any]] = []
    ) throws -> AssetTransactionPageData {
        let key = kind == .giantsquid ? "transfers" : "historyElements"
        return try resolveRaw(wrapper, envelope: ["data": [key: nodes]])
    }

    func resolveRaw(
        _ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>, envelope: [String: Any]
    ) throws -> AssetTransactionPageData {
        let data = try JSONSerialization.data(withJSONObject: envelope)
        switch kind {
        case .subsquid: try install(data, on: remote(wrapper, SubsquidHistoryResponse.self))
        case .arrowsquid: try install(data, on: remote(wrapper, ArrowsquidHistoryResponse.self))
        case .giantsquid: try install(data, on: remote(wrapper, GiantsquidResponseData.self))
        }
        return try execute(wrapper)
    }

    private func install<Remote>(_ data: Data, on remote: NetworkOperation<Remote>) throws {
        let response = try XCTUnwrap(HTTPURLResponse(
            url: XCTUnwrap(chain.externalApi?.history?.url), statusCode: 200,
            httpVersion: nil, headerFields: ["Content-Type": "application/json"]
        ))
        remote.result = try remote.resultFactory.createResult(data: data, response: response, error: nil)
    }

    func fail(_ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>, error: Error) throws {
        switch kind {
        case .subsquid: try remote(wrapper, SubsquidHistoryResponse.self).result = .failure(error)
        case .arrowsquid: try remote(wrapper, ArrowsquidHistoryResponse.self).result = .failure(error)
        case .giantsquid: try remote(wrapper, GiantsquidResponseData.self).result = .failure(error)
        }
    }

    func execute(_ wrapper: CompoundOperationWrapper<AssetTransactionPageData?>) throws
        -> AssetTransactionPageData {
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
        queue.addOperations(wrapper.allOperations, waitUntilFinished: true)
        let result = try XCTUnwrap(wrapper.targetOperation.result)
        let page = try result.get()
        return try XCTUnwrap(page)
    }

    func local(id: String, timestamp: Int64 = 1_700_000_010) -> TransactionHistoryItem {
        TransactionHistoryItem(
            sender: owner, receiver: peer, status: .pending, txHash: id, timestamp: timestamp,
            fee: "25", blockNumber: nil, txIndex: nil, callPath: .transfer, call: nil
        )
    }
}
