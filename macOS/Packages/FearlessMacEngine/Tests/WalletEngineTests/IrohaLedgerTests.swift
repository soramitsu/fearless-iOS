import Foundation
@testable import WalletCore
import CryptoKit
import SSFUtils
import XCTest
@testable import WalletEngine

final class IrohaLedgerTests: XCTestCase {
    private let mainnet = "sorauﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y"
    private let testnet = "testQﾌｹﾛ3ﾁwMﾘJPTﾉyk5ﾗDﾅｴxｳW9RﾐdEDjZyﾇ3ｼﾘﾂLfbﾘijｺcxyヱr8Sc8ﾖnjujf4KGWM1"
    private let retiredTestnet = "testuﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y"
    private let minamotoXor = "6QkzMtaz7jvBUWnMcuqmR59X4JU2"
    private let tairaXor = "6TEAJqbb8oEPmLncoNiMRbLEK6tw"

    private static let publicRoute = [
        "Content-Type": "application/json; charset=utf-8", "X-Iroha-Route-Lane-Id": "0",
        "X-Iroha-Route-Dataspace-Id": "0", "X-Iroha-Routed-By": "local"
    ]

    private static func routed(_ body: Any) -> EngineStubURLProtocol.Response {
        .init(status: 200, body: body, headers: publicRoute)
    }

