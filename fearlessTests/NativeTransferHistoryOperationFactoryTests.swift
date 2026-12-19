import RobinHood
import SSFModels
import XCTest
@testable import fearless

final class NativeTransferHistoryOperationFactoryTests: XCTestCase {
    private typealias Factory = NativeTransferHistoryOperationFactory

    private struct Network {
        let genesis: String
        let assetId: String
        let symbol: String
        let precision: UInt16
        let prefix: UInt16
        let account: String
        let peer: String

        func asset(
            genesis: String? = nil, id: String? = nil, prefix: UInt16? = nil,
            symbol: String? = nil, precision: UInt16? = nil, history: ChainModel.BlockExplorer? = nil
        ) -> ChainAsset {
            let asset = AssetModel(
                id: id ?? assetId, name: self.symbol, symbol: symbol ?? self.symbol.lowercased(),
                precision: precision ?? self.precision, isUtility: true, isNative: false, type: .normal
            )
            let chain = ChainModel(
                rank: nil, disabled: false, chainId: genesis ?? self.genesis,
                paraId: nil, name: self.symbol, assets: [asset], xcm: nil, nodes: [],
                addressPrefix: prefix ?? self.prefix, icon: nil, externalApi: .init(history: history),
                iosMinAppVersion: nil, identityChain: nil
            )
            return ChainAsset(chain: chain, asset: asset)
        }
    }

    private let acala = Network(
        genesis: "fc41b9bd8ef8fe53d58c7ea67c794c7ec9a73daf05e6d54b14ff6342c99ba64c",
        assetId: "c801d6c1-3edf-41a9-9aea-da705eab249b", symbol: "ACA", precision: 12, prefix: 10,
        account: "23M5ttkmR6KcoUwA7NqBjLuMJFWCvobsD9Zy95MgaAECEhit",
        peer: "23M5ttkmR6Kco7bReRDve6bQUSAcwqebatp3fWGJYb4hDSDJ"
    )
    private let karura = Network(
        genesis: "baf5aabe40646d11f0ee8abbdc64f4a4b7674925cba08e4a05ff9ebed6e2126b",
        assetId: "e71b30a0-2a44-40ff-8b53-a166fadef6c5", symbol: "KAR", precision: 12, prefix: 8,
        account: "qmmNufxeWaAUznVqMTstJ4ZBTt2qUPZD1hnS8yhcssiewPk",
        peer: "tEJTRMGbe4Y6FVP23Zo64kdT2g6F9hUttnuGEry87E7EoV5"
    )
    private let heima = Network(
        genesis: "2fc8bb6ed7c0051bdcf4866c322ed32b6276572713607e3297ccf411b8f14aa9",
        assetId: "10de552c-20cb-4a86-9bf8-cf5827ca2f71", symbol: "HEI", precision: 18, prefix: 31,
        account: "48swKj8HWWvgG16vLSX1gAAff4Q8p9QGjuxxzHLSezpoywMP",
        peer: "48GpUsy2dwUFrmx9h8LBk69rF1irUPEyytvTur7GS4eMAuhq"
    )
    private let neuro = Network(
        genesis: "e7e0962324a3b86c83404dbea483f25fb5dab4c224791c81b756cfc948006174",
        assetId: "af5bf9f0-0009-4cf8-98ed-b988268c94f1", symbol: "NEURO", precision: 12, prefix: 101,
        account: "gJpDhAL2bV68dYMxAGYAKStgRcBUL4t1YGXnL4xmvN2HbcKjR",
        peer: "gJsSmjXUdqusxXpTemdQDmvZ5M7DPK9Q1gWatNe29HEMdiFee"
    )

    private func page(
        _ network: Network, address: String? = nil, context: PaginationContext? = nil,
        load: @escaping (URLRequest) async throws -> Data
    ) throws -> AssetTransactionPageData {
        let asset = network.asset()
        let factory = try XCTUnwrap(Factory(chainAsset: asset, load: load))
        let operation = factory.fetchTransactionHistoryOperation(
            asset: asset.asset, chain: asset.chain, address: address ?? network.account,
            filters: [], pagination: Pagination(count: 100, context: context)
        )
        OperationQueue().addOperations(operation.allOperations, waitUntilFinished: true)
        let result = try XCTUnwrap(operation.targetOperation.result).get()
        return try XCTUnwrap(result)
    }

