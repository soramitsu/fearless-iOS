import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class SolanaHistoryTests: XCTestCase {
    private let address = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
    private let recipient = "4wBqpZM9xaSheZzJSMawUKKwhdpChKbZ5eu5ky4Vigw"
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func services(live: Bool = false) -> WalletServices {
        let configuration = URLSessionConfiguration.ephemeral
        if !live { configuration.protocolClasses = [EngineStubURLProtocol.self] }
        return WalletEngineFactory.makeLiveServices(configuration: .init(
            storageDirectory: directory, keychainService: directory.lastPathComponent, urlSession: URLSession(configuration: configuration)
        ))
    }

    private func transaction(_ signature: String, amount: UInt64, failed: Bool = false) -> [String: Any] {
        let details: [String: Any] = ["source": address, "destination": recipient, "lamports": amount]
        let instruction: [String: Any] = ["programId": "11111111111111111111111111111111", "parsed": ["type": "transfer", "info": details]]
        let keys = [address, recipient, "11111111111111111111111111111111"].map { ["pubkey": $0] }
        let message: [String: Any] = ["accountKeys": keys, "instructions": [instruction]]
        let error: Any = failed ? "AccountInUse" as Any : NSNull()
        return [
            "version": 1, "blockTime": 1_795_926_447,
            "transaction": ["signatures": [signature], "message": message] as [String: Any],
            "meta": ["preBalances": [UInt64.max, 0, 1], "postBalances": [UInt64.max - 5_000 - amount, amount, 1],
                     "fee": 5_000, "err": error] as [String: Any]
        ]
    }

    func testSplitPaymentFromNonAssociatedAccountsAppearsOnceForEachOwner() async throws {
        typealias Row = [String: Any]
        let assets = await Catalog().assets()
        let asset = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" }?.id)
        let payment = try SolanaTokenPayment(asset: asset, sender: address, recipient: recipient)
        let sources = [7, 8].map { SolanaWire.base58(Data(repeating: UInt8($0), count: 32)) }
        let signature = SolanaWire.base58(Data(repeating: 3, count: 64))
        let keys = [address] + sources + [payment.destination]
        let accounts: [Row] = keys.map { ["pubkey": $0, "signer": $0 == address] }
        func amount(_ units: String) -> Row { ["amount": units, "decimals": 6] }
        func balance(_ index: Int, _ units: String) -> Row {
            [
                "accountIndex": index, "owner": index == 3 ? recipient : address, "uiTokenAmount": amount(units),
                "mint": payment.mint, "programId": SolanaPrograms.token
            ]
        }
        func transfer(_ index: Int, _ units: String) -> Row {
            let fields: Row = [
                "authority": address, "source": keys[index], "destination": payment.destination,
                "mint": payment.mint, "tokenAmount": amount(units)
            ]
            return ["programId": SolanaPrograms.token, "parsed": ["type": "transferChecked", "info": fields] as Row]
        }
        let message: Row = ["accountKeys": accounts, "instructions": [transfer(1, "50"), transfer(2, "30")]]
        let transaction: Row = ["message": message, "signatures": [signature]]
        func row(_ wallet: String, credit: String) throws -> HistoryRow {
            let meta: Row = [
                "innerInstructions": [Row](),
                "preBalances": [10000, 0, 0, 0], "postBalances": [5000, 0, 0, 0], "err": NSNull(), "fee": 5000,
                "preTokenBalances": [balance(1, "50"), balance(2, "40"), balance(3, "0")],
                "postTokenBalances": [balance(1, "0"), balance(2, "10"), balance(3, credit)]
            ]
            return try NetworkServices.solanaHistoryRow(
                ["transaction": transaction, "meta": meta, "blockTime": 1_795_926_447],
                signature: signature, address: wallet, wallet: WalletID(), chain: Catalog.chain(.solanaMainnet),
                tokenAccount: wallet == recipient ? payment.destination : nil
            )
        }
        for viewer in [address, recipient] {
            let item = try XCTUnwrap(row(viewer, credit: "80").item)
            XCTAssertEqual(item.assetID, asset)
            XCTAssertEqual(item.amount.units, "80")
            XCTAssertEqual(item.direction, viewer == recipient ? .incoming : .outgoing)
            XCTAssertEqual(item.fee?.units, viewer == address ? "5000" : nil)
        }
        XCTAssertNil(try row(recipient, credit: "79").item)
    }

    func testSecondaryCreditIsVisibleOnlyInItsVerifiedFeed() async throws {
        typealias Row = [String: Any]
        let assets = await Catalog().assets()
        let asset = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" }?.id)
        let payment = try SolanaTokenPayment(asset: asset, sender: address, recipient: recipient)
        let secondary = SolanaWire.base58(Data(repeating: 27, count: 32))
        let keys = [address, payment.source, secondary, payment.destination]
        let accounts: [Row] = keys.map { ["pubkey": $0, "signer": $0 == address] }
        let signature = SolanaWire.base58(Data(repeating: 7, count: 64))
        func amount(_ value: String) -> Row { ["amount": value, "decimals": 6] }
        func balance(_ index: Int, _ units: String) -> Row {
            ["accountIndex": index, "owner": index == 2 ? recipient : address, "uiTokenAmount": amount(units),
             "mint": payment.mint, "programId": SolanaPrograms.token]
        }
        let details: Row = ["authority": address, "source": payment.source, "destination": secondary,
                            "mint": payment.mint, "tokenAmount": amount("60")]
        let transfer: Row = ["programId": SolanaPrograms.token, "parsed": ["type": "transferChecked", "info": details] as Row]
        let message: Row = ["accountKeys": accounts, "instructions": [transfer]]
        let transaction: Row = ["message": message, "signatures": [signature]]
        let meta: Row = [
            "innerInstructions": [Row](), "preBalances": [10000, 0, 0, 0], "postBalances": [5000, 0, 0, 0],
            "err": NSNull(), "fee": 5000,
            "preTokenBalances": [balance(1, "65"), balance(2, "15")],
            "postTokenBalances": [balance(1, "5"), balance(2, "75")]
        ]
        let record: Row = ["transaction": transaction, "meta": meta, "blockTime": 1_795_926_447]
        for feed in [secondary, payment.destination] {
            let row = try NetworkServices.solanaHistoryRow(
                record, signature: signature, address: recipient,
                wallet: WalletID(), chain: Catalog.chain(.solanaMainnet), tokenAccount: feed
            )
            XCTAssertEqual(row.item?.amount.units, feed == secondary ? "60" : nil)
        }
    }

    func testTokenPaymentKeepsNetworkFeeInSOLAndExcludesAccountRent() async throws {
        let assets = await Catalog().assets()
        let asset = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" }?.id)
        let payment = try SolanaTokenPayment(asset: asset, sender: address, recipient: recipient)
        let signature = SolanaWire.base58(Data(repeating: 1, count: 64))
        let keys = [address, payment.source, payment.destination, payment.mint, recipient].map { ["pubkey": $0] }
        let deposit: [String: Any] = ["account": payment.destination, "wallet": recipient, "mint": payment.mint]
        let checked: [String: Any] = ["source": payment.source, "destination": payment.destination, "authority": address,
                                     "mint": payment.mint, "tokenAmount": ["amount": "9500000", "decimals": 6] as [String: Any]]
        let create: [String: Any] = ["programId": SolanaPrograms.associated, "parsed": ["type": "createIdempotent", "info": deposit] as [String: Any]]
        let transfer: [String: Any] = ["programId": SolanaPrograms.token, "parsed": ["type": "transferChecked", "info": checked] as [String: Any]]
        let message: [String: Any] = ["accountKeys": keys, "instructions": [create, transfer]]
        let tx: [String: Any] = ["message": message, "signatures": [signature]]
        let meta: [String: Any] = ["preBalances": [3_000_000, 0, 0, 0, 0], "postBalances": [955_720, 0, 2_039_280, 0, 0],
                                   "fee": 5000, "err": NSNull()]
        let body: [String: Any] = ["blockTime": 1_795_926_447, "meta": meta, "transaction": tx]
        for viewer in [address, recipient] {
            let row = try NetworkServices.solanaHistoryRow(body, signature: signature, address: viewer,
                                                         wallet: WalletID(), chain: Catalog.chain(.solanaMainnet))
            let item = try XCTUnwrap(row.item)
            XCTAssertEqual(item.assetID, asset)
            XCTAssertEqual(item.amount.plainString, "9.5")
            XCTAssertEqual(item.fee?.units, viewer == address ? "5000" : nil)
            XCTAssertEqual(item.counterparty, viewer == address ? recipient : address)
        }
    }

    func testIncomingToExistingTokenAccountAndWalletOverlapAcrossPages() async throws {
        let assets = await Catalog().assets()
        let asset = try XCTUnwrap(assets.first { $0.chainID == .solanaMainnet && $0.symbol == "USDC" }?.id)
        let payment = try SolanaTokenPayment(asset: asset, sender: recipient, recipient: address)
        let signatures = (1...3).map { SolanaWire.base58(Data(repeating: UInt8($0), count: 64)) }
        let checked: [String: Any] = [
            "source": payment.source, "destination": payment.destination, "authority": recipient,
            "mint": payment.mint, "tokenAmount": ["amount": "1500000", "decimals": 6] as [String: Any]
        ]
        let ix: [String: Any] = ["programId": SolanaPrograms.token,
                                 "parsed": ["type": "transferChecked", "info": checked] as [String: Any]]
        let compute: [String: Any] = ["programId": SolanaPrograms.compute]
        let post: [String: Any] = ["accountIndex": 2, "owner": address, "mint": payment.mint, "programId": SolanaPrograms.token]
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            let params = try XCTUnwrap(body["params"] as? [Any])
            let result: Any
            switch body["method"] as? String {
            case "getGenesisHash": result = NetworkServices.solanaMainnetGenesis
            case "getSignaturesForAddress":
                let key = try XCTUnwrap(params.first as? String)
                let options = try XCTUnwrap(params.last as? [String: Any])
                let before = options["before"] as? String
                let count = try XCTUnwrap(options["limit"] as? Int)
                XCTAssertTrue([self.address, payment.destination].contains(key))
                let positions = key == self.address ? [0, 2] : [0, 1]
                let offset = try before.map { try XCTUnwrap(positions.map { signatures[$0] }.firstIndex(of: $0)) + 1 } ?? 0
                result = positions.dropFirst(offset).prefix(count).map {
                    ["signature": signatures[$0], "slot": 10 - $0] as [String: Any]
                }
            case "getTransaction":
                let hash = try XCTUnwrap(params.first as? String)
                if hash == signatures[2] {
                    result = self.transaction(hash, amount: 9000)
                    break
                }
                let keys = ([self.recipient, payment.source, payment.destination, payment.mint] +
                            (hash == signatures[0] ? [self.address] : [])).map { ["pubkey": $0] }
                let message: [String: Any] = ["accountKeys": keys, "instructions": [compute, ix]]
                let tx: [String: Any] = ["message": message, "signatures": [hash]]
                let zeros = Array(repeating: 0, count: keys.count)
                let meta: [String: Any] = ["preBalances": zeros, "postBalances": zeros, "fee": 5000,
                                           "err": NSNull(), "postTokenBalances": [post]]
                result = ["blockTime": 1_795_926_450, "meta": meta, "transaction": tx] as [String: Any]
            default: throw WalletError.network("Unexpected RPC.")
            }
            return ["jsonrpc": "2.0", "id": 1, "result": result]
        }
        let app = services()
        let wallet = try await app.wallets.addWallet(name: "Public SOL", source: .watchOnly(
            substrateAddress: nil, evmAddress: nil, solanaAddress: address
        ))
        for filter in [[asset], [asset, .native(.solanaMainnet)]] {
            var cursor: ActivityCursor?
            var hashes: [String] = []
            repeat {
                let page = try await app.activity.activity(of: wallet.id, assets: filter, before: cursor, limit: 1)
                XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
                if page.items.isEmpty {
                    // The last signature in the owner feed is an unrelated SOL transfer.
                    XCTAssertEqual(filter, [asset])
                    XCTAssertEqual(hashes, Array(signatures.prefix(2)))
                    XCTAssertNil(page.nextCursor)
                    cursor = page.nextCursor
                    break
                }
                XCTAssertEqual(page.items.count, 1)
                let item = try XCTUnwrap(page.items.first)
                hashes.append(try XCTUnwrap(item.hash))
                if hashes.count <= 2 {
                    XCTAssertEqual(item.assetID, asset)
                    XCTAssertEqual(item.direction, .incoming)
                    XCTAssertEqual(item.amount.units, "1500000")
                    XCTAssertEqual(item.counterparty, recipient)
                    XCTAssertNil(item.fee)
                }
                cursor = page.nextCursor
            } while cursor != nil && hashes.count < 4
            XCTAssertNil(cursor)
            XCTAssertEqual(hashes, Array(signatures.prefix(filter.count + 1)))
        }
    }

    func testActivityPagesUseExactSignaturesAndLamports() async throws {
        let signatures = [1, 2].map { SolanaWire.base58(Data(repeating: UInt8($0), count: 64)) }
        let amount = UInt64(9_007_199_254_740_993)
        EngineStubURLProtocol.install { request in
            let body = try EngineStubURLProtocol.body(request)
            let params = try XCTUnwrap(body["params"] as? [Any])
            let result: Any
            switch body["method"] as? String {
            case "getGenesisHash": result = NetworkServices.solanaMainnetGenesis
            case "getSignaturesForAddress":
                XCTAssertEqual(params.first as? String, self.address)
                let options = try XCTUnwrap(params.last as? [String: Any])
                let before = options["before"] as? String
                if let before { XCTAssertEqual(before, signatures[1]) }
                result = (before == nil ? signatures : []).enumerated().map {
                    ["signature": $0.element, "slot": 10 - $0.offset] as [String: Any]
                }
            case "getTransaction":
                let options = try XCTUnwrap(params.last as? [String: Any])
                XCTAssertEqual(options["maxSupportedTransactionVersion"] as? Int, 1)
                let signature = try XCTUnwrap(params.first as? String)
                result = self.transaction(signature, amount: amount, failed: signature == signatures[1])
            default: throw WalletError.network("Unexpected RPC.")
            }
            return ["jsonrpc": "2.0", "id": 1, "result": result]
        }
        let app = services()
        let wallet = try await app.wallets.addWallet(name: "Public SOL", source: .watchOnly(substrateAddress: nil, evmAddress: nil, solanaAddress: address))
        let asset = AssetID.native(.solanaMainnet)
        let first = try await app.activity.activity(of: wallet.id, assets: [asset], before: nil, limit: 1)
        XCTAssertTrue(first.unavailable.isEmpty)
        let sent = try XCTUnwrap(first.items.first)
        XCTAssertEqual(sent.amount.units, String(amount))
        XCTAssertEqual(sent.fee?.units, "5000")
        XCTAssertEqual(sent.counterparty, recipient)
        XCTAssertEqual(sent.hash, signatures[0])
        XCTAssertEqual(sent.status, .success)
        let second = try await app.activity.activity(of: wallet.id, assets: [asset], before: XCTUnwrap(first.nextCursor), limit: 1)
        XCTAssertEqual(second.items.map(\.hash), [signatures[1]])
        XCTAssertEqual(second.items.first?.status, .failed)
        XCTAssertNil(second.nextCursor)
    }

    func testLamportsRejectMalformedNumbersAndUnrelatedHistory() throws {
        for value: Any in [true, -1, 1.5, "100", NSNull()] { XCTAssertThrowsError(try NetworkServices.solanaInteger(value)) }
        let signature = SolanaWire.base58(Data(repeating: 2, count: 64))
        let tx = transaction(signature, amount: 200)
        let chain = try Catalog.chain(.solanaMainnet)
        XCTAssertThrowsError(try NetworkServices.solanaHistoryRow(tx, signature: "another", address: address, wallet: WalletID(), chain: chain))
        XCTAssertThrowsError(try NetworkServices.solanaHistoryRow(tx, signature: signature, address: "another", wallet: WalletID(), chain: chain))
    }

    func testLiveMainnetPublicAccountReadsAndFeeQuote() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_SOLANA"] == "1")
        let app = services(live: true)
        let wallet = try await app.wallets.addWallet(name: "Read-only fixture", source: .watchOnly(substrateAddress: nil, evmAddress: nil, solanaAddress: address))
        let asset = AssetID.native(.solanaMainnet)
        let read = await app.balances.balances(of: wallet.id, assets: [asset])
        let balance = try XCTUnwrap(read[asset]).get()
        XCTAssertEqual(balance.total.decimals, 9)
        let history = try await app.activity.activity(of: wallet.id, assets: [asset], before: nil, limit: 1)
        XCTAssertTrue(history.unavailable.isEmpty, String(describing: history.unavailable))
        XCTAssertNotNil(history.nextCursor)
        let request = TransferRequest(walletID: wallet.id, assetID: asset, recipient: recipient,
                                      amount: try XCTUnwrap(TokenAmount(units: "1000000", decimals: 9)), keepAlive: false)
        let preparation = await app.transfers.prepare(request)
        XCTAssertNotNil(preparation.fee, String(describing: preparation.issues))
        XCTAssertFalse(preparation.canSubmit)
    }
}
