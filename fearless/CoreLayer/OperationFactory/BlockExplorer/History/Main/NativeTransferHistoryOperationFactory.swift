import Foundation
import RobinHood
import SSFModels

/// Read-only fallback for the history screen. Do not register these sources for contact suggestions.
struct NativeTransferHistoryOperationFactory: HistoryOperationFactoryProtocol {
    static let hashKey = "nativeTransferHash"
    private static let cursorKey = "nativeTransferCursor"

    private struct NativeAsset {
        let prefix: UInt16
        let id, symbol: String
        let precision: UInt16
    }

    private enum Network: String {
        case acala = "fc41b9bd8ef8fe53d58c7ea67c794c7ec9a73daf05e6d54b14ff6342c99ba64c"
        case karura = "baf5aabe40646d11f0ee8abbdc64f4a4b7674925cba08e4a05ff9ebed6e2126b"
        case heima = "2fc8bb6ed7c0051bdcf4866c322ed32b6276572713607e3297ccf411b8f14aa9"
        case neuroweb = "e7e0962324a3b86c83404dbea483f25fb5dab4c224791c81b756cfc948006174"

        var native: NativeAsset {
            switch self {
            case .acala:
                return NativeAsset(
                    prefix: 10, id: "c801d6c1-3edf-41a9-9aea-da705eab249b", symbol: "ACA", precision: 12
                )
            case .karura:
                return NativeAsset(
                    prefix: 8, id: "e71b30a0-2a44-40ff-8b53-a166fadef6c5", symbol: "KAR", precision: 12
                )
            case .heima:
                return NativeAsset(
                    prefix: 31, id: "10de552c-20cb-4a86-9bf8-cf5827ca2f71", symbol: "HEI", precision: 18
                )
            case .neuroweb:
                return NativeAsset(
                    prefix: 101, id: "af5bf9f0-0009-4cf8-98ed-b988268c94f1", symbol: "NEURO", precision: 12
                )
            }
        }
    }

    private let network: Network
    private let chain: ChainModel
    private let load: (URLRequest) async throws -> Data

    init?(chainAsset: ChainAsset, load: @escaping (URLRequest) async throws -> Data = fetch) {
        let chain = chainAsset.chain
        let asset = chainAsset.asset
        guard chain.externalApi?.history == nil, !chain.isEthereumBased,
              let network = Network(rawValue: chain.chainId),
              chain.addressPrefix == network.native.prefix,
              chainAsset.isUtility, asset.isUtility, asset.type == .normal,
              asset.currencyId == nil, asset.ethereumType == nil,
              asset.id == network.native.id, asset.symbolUppercased == network.native.symbol,
              asset.precision == network.native.precision else {
            return nil
        }
        self.network = network
        self.chain = chain
        self.load = load
    }