    func testRedirectsCannotForwardTheSelectedAccountToAnotherHost() throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let source = try XCTUnwrap(URL(string: "https://litentry-api.statescan.io/accounts/\(heima.account)/transfers"))
        let destination = try XCTUnwrap(URL(string: "https://example.org"))
        let redirect = try XCTUnwrap(HTTPURLResponse(url: source, statusCode: 307, httpVersion: nil, headerFields: nil))
        let callback = expectation(description: "Redirect rejected")
        Factory.NoRedirect().urlSession(
            session, task: session.dataTask(with: source), willPerformHTTPRedirection: redirect,
            newRequest: URLRequest(url: destination)
        ) { request in
            XCTAssertNil(request)
            callback.fulfill()
        }
        wait(for: [callback], timeout: 1)
    }

    func testOnlyExactNativeAssetsWithoutConfiguredHistoryAreEligible() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/history"))
        let history = try XCTUnwrap(ChainModel.BlockExplorer(type: "subquery", url: url))
        for network in [acala, karura, heima, neuro] {
            XCTAssertNotNil(Factory(chainAsset: network.asset()))
            XCTAssertNil(Factory(chainAsset: network.asset(genesis: "other")))
            XCTAssertNil(Factory(chainAsset: network.asset(id: "other")))
            XCTAssertNil(Factory(chainAsset: network.asset(prefix: 42)))
            XCTAssertNil(Factory(chainAsset: network.asset(symbol: "LIT")))
            XCTAssertNil(Factory(chainAsset: network.asset(precision: 9)))
            XCTAssertNil(Factory(chainAsset: network.asset(history: history)))
        }
        XCTAssertThrowsError(try page(heima, address: acala.account) { _ in
            XCTFail("Should reject a different network's address before sending a request")
            return Data()
        })
    }

    func testPolkawalletUsesVariablesAndSeparatesEventIdsFromOptionalHashes() throws {
        for network in [acala, karura] {
            let hash = "0xbb5f032d93bc794a49a78d334df18463b1a82be188ad2124e4a6945d77f9add7"
            let row = """
            {"fromId":"\(network.account)","toId":"\(network.peer)","tokenId":"\(network.symbol)","amount":"96450600000000",
             "blockNumber":"12681910","timestamp":"2026-12-19T15:59:30","eventIndex":2,"extrinsic":null}
            """
            let second = row.replacingOccurrences(of: ":2,", with: ":3,").replacingOccurrences(of: "null", with: "\"\(hash)\"")
            let response = """
            {"data":{"_metadata":{"genesisHash":"0x\(network.genesis)"},"transfers":{
            "pageInfo":{"endCursor":"next","hasNextPage":true},"nodes":[\(row),\(second)]}}}
            """
            let first = try page(network) { request in
                let path = network.symbol == "ACA" ? "acala" : "karura"
                XCTAssertEqual(request.url?.absoluteString, "https://api.polkawallet.io/\(path)-history-subql")
                XCTAssertEqual(request.httpMethod, "POST")
                let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                let variables = body?["variables"] as? [String: Any]
                XCTAssertEqual(variables?["address"] as? String, network.account)
                XCTAssertEqual(variables?["token"] as? String, network.symbol)
                XCTAssertEqual(variables?["limit"] as? Int, 100)
                XCTAssertNil(variables?["after"])
                return Data(response.utf8)
            }
            XCTAssertEqual(Set(first.transactions.map(\.transactionId)).count, 2)
            let tx = try XCTUnwrap(first.transactions.first)
            XCTAssertEqual(tx.timestamp, 1_797_695_970)
            XCTAssertEqual(tx.amount.decimalValue, Decimal(string: "96.4506"))
            XCTAssertEqual(tx.type, TransactionType.outgoing.rawValue)
            XCTAssertEqual(tx.peerName, network.peer)
            XCTAssertTrue(tx.fees.isEmpty)
            XCTAssertEqual(tx.context?[Factory.hashKey], "")
            XCTAssertEqual(first.transactions.last?.context?[Factory.hashKey], hash)
            let next = try page(network, context: first.context) { request in
                let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                XCTAssertEqual((body?["variables"] as? [String: Any])?["after"] as? String, "next")
                return Data(response.replacingOccurrences(of: "true", with: "false").utf8)
            }
            XCTAssertNil(next.context)
            for bad in [response.replacingOccurrences(of: network.genesis, with: "other"),
                        response.replacingOccurrences(of: second, with: row),
                        response.replacingOccurrences(of: network.symbol, with: "OTHER"),
                        response.replacingOccurrences(of: network.account, with: network.peer),
                        response.replacingOccurrences(of: network.peer, with: "invalid")] {
                XCTAssertThrowsError(try page(network) { _ in Data(bad.utf8) })
            }
            XCTAssertThrowsError(try page(network, context: first.context) { _ in Data(response.utf8) })
        }
    }

    func testHeimaSkipsOtherAssetsAndUnfinalizedTransfersAndPreservesBaseUnits() throws {
        let network = heima
        let row = """
        {"indexer":{"blockHeight":6383300,"blockTime":1734418434000,"eventIndex":5},
        "from":"\(network.account)","to":"\(network.peer)","balance":"1.7691E+22","isNativeAsset":true}
        """
        let nonNative = row.replacingOccurrences(of: "true", with: "false")
        let pending = row.replacingOccurrences(of: "true}", with: "true,\"isFinalized\":false}")
        let response = """
        {"page":1,"pageSize":100,"total":101,"items":[\(row)]}
        """
        let result = try page(heima) { request in
            let base = "https://litentry-api.statescan.io/accounts/\(network.account)/transfers"
            if request.url?.absoluteString == base + "?page=0&page_size=100" {
                return Data("""
                {"page":0,"pageSize":100,"total":101,"items":[\(nonNative),\(pending)]}
                """.utf8)
            }
            XCTAssertEqual(request.url?.absoluteString, base + "?page=1&page_size=100")
            return Data(response.utf8)
        }
        XCTAssertNil(result.context)
        XCTAssertEqual(result.transactions.count, 1)
        let tx = try XCTUnwrap(result.transactions.first)
        XCTAssertEqual(tx.amount.decimalValue, 17691)
        XCTAssertEqual(tx.timestamp, 1_734_418_434)
        XCTAssertEqual(tx.context?[Factory.hashKey], "")
        XCTAssertTrue(tx.fees.isEmpty)
        let first = response.replacingOccurrences(of: "\"page\":1", with: "\"page\":0")
        let precise = try page(heima) { _ in
            Data(first.replacingOccurrences(of: "1.7691E+22", with: "17691000000000000000001").utf8)
        }
        XCTAssertEqual(precise.transactions.first?.amount.decimalValue, Decimal(string: "17691.000000000000000001"))
        XCTAssertNotNil(precise.context)
        for invalid in ["0", "-1", "5.01", "1E+99", "1E+100", "5.1e-1", "42abc", String(repeating: "1", count: 39)] {
            XCTAssertThrowsError(try page(heima) { _ in Data(first.replacingOccurrences(of: "1.7691E+22", with: invalid).utf8) })
        }
    }

    func testNeuroWebRequiresCachedMatchingSuccessfulNativeTransfers() throws {
        let network = neuro
        let response = """
        {"cached":true,"address":"\(network.account)","transactions":[{"blockNumber":228546,"extrinsicIndex":2,
        "extrinsicHash":"invalid","status":"success","timestampMs":1657293840251,
        "transfers":[{"kind":"native","asset":"NEURO","decimals":12,"from":"\(network.peer)",
        "to":"\(network.account)","amount":"1000000000000"}]}]}
        """
        let result = try page(network) { request in
            XCTAssertEqual(request.url?.absoluteString, "https://neuroweb.ai/api/explorer/\(network.account)")
            return Data(response.utf8)
        }
        XCTAssertNil(result.context)
        let tx = try XCTUnwrap(result.transactions.first)
        XCTAssertEqual(tx.timestamp, 1_657_293_840)
        XCTAssertEqual(tx.amount.decimalValue, 1)
        XCTAssertEqual(tx.peerId, network.peer)
        XCTAssertEqual(tx.type, TransactionType.incoming.rawValue)
        XCTAssertEqual(tx.context?[Factory.hashKey], "")
        for (original, replacement) in [
            ("true", "false"), ("success", "fail"), ("native", "token"), ("NEURO", "OTHER"), ("decimals\":12", "decimals\":18"),
            ("address\":\"\(network.account)", "address\":\"\(network.peer)"), ("to\":\"\(network.account)", "to\":\"\(network.peer)")
        ] {
            XCTAssertThrowsError(try page(network) { _ in Data(response.replacingOccurrences(of: original, with: replacement).utf8) })
        }
    }
}