    func testAccountPagesRejectIncompleteProofAndUnconfirmedHistory() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .taira, session: URLSession(configuration: config))
        let address = testnet, xor = tairaXor
        let fanout = [
            "Content-Type": "application/json", "X-Iroha-Fanout-Routes-Attempted": "2",
            "X-Iroha-Fanout-Routes-Succeeded": "2", "X-Iroha-Fanout-Routes-Failed": "0",
            "X-Iroha-Fanout-Routes-Denied": "0", "X-Iroha-Fanout-Routes-Unavailable": "0",
            "X-Iroha-Fanout-Routes-Not-Found": "0"
        ]
        func install(_ headers: [String: String], result: Bool? = true) {
            EngineStubURLProtocol.install { request in
                switch request.url?.lastPathComponent {
                case "capabilities":
                    return ["network_id": NativeXorTransfer.Ledger.taira.genesis, "network_prefix": 369] as [String: Any]
                case xor: return ["id": xor, "alias": "xor#universal", "spec": ["scale": 9]] as [String: Any]
                case "assets":
                    return EngineStubURLProtocol.Response(status: 200, body: ["items": [], "next_cursor": NSNull()], headers: headers)
                case "history":
                    var row: [String: Any] = ["id": "test", "account_id": address, "timestamp_ms": 1700000000123,
                        "asset_definition_id": xor, "type": "TRANSFER", "status": "SUCCESS", "direction": "self", "amount": "1"]
                    if let result { row["result_ok"] = result }
                    return EngineStubURLProtocol.Response(status: 200, body: ["items": [row], "next_cursor": NSNull()], headers: headers)
                default: throw WalletError.unsupportedChain
                }
            }
        }
        for headers in [Self.publicRoute, fanout] {
            install(headers)
            _ = try await ledger.funds(address: address)
            let batch = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 1)
            XCTAssertEqual(batch.rows.count, 1)
            XCTAssertFalse(batch.hasMore)
            var partial = headers
            partial["Content-Range"] = "bytes 0-99/200"
            install(partial)
            do {
                _ = try await ledger.funds(address: address)
                XCTFail("Accepted a ranged response with HTTP 200")
            } catch {}
            for key in headers.keys {
                var partial = headers
                partial.removeValue(forKey: key)
                install(partial)
                do {
                    _ = try await ledger.funds(address: address)
                    XCTFail("Accepted incomplete headers without " + key)
                } catch {}
            }
        }
        install(fanout.merging(["X-Iroha-Fanout-Routes-Succeeded": "1"]) { _, new in new })
        do {
            _ = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 1)
            XCTFail("Accepted partial history")
        } catch {}
        for result: Bool? in [nil, false] {
            install(Self.publicRoute, result: result)
            do {
                _ = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 1)
                XCTFail("Accepted ambiguous result")
            } catch {}
        }
    }

    func testTransferWireAndApprovalOnBothLedgers() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = WalletEngineFactory.makeLiveServices(configuration: .init(
            storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: .shared
        ))
        let password = "Fixture-Only-Wallet-Password"
        try await app.vault.initialize(password: password)
        let wallet = try await app.wallets.addWallet(name: "Local transfer", source: .mnemonic(
            words: Array(repeating: "abandon", count: 11) + ["about"], options: .standard
        ))
        let signer = try XCTUnwrap(app.irohaConnect)
        let second = try IrohaConnectNetwork.minamoto.accountID(address: "sorauﾛ1Pn4Z3ﾁeｸZzXmﾆWdhﾌyｾﾓTﾐTﾆaUﾚSﾙ1ｶﾛｹCｷe8ｳﾋ154C93").suffix(32)
        let key = try IrohaConnectNetwork.minamoto.accountID(address: mainnet).suffix(32)
        for network in IrohaConnectNetwork.allCases {
            let from = network == .taira ? testnet : mainnet
            let to = try network.accountAddress(publicKey: second)
            // The web wallet writes the same transactions: tests/unit/iroha-native-transfer-parity.spec.ts.
            let fixed = try ReviewedXorPayment(network: network, publicKey: key, from: from, recipient: to, amount: "0.5", fee: .transfer,
                                               now: Date(timeIntervalSince1970: 1797033600))
            XCTAssertEqual(fixed.payment.transactionHash, network == .taira ? "b30ef0d29b10d8e0090e882a498f1fd07b808ce3edd19a4022c4289b74652efb" : "da852fde6ccab6a8b39c4afade04d37d71df4e6038bb8d43964aa0bf3a1dbf93")
            XCTAssertThrowsError(try fixed.payment.finalize(signature: Data(repeating: 0, count: 64), now: fixed.payment.created))
            if network == .taira {
                let first = try ReviewedXorPayment(network: network, publicKey: key, from: from, recipient: to, amount: "0.5",
                                                   fee: .transferAndKey, now: Date(timeIntervalSince1970: 1797033600))
                XCTAssertEqual(first.payment.transactionHash, "89c14c01804c189e687e0246a57eba4562bacd9ee639689fce4fcbbae4d44103")
            }
            XCTAssertThrowsError(try ReviewedXorPayment(network: network, publicKey: key, from: from, recipient: from, amount: "1", fee: .transfer, now: Date()))
            XCTAssertThrowsError(try ReviewedXorPayment(network: network, publicKey: second, from: from, recipient: to, amount: "1", fee: .transfer, now: Date()))
            let earlier = try IrohaAddressCodec.encode(publicKeyHex: second.map { String(format: "%02x", $0) }.joined(),
                                                       chainDiscriminant: network.addressPrefix, dataModel: network == .taira ? .keyed : .committed)
            XCTAssertThrowsError(try ReviewedXorPayment(network: network, publicKey: key, from: from, recipient: earlier, amount: "1", fee: .transfer, now: Date()))
            XCTAssertThrowsError(try ReviewedXorPayment(network: network, publicKey: key, from: from, recipient: to, amount: "0.0000000001", fee: .transfer, now: Date()))
            let current = try ReviewedXorPayment(network: network, publicKey: key, from: from, recipient: to, amount: "0.5", fee: .transfer, now: Date())
            let signed = try await current.authorize(wallet: wallet.id, signer: signer, approval: .password(password))
            XCTAssertEqual(signed.first, 1)
            XCTAssertNotNil(signed.range(of: current.payment.payload))
            // Data model 5 adds the signer's key after the payload; its address does not hold the key.
            let witness = Data([0, 0, 0, 0, 4, 0, 0, 0, 0, 40, 32, 0, 0, 0, 0, 0, 0, 0]) + key
            XCTAssertEqual(signed.suffix(52) == Data([0, 50]) + witness, network == .taira)
            XCTAssertThrowsError(try current.payment.finalize(signature: Data(), now: current.payment.created + 60_000))
        }
    }

    /// One opt-in payment from a disposable, freshly funded Taira wallet.
    /// The runner supplies the throwaway phrase through an anonymous pipe.
    func testDisposableTairaPayment() async throws {
        guard ProcessInfo.processInfo.environment["FEARLESS_DISPOSABLE_TAIRA"] == "1" else {
            throw XCTSkip("Requires an explicitly authorized Taira faucet run.")
        }
        struct Fixture: Decodable { let words: [String]; let from, to: String }
        let input = try JSONDecoder().decode(Fixture.self, from: FileHandle.standardInput.readDataToEndOfFile())
        let network = IrohaConnectNetwork.taira
        guard input.words.count == 24, network.accepts(address: input.from), network.accepts(address: input.to),
              input.from != input.to else { return XCTFail("Expected distinct disposable testnet wallets.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = WalletEngineFactory.makeLiveServices(configuration: .init(
            storageDirectory: folder, keychainService: folder.lastPathComponent,
            urlSession: URLSession(configuration: .ephemeral)
        ))
        let password = UUID().uuidString
        try await app.vault.initialize(password: password)
        do {
            let wallet = try await app.wallets.addWallet(name: "Disposable Taira test", source: .mnemonic(words: input.words, options: .standard))
            let sender = try await app.wallets.address(of: wallet.id, on: network.chainID)
            guard sender == input.from else { throw WalletError.network("Test wallet mismatch.") }
            let request = TransferRequest(walletID: wallet.id, assetID: .native(network.chainID), recipient: input.to,
                                          amount: try XCTUnwrap(TokenAmount(units: "500000000", decimals: 9)))
            let quote = await app.transfers.prepare(request)
            guard quote.canSubmit, quote.fee?.amount.units == "17150000", quote.maxSendable?.units == "24999982850000" else {
                throw WalletError.network("Unexpected faucet balance or fee. " + String(describing: quote.issues))
            }
            var finalized = false
            for try await stage in try await app.transfers.submit(request, approval: .password(password)) {
                switch stage {
                case let .broadcast(hash, _): print("Taira payment hash " + hash)
                case .finalized: finalized = true
                case let .failed(reason), let .outcomeUnknown(reason): XCTFail(reason)
                default: break
                }
            }
            XCTAssertTrue(finalized)
        } catch {
            try? await app.vault.eraseAllData()
            throw error
        }
        try await app.vault.eraseAllData()
    }

    func testSubmissionRequiresMatchingExternalReceiptAndValidLocalHash() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .taira, session: URLSession(configuration: configuration))
        let hash = String(repeating: "ab", count: 32)
        let other = String(repeating: "cd", count: 32)
        XCTAssertFalse(NativeXorTransfer.isTransactionHash(String(repeating: "a", count: 64)))
        XCTAssertFalse(NativeXorTransfer.isTransactionHash("invalid"))
        for fields in [
            ["entrypoint_hash": hash], ["signed_transaction_hash": hash],
            ["signed_transaction_hash": hash, "entrypoint_hash": other],
            ["signed_transaction_hash": hash, "entrypoint_hash": hash, "tx_hash": other]
        ] {
            EngineStubURLProtocol.install { _ in ["payload": fields] }
            do {
                try await ledger.submit(Data([1]), hash: hash)
                XCTFail("Incomplete or conflicting submission identity")
            } catch WalletError.network {}
        }
    }

    func testFirstTairaPaymentPaysForTheKeyItWrites() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let path = "/v1/accounts/" + testnet
        for (answer, limit, units) in [("recorded", "0.01", UInt64(10_000_000)), ("absent", "0.01715", 17_150_000), (nil, "0.01715", 17_150_000)] {
            EngineStubURLProtocol.install { request in
                XCTAssertEqual(request.url?.path, path)
                guard let answer else {
                    return EngineStubURLProtocol.Response(status: 404, body: ["code": "not_found"], headers: Self.publicRoute)
                }
                return ["controller": ["status": answer]] as [String: Any]
            }
            let fee = try await IrohaLedger(deployment: .taira, session: session).paymentFee(from: testnet)
            XCTAssertEqual(fee.limit, limit)
            XCTAssertEqual(fee.units, units)
        }
        EngineStubURLProtocol.install { _ in EngineStubURLProtocol.Response(status: 503, body: [:], headers: Self.publicRoute) }
        do {
            _ = try await IrohaLedger(deployment: .taira, session: session).paymentFee(from: testnet)
            XCTFail("Guessed the fee without an answer")
        } catch {}
        // An address of data model 4 holds the key, so there is nothing to ask or to write.
        EngineStubURLProtocol.install { _ in throw WalletError.unsupportedChain }
        let nexus = try await IrohaLedger(deployment: .minamoto, session: session).paymentFee(from: mainnet)
        XCTAssertEqual(nexus.limit, "0.01")
    }

    func testVerifiedXorFeeAndSettlementMustMatchTheReviewedDeployment() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .taira, session: URLSession(configuration: configuration))
        let hash = String(repeating: "ab", count: 32)
        for dataModel in [4, 6] {
            EngineStubURLProtocol.install { _ in
                ["data_model_version": dataModel, "signed_transaction_schema_hash_hex": "7ab5ff9c572efb316deac478f19209c5"] as [String: Any]
            }
            do {
                try await ledger.verifyTerms()
                XCTFail("Accepted a node of another data model")
            } catch {}
        }
        for valid in [true, false] {
            EngineStubURLProtocol.install { request in
                let url = try XCTUnwrap(request.url)
                switch url.lastPathComponent {
                case "capabilities":
                    return ["data_model_version": 5, "signed_transaction_schema_hash_hex": "7ab5ff9c572efb316deac478f19209c5"] as [String: Any]
                case "parameters":
                    let terms = ["fee_asset_id": "6TEAJqbb8oEPmLncoNiMRbLEK6tw", "base_fee": "0", "per_byte_fee": "0",
                                 "per_gas_unit_fee": valid ? "0.00005" : "0.00006", "per_instruction_fee": "0.001"]
                    return ["custom": ["root_fees_v1": ["id": "root_fees_v1", "payload": terms] as [String: Any]]]
                case "transactions":
                    XCTAssertEqual(request.httpMethod, "POST")
                    XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-norito")
                    return ["payload": ["entrypoint_hash": hash, "signed_transaction_hash": valid ? hash : "wrong"]]
                case "status":
                    XCTAssertEqual(url.query, "hash=" + hash + "&scope=global")
                    return ["hash": hash, "resolved_from": valid ? "state" : "queue", "scope": "global",
                            "status": ["kind": "Applied", "block_height": 123] as [String: Any]] as [String: Any]
                default: throw WalletError.unsupportedChain
                }
            }
            do {
                try await ledger.verifyTerms()
                XCTAssertTrue(valid)
            } catch NativeXorTransfer.Failure.unavailableFee { XCTAssertFalse(valid) }
            do {
                try await ledger.submit(Data([1]), hash: hash)
                XCTAssertTrue(valid)
            } catch WalletError.network { XCTAssertFalse(valid) }
            if case .confirmed = try await ledger.finality(hash) { XCTAssertTrue(valid) } else { XCTAssertFalse(valid) }
        }
        for kind in ["Rejected", "Expired"] {
            for origin in ["cache", "queue", "state"] {
                EngineStubURLProtocol.install { _ in
                    ["hash": hash, "resolved_from": origin, "scope": "global", "status": ["kind": kind]] as [String: Any]
                }
                do {
                    guard case .waiting = try await ledger.finality(hash) else { return XCTFail("Confirmed a failure") }
                    XCTAssertNotEqual(origin, "state")
                } catch WalletError.transferRejected { XCTAssertEqual(origin, "state") }
            }
        }
        XCTAssertFalse(IrohaConnectNetwork.minamoto.walletSendEnabled)
        XCTAssertTrue(NativeXorTransfer.matches(hash: "2536f59628ad89451c8b54a43ad37d59c7a002381d38041a682624624ffaee5b",
                                                reported: NativeXorTransfer.Ledger.taira.genesis))
    }

    func testReadOnlyPublicXorAccounts() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FEARLESS_LIVE_XOR_READS"] == "1")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        for deployment in IrohaConnectNetwork.allCases {
            let ledger = IrohaLedger(deployment: deployment, session: session)
            let address = deployment == .taira ? testnet : mainnet
            let funds = try await ledger.funds(address: address)
            XCTAssertLessThanOrEqual(funds.free, funds.total)
            let page = try await ledger.history(wallet: WalletID(), address: address, after: nil, limit: 10)
            for item in page.rows.compactMap(\.item) {
                XCTAssertEqual(item.assetID, .native(deployment.chainID))
            }
            if deployment.walletSendEnabled { try await ledger.verifyTerms() }
            let unused = try IrohaAddressCodec.encode(publicKeyHex: String(repeating: "11", count: 32), chainDiscriminant: deployment.addressPrefix,
                                                      dataModel: deployment == .taira ? .committed : .keyed)
            let first = try await ledger.paymentFee(from: unused)
            XCTAssertEqual(first, deployment == .taira ? .transferAndKey : .transfer)
            print("Verified public XOR balance and activity on \(deployment.displayName)")
        }
    }

    func testOneAccountHasTwoAddressesAcrossTheDataModels() throws {
        XCTAssertTrue(HoldRule.sameAccount(testnet, retiredTestnet))
        XCTAssertTrue(HoldRule.sameAccount(retiredTestnet, testnet))
        XCTAssertTrue(HoldRule.sameAccount(mainnet, mainnet))
        // The same key on another ledger is another account, and so is another key on this one.
        XCTAssertFalse(HoldRule.sameAccount(testnet, mainnet))
        XCTAssertFalse(HoldRule.sameAccount(retiredTestnet, mainnet))
        for model in [IrohaDataModel.keyed, .committed] {
            let other = try IrohaAddressCodec.encode(publicKeyHex: String(repeating: "11", count: 32), chainDiscriminant: 369, dataModel: model)
            XCTAssertFalse(HoldRule.sameAccount(testnet, other))
            XCTAssertFalse(HoldRule.sameAccount(retiredTestnet, other))
        }
        for text in ["", "test", String(testnet.dropLast()), "0x" + String(repeating: "35", count: 20)] {
            XCTAssertFalse(HoldRule.sameAccount(testnet, text))
        }
    }

    func testAmountsAreExactAndNeverRounded() throws {
        XCTAssertEqual(try IrohaLedger.units("0.000000001"), 1)
        XCTAssertEqual(try IrohaLedger.units("9007199254740993.01").description, "9007199254740993010000000")
        for amount in ["0.0000000001", "01", "", ".1", "1.", "1e6", "-1", " 5", "1.2.3"] {
            XCTAssertThrowsError(try IrohaLedger.units(amount))
        }
    }

    func testPhraseWalletUsesAllFourNetworksWithSeparateSoraBalancesAndHistory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [EngineStubURLProtocol.self]
        let app = WalletEngineFactory.makeLiveServices(configuration: .init(
            storageDirectory: folder, keychainService: folder.lastPathComponent, urlSession: URLSession(configuration: configuration)
        ))
        try await app.vault.initialize(password: "Fixture-Only-Wallet-Password")
        let words = Array(repeating: "abandon", count: 11) + ["about"]
        let wallet = try await app.wallets.addWallet(name: "Four networks", source: .mnemonic(words: words, options: .standard))
        let chains = await app.catalog.chains()
        // The same public import12 vector used by the extension, iOS and Android.
        let expected: [ChainID: String] = [
            Catalog.bitcoinID: "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu",
            .solanaMainnet: "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk",
            IrohaConnectNetwork.taira.chainID: testnet,
            IrohaConnectNetwork.minamoto.chainID: mainnet
        ]
        for (id, expectedAddress) in expected {
            let chain = try XCTUnwrap(chains.first { $0.id == id })
            XCTAssertTrue(wallet.ecosystems.contains(chain.ecosystem))
            let address = try await app.wallets.address(of: wallet.id, on: id)
            XCTAssertEqual(address, expectedAddress)
        }
        for deployment in IrohaConnectNetwork.allCases {
            let id = deployment.chainID
            let asset = AssetID.native(id)
            let chain = try XCTUnwrap(chains.first { $0.id == id })
            XCTAssertEqual(chain.isTestnet, deployment == .taira)
            XCTAssertEqual(chain.ecosystem, .iroha)
            if deployment.walletSendEnabled {
                let receive = try await app.wallets.receiveAddress(of: wallet.id, on: id)
                XCTAssertEqual(receive, testnet)
            } else {
                do {
                    _ = try await app.wallets.receiveAddress(of: wallet.id, on: id)
                    XCTFail("Unexpected deposit route for a portfolio-only account")
                } catch WalletError.unsupportedChain {}
            }
            let address = try await app.wallets.address(of: wallet.id, on: id)
            XCTAssertEqual(address, deployment == .minamoto ? mainnet : testnet)
            XCTAssertTrue(deployment.accepts(address: address))
            XCTAssertFalse(deployment.accepts(address: deployment == .minamoto ? testnet : mainnet))
            XCTAssertFalse(deployment.accepts(address: retiredTestnet))
            let definition = deployment == .minamoto ? minamotoXor : tairaXor
            let genesis = deployment == .minamoto
                ? "hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85"
                : "hash:2536F59628AD89451C8B54A43AD37D59C7A002381D38041A682624624FFAEE5B#21F5"
            EngineStubURLProtocol.install { request in
                let url = try XCTUnwrap(request.url)
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertTrue(url.absoluteString.hasPrefix(deployment.rawValue + "/v1/"))
                switch url.lastPathComponent {
                case "capabilities": return ["network_id": genesis, "network_prefix": deployment.addressPrefix] as [String: Any]
                case definition: return ["id": definition, "alias": "xor#universal", "spec": ["scale": 9]] as [String: Any]
                case "assets":
                    XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, address)
                    return Self.routed(["items": [["account_id": address, "asset": definition, "scope": "global", "quantity": "2.123456789"]], "next_cursor": NSNull()] as [String: Any])
                case "history":
                    XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, address)
                    let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cursor" }
                    if cursor == nil { return Self.routed(["items": [], "next_cursor": "more"] as [String: Any]) }
                    let row: [String: Any] = ["id": "movement-1", "account_id": address, "timestamp_ms": 1700000000123,
                        "asset_definition_id": definition, "type": "TRANSFER", "status": "SUCCESS", "result_ok": true,
                        "direction": "self", "amount": "0.5", "tx_hash": String(repeating: "ab", count: 32), "block_height": 123,
                        "nexus_fee_receipt": ["version": 2, "source_id": String(repeating: "AB", count: 32), "block_height": 123,
                            "debit_source": ["kind": "account", "value": address], "fee_asset_id": definition, "fee_amount": "0.01"] as [String: Any]]
                    return Self.routed(["items": [row], "next_cursor": NSNull()] as [String: Any])
                default: throw WalletError.unsupportedChain
                }
            }
            let balances = await app.balances.balances(of: wallet.id, assets: [asset])
            XCTAssertEqual(try XCTUnwrap(balances[asset]).get().total.units, "2123456789")
            let page = try await app.activity.activity(of: wallet.id, assets: [asset], before: nil, limit: 10)
            XCTAssertTrue(page.unavailable.isEmpty)
            XCTAssertEqual(page.items.map(\.amount.units), ["500000000"])
            XCTAssertEqual(page.items.first?.assetID, asset)
            XCTAssertEqual(page.items.first?.fee?.units, "10000000")
            XCTAssertNil(page.nextCursor)
        }
    }

    func testSparseHistoryResumesBeforeOrAfterASingleRowPage() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .taira, session: URLSession(configuration: config))
        let wallet = WalletID(), address = testnet, xor = tairaXor
        EngineStubURLProtocol.install { request in
            let url = try XCTUnwrap(request.url)
            switch url.lastPathComponent {
            case "capabilities":
                return ["network_id": "hash:2536F59628AD89451C8B54A43AD37D59C7A002381D38041A682624624FFAEE5B#21F5",
                        "network_prefix": 369] as [String: Any]
            case xor: return ["id": xor, "alias": "xor#universal", "spec": ["scale": 9]] as [String: Any]
            case "history":
                let cursor = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "cursor" }
                let page = Int(cursor?.value ?? "0") ?? -1
                if (0..<6).contains(page) { return Self.routed(["items": [], "next_cursor": String(page + 1)] as [String: Any]) }
                let row: [String: Any] = ["id": String(page), "account_id": address, "timestamp_ms": 1700000000123 - page,
                    "asset_definition_id": xor, "type": "TRANSFER", "status": "SUCCESS", "result_ok": true,
                    "direction": "self", "amount": "1"]
                if page == 6 { return Self.routed(["items": [row], "next_cursor": "7"] as [String: Any]) }
                return Self.routed(["items": [row], "next_cursor": NSNull()] as [String: Any])
            default: throw WalletError.unsupportedChain
            }
        }
        let sparse = try await ledger.history(wallet: wallet, address: address, after: nil, limit: 2)
        XCTAssertTrue(sparse.hasMore)
        XCTAssertTrue(sparse.rows.compactMap(\.item).isEmpty)
        let first = try await ledger.history(wallet: wallet, address: address, after: sparse.rows.last?.key, limit: 2)
        let key = try XCTUnwrap(first.rows.first?.key)
        XCTAssertEqual(key.id, "6")
        let replay = try await ledger.history(wallet: wallet, address: address, after: .through(key), limit: 2)
        XCTAssertEqual(replay.rows.first?.key, key)
        let last = try await ledger.history(wallet: wallet, address: address, after: key, limit: 2)
        XCTAssertEqual(last.rows.first?.key.id, "7")
        XCTAssertFalse(last.hasMore)
    }

    func testWrongPrefixAndWrongDeploymentNeverQueryAnAccount() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EngineStubURLProtocol.self]
        let ledger = IrohaLedger(deployment: .minamoto, session: URLSession(configuration: config))
        EngineStubURLProtocol.install { request in
            XCTAssertEqual(request.url?.path, "/v1/accounts/capabilities")
            return ["network_id": "different", "network_prefix": 753] as [String: Any]
        }
        for address in [testnet, mainnet] {
            do {
                _ = try await ledger.funds(address: address)
                XCTFail("Unexpected balance")
            } catch let error as WalletError {
                guard case .network = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
    }
}