    func fetchTransactionHistoryOperation(
        asset: AssetModel,
        chain: ChainModel,
        address: String,
        filters: [WalletTransactionHistoryFilter],
        pagination: Pagination
    ) -> CompoundOperationWrapper<AssetTransactionPageData?> {
        guard filters.isEmpty || filters.contains(where: { $0.type == .transfer && $0.selected }) else {
            return .createWithResult(AssetTransactionPageData(transactions: []))
        }
        let operation = AwaitOperation<AssetTransactionPageData?> {
            guard Self(chainAsset: ChainAsset(chain: chain, asset: asset))?.network == network,
                  validAddress(address), (1 ... 100).contains(pagination.count) else {
                throw URLError(.badURL)
            }
            var cursor = pagination.context?[Self.cursorKey]
            guard pagination.context == nil || cursor != nil else { throw URLError(.badURL) }
            // A StateScan page can contain only non-native transfers. Bound the follow-up reads.
            for _ in 0 ..< 5 {
                let page: AssetTransactionPageData
                switch network {
                case .acala, .karura:
                    page = try await polkawallet(address: address, cursor: cursor, limit: pagination.count)
                case .heima:
                    page = try await statescan(address: address, cursor: cursor, limit: pagination.count)
                case .neuroweb:
                    guard cursor == nil else { throw URLError(.badURL) }
                    page = try await neuroweb(address: address, limit: pagination.count)
                }
                guard Set(page.transactions.map(\.transactionId)).count == page.transactions.count else {
                    throw URLError(.badServerResponse)
                }
                guard page.transactions.isEmpty, let next = page.context?[Self.cursorKey] else { return page }
                cursor = next
            }
            throw URLError(.badServerResponse)
        }
        return CompoundOperationWrapper(targetOperation: operation)
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
            newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private static func fetch(_ request: URLRequest) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 30
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    private func validAddress(_ address: String) -> Bool {
        guard (47 ... 49).contains(address.utf8.count),
              let id = try? AddressFactory.accountId(from: address, chain: chain), id.count == 32 else {
            return false
        }
        return (try? AddressFactory.address(for: id, chain: chain)) == address
    }

    private func amount(_ raw: String) throws -> AmountDecimal {
        // StateScan may return integer base units as e.g. "1.7691E+22". Never round via Double.
        guard raw.utf8.count <= 45,
              raw.range(of: #"\A[0-9]+(?:\.[0-9]+)?(?:[Ee][+-]?[0-9]{1,2})?\z"#, options: .regularExpression) != nil,
              raw.prefix(while: { $0 != "e" && $0 != "E" }).filter({ $0 != "." }).count <= 38,
              var units = Decimal(string: raw, locale: Locale(identifier: "en_US_POSIX")),
              units > 0, units < Decimal(sign: .plus, exponent: 38, significand: 1) else {
            throw URLError(.cannotParseResponse)
        }
        var integer = Decimal()
        NSDecimalRound(&integer, &units, 0, .down)
        guard integer == units else { throw URLError(.cannotParseResponse) }
        let scale = Decimal(sign: .plus, exponent: Int(network.native.precision), significand: 1)
        return AmountDecimal(value: units / scale)
    }

    private struct Event {
        let sender, recipient, amount: String
        let block: UInt64
        let index: String
        let timestamp: Int64
        let hash: String?
    }

    private func transaction(address: String, event: Event) throws -> AssetTransactionData? {
        let incoming = event.recipient == address
        let peer = incoming ? event.sender : event.recipient
        guard incoming || event.sender == address, validAddress(peer),
              (1 ... 4_102_444_800).contains(event.timestamp) else {
            throw URLError(.cannotParseResponse)
        }
        guard peer != address else { return nil }
        let validHash = event.hash.flatMap { value in
            value.range(of: #"\A0x[0-9a-fA-F]{64}\z"#, options: .regularExpression) == nil ? nil : value
        }
        // Multiple events may share one extrinsic. Keep the row identity separate from the optional explorer hash.
        return AssetTransactionData(
            transactionId: "\(chain.chainId):\(event.block)-\(event.index)",
            status: .commited, assetId: network.native.id,
            peerId: peer, peerFirstName: nil, peerLastName: nil, peerName: peer, details: "",
            amount: try amount(event.amount), fees: [], timestamp: event.timestamp,
            type: (incoming ? TransactionType.incoming : .outgoing).rawValue, reason: nil,
            context: [Self.hashKey: validHash ?? ""]
        )
    }
}

private extension NativeTransferHistoryOperationFactory {
    func polkawallet(address: String, cursor: String?, limit: Int) async throws -> AssetTransactionPageData {
        let path = network == .acala ? "acala-history-subql" : "karura-history-subql"
        guard let url = URL(string: "https://api.polkawallet.io/\(path)") else { throw URLError(.badURL) }
        let query = """
        query($token:String!, $address:String!, $after:Cursor, $limit:Int!) {
          _metadata { genesisHash }
          transfers(first:$limit, after:$after, orderBy:[BLOCK_NUMBER_DESC,EVENT_INDEX_DESC],
            filter:{tokenId:{equalTo:$token}, or:[{fromId:{equalTo:$address}}, {toId:{equalTo:$address}}]}) {
            pageInfo { endCursor hasNextPage }
            nodes { fromId toId tokenId amount blockNumber extrinsic timestamp eventIndex }
          }
        }
        """
        var variables: [String: Any] = ["token": network.native.symbol, "address": address, "limit": limit]
        variables["after"] = cursor
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let response = try JSONDecoder().decode(GraphQLResponse<PolkawalletResponse>.self, from: await load(request))
        guard case let .data(body) = response, body.metadata.genesisHash == "0x" + network.rawValue,
              body.transfers.nodes.count <= limit else { throw URLError(.badServerResponse) }

        let formatter = ISO8601DateFormatter()
        let transactions = try body.transfers.nodes.compactMap { row -> AssetTransactionData? in
            guard row.tokenId == network.native.symbol, let block = UInt64(row.blockNumber),
                  let date = formatter.date(from: row.timestamp + "Z") else { throw URLError(.cannotParseResponse) }
            let event = Event(
                sender: row.fromId, recipient: row.toId, amount: row.amount, block: block,
                index: String(row.eventIndex), timestamp: Int64(date.timeIntervalSince1970), hash: row.extrinsic
            )
            return try transaction(address: address, event: event)
        }
        let info = body.transfers.pageInfo
        var context: PaginationContext?
        if info.hasNextPage {
            guard let next = info.endCursor, next != cursor, (1 ... 1024).contains(next.utf8.count) else {
                throw URLError(.badServerResponse)
            }
            context = [Self.cursorKey: next]
        }
        return AssetTransactionPageData(transactions: transactions, context: context)
    }

    func statescan(address: String, cursor: String?, limit: Int) async throws -> AssetTransactionPageData {
        let base = "https://litentry-api.statescan.io/accounts/\(address)/transfers"
        guard let page = Int(cursor ?? "0"), (0 ... 1_000_000).contains(page),
              let url = URL(string: "\(base)?page=\(page)&page_size=\(limit)") else {
            throw URLError(.badURL)
        }
        let response = try JSONDecoder().decode(StatescanResponse.self, from: await load(URLRequest(url: url)))
        guard response.page == page, response.pageSize == limit, response.items.count <= limit,
              response.total >= response.items.count else { throw URLError(.badServerResponse) }
        let transactions = try response.items.compactMap { item -> AssetTransactionData? in
            guard item.isNativeAsset, item.isFinalized != false else { return nil }
            let event = Event(
                sender: item.from, recipient: item.recipient, amount: item.balance, block: item.indexer.blockHeight,
                index: String(item.indexer.eventIndex), timestamp: item.indexer.blockTime / 1000, hash: nil
            )
            return try transaction(address: address, event: event)
        }
        let context = (page + 1) * limit < response.total ? [Self.cursorKey: String(page + 1)] : nil
        return AssetTransactionPageData(transactions: transactions, context: context)
    }

    // The explorer exposes a cached recent snapshot only. A cache miss cannot prove an empty history.
    func neuroweb(address: String, limit: Int) async throws -> AssetTransactionPageData {
        guard let url = URL(string: "https://neuroweb.ai/api/explorer/\(address)") else { throw URLError(.badURL) }
        let response = try JSONDecoder().decode(NeuroWebResponse.self, from: await load(URLRequest(url: url)))
        guard response.cached, response.address == address else { throw URLError(.badServerResponse) }
        var rows: [AssetTransactionData] = []
        for entry in response.transactions where entry.status == "success" {
            for (index, transfer) in entry.transfers.enumerated() {
                guard transfer.kind == "native", transfer.asset == network.native.symbol,
                      transfer.decimals == Int(network.native.precision), let from = transfer.from,
                      let recipient = transfer.recipient, recipient == address || from == address,
                      let amount = transfer.amount else { continue }
                let event = Event(
                    sender: from, recipient: recipient, amount: amount, block: entry.blockNumber,
                    index: "\(entry.extrinsicIndex)-\(index)", timestamp: entry.timestampMs / 1000,
                    hash: entry.extrinsicHash
                )
                if let row = try transaction(address: address, event: event) {
                    rows.append(row)
                }
            }
        }
        guard !rows.isEmpty else { throw URLError(.badServerResponse) }
        return AssetTransactionPageData(transactions: Array(rows.prefix(limit)))
    }
}

private struct PolkawalletResponse: Decodable {
    enum CodingKeys: String, CodingKey {
        case metadata = "_metadata"
        case transfers
    }

    struct Metadata: Decodable { let genesisHash: String }
    struct PageInfo: Decodable {
        let endCursor: String?
        let hasNextPage: Bool
    }

    struct Transfer: Decodable {
        let fromId, toId, tokenId, amount, blockNumber, timestamp: String
        let eventIndex: UInt32
        let extrinsic: String?
    }

    struct Transfers: Decodable {
        let nodes: [Transfer]
        let pageInfo: PageInfo
    }

    let metadata: Metadata
    let transfers: Transfers
}

private struct StatescanResponse: Decodable {
    struct Indexer: Decodable {
        let blockHeight: UInt64
        let blockTime: Int64
        let eventIndex: UInt32
    }

    let items: [StatescanTransfer]
    let page, pageSize, total: Int
}

private struct StatescanTransfer: Decodable {
    enum CodingKeys: String, CodingKey {
        case recipient = "to"
        case from, indexer, balance, isNativeAsset, isFinalized
    }

    let indexer: StatescanResponse.Indexer
    let from, recipient, balance: String
    let isNativeAsset: Bool
    let isFinalized: Bool?
}

private struct NeuroWebResponse: Decodable {
    struct Transaction: Decodable {
        let blockNumber: UInt64
        let extrinsicIndex: UInt32
        let extrinsicHash: String?
        let status: String
        let timestampMs: Int64
        let transfers: [NeuroWebTransfer]
    }

    let cached: Bool
    let address: String
    let transactions: [Transaction]
}

private struct NeuroWebTransfer: Decodable {
    enum CodingKeys: String, CodingKey {
        case recipient = "to"
        case kind, asset, from, amount, decimals
    }

    let kind: String
    let asset, from, recipient, amount: String?
    let decimals: Int?
}
