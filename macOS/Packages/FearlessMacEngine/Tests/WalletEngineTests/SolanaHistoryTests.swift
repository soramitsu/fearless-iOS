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
                if let before { XCTAssertEqual(before, signatures[0]) }
                result = (before == nil ? signatures : [signatures[1]]).map { ["signature": $0] }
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
