import CryptoKit
import SSFUtils
import XCTest
@testable import fearless

final class IrohaToriiClientTests: XCTestCase {
    func testConfirmRequiresGlobalSettlementAndReconcilesAfterRetry() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)
        let payment = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: Self.hash)
        transport.enqueue(Data("""
        {"payload":{"entrypoint_hash":"\(Self.hash)","signed_transaction_hash":"\(Self.hash)",
          "submitted_at_ms":1,"submitted_at_height":100,"signer":"node"}}
        """.utf8))
        transport.enqueue(Data("""
        {"hash":"\(Self.hash)","scope":"global","resolved_from":"state","status":{"kind":"Applied","block_height":100}}
        """.utf8))
        let recipient = UUID().uuidString
        let identity = IrohaPaymentIdentity(ledger: .taira, asset: NativeXorTransfer.Ledger.taira.xor,
                                            sender: "sender", recipient: recipient, amount: "0.5")
        func submit(_ signed: IrohaSignedTransfer) async throws -> String {
            try await client.submitAndConfirm(signed, identity: identity)
        }
        let applied = try await submit(payment)
        XCTAssertEqual(applied, Self.hash)
        XCTAssertEqual(transport.lastRequest?.url?.query, "hash=" + Self.hash + "&scope=global")

        transport.enqueue(Self.transactionReceiptJSON)
        do {
            let wrong = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: String(repeating: "b", count: 64))
            _ = try await submit(wrong)
            XCTFail("Accepted another payment's receipt")
        } catch TransferServiceError.transferFailed {}
        XCTAssertEqual(transport.lastRequest?.httpMethod, "POST")

        // The earlier mismatched receipt remains pending. Retrying via a fresh
        // client must only query that transaction, even with fresh signed bytes.
        let retry = FakeIrohaToriiTransport()
        let earlierHash = String(repeating: "b", count: 64)
        retry.enqueue(Data("""
        {"hash":"\(earlierHash)","scope":"global","resolved_from":"queue","status":{"kind":"Rejected"}}
        """.utf8))
        retry.enqueue(Data("""
        {"hash":"\(earlierHash)","scope":"global","resolved_from":"cache","status":{"kind":"Expired"}}
        """.utf8))
        retry.enqueue(Data("""
        {"hash":"\(earlierHash)","scope":"global","resolved_from":"state","status":{"kind":"Applied","block_height":123}}
        """.utf8))
        let file = try PendingXorPayments.fileURL(for: identity.key)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            _ = try await IrohaToriiClient(transport: retry).submitAndConfirm(payment, identity: identity)
            XCTFail("Applied status cannot replace a conflicting submission receipt")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("without a verified receipt"))
            XCTAssertTrue(reason.contains(earlierHash))
        }
        let held = try await PendingXorPayments().existing(identity.key)
        XCTAssertEqual(held, earlierHash)
        XCTAssertEqual(retry.requestedURLs.count, 3)
        XCTAssertTrue(retry.requestedURLs.allSatisfy { $0.lastPathComponent == "status" })
    }

    func testReceiptRequiresBothCanonicalExternalHashesAndAnyLegacyAliasToAgree() async throws {
        let other = String(repeating: "b", count: 64)
        let hash = Self.hash
        let cases = [
            ["entrypoint_hash": hash], ["signed_transaction_hash": hash],
            ["entrypoint_hash": hash, "signed_transaction_hash": other],
            ["entrypoint_hash": other, "signed_transaction_hash": hash],
            ["entrypoint_hash": hash, "signed_transaction_hash": hash, "tx_hash": other]
        ]
        for fields in cases {
            let transport = FakeIrohaToriiTransport()
            let client = IrohaToriiClient(transport: transport)
            var payload: [String: Any] = fields
            payload["submitted_at_ms"] = 1
            payload["submitted_at_height"] = 100
            transport.enqueue(try JSONSerialization.data(withJSONObject: ["payload": payload]))
            let identity = IrohaPaymentIdentity(ledger: .taira, asset: NativeXorTransfer.Ledger.taira.xor,
                                                sender: "sender", recipient: UUID().uuidString, amount: "0.5")
            let payment = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: hash)
            do {
                _ = try await client.submitAndConfirm(payment, identity: identity)
                XCTFail("Conflicting receipt accepted")
            } catch let TransferServiceError.transferFailed(reason) {
                XCTAssertTrue(reason.contains(hash))
            }
            XCTAssertEqual(transport.requestedURLs.count, 1)
            transport.enqueue(Data("""
            {"hash":"\(hash)","scope":"global","resolved_from":"state","status":{"kind":"Applied","block_height":100}}
            """.utf8))
            let file = try PendingXorPayments.fileURL(for: identity.key)
            defer { try? FileManager.default.removeItem(at: file) }
            do {
                _ = try await client.reconcilePendingPayment(identity)
                XCTFail("Reconciliation bypassed receipt equality")
            } catch let TransferServiceError.transferFailed(reason) {
                XCTAssertTrue(reason.contains("without a verified receipt"))
            }
            let held = try await PendingXorPayments().existing(identity.key)
            XCTAssertEqual(held, hash)
            XCTAssertEqual(transport.lastRequest?.httpMethod, "GET")
        }
    }

    func testOnlyStoredMatchingReceiptCanRecoverAfterInterruptedPolling() async throws {
        let hash = Self.hash
        let payment = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: hash)
        let identity = IrohaPaymentIdentity(
            ledger: .taira, asset: "XOR", sender: "from", recipient: UUID().uuidString, amount: "1"
        )
        let file = try PendingXorPayments.fileURL(for: identity.key)
        defer { try? FileManager.default.removeItem(at: file) }
        let initial = FakeIrohaToriiTransport()
        initial.enqueue(Data("""
        {"payload":{"entrypoint_hash":"\(hash)","signed_transaction_hash":"\(hash)","tx_hash":"\(hash)",
        "submitted_at_ms":1,"submitted_at_height":100}}
        """.utf8))
        initial.enqueue(Data("""
        {"hash":"\(hash)","scope":"local","resolved_from":"state","status":{"kind":"Applied","block_height":100}}
        """.utf8))
        do {
            _ = try await IrohaToriiClient(transport: initial).submitAndConfirm(payment, identity: identity)
            XCTFail("Local settlement cannot complete the payment")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("Settlement unknown"))
        }
        let saved = try Data(contentsOf: file)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: String])
        XCTAssertEqual(record["hash"], hash)
        let retry = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: retry)
        let applied = Data("""
        {"hash":"\(hash)","scope":"global","resolved_from":"state","status":{"kind":"Applied","block_height":100}}
        """.utf8)
        for name in ["signed", "entrypoint", "legacy"] {
            record[name] = String(repeating: "b", count: 64)
            try JSONSerialization.data(withJSONObject: record).write(to: file)
            retry.enqueue(applied)
            do {
                _ = try await client.reconcilePendingPayment(identity)
                XCTFail("Mismatched stored receipt accepted")
            } catch let TransferServiceError.transferFailed(reason) {
                XCTAssertTrue(reason.contains("without a verified receipt"))
            }
            record[name] = hash
        }
        try saved.write(to: file)
        retry.enqueue(applied)
        let result = try await client.reconcilePendingPayment(identity)
        XCTAssertEqual(result, hash)
        XCTAssertTrue(retry.requestedURLs.allSatisfy { $0.lastPathComponent == "status" })
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testLostSubmissionResponseNeverResendsOrReportsAppliedWithoutReceipt() async throws {
        let hash = Self.hash
        let payment = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: hash)
        for legacy in [false, true] {
            let identity = IrohaPaymentIdentity(
                ledger: .taira, asset: "XOR", sender: "from", recipient: UUID().uuidString, amount: "1"
            )
            let file = try PendingXorPayments.fileURL(for: identity.key)
            defer {
                try? FileManager.default.removeItem(at: file)
                UserDefaults.standard.removeObject(forKey: identity.key)
            }
            if legacy {
                UserDefaults.standard.set(hash, forKey: identity.key)
            } else {
                let initial = FakeIrohaToriiTransport()
                initial.losePostResponse = true
                do {
                    _ = try await IrohaToriiClient(transport: initial).submitAndConfirm(payment, identity: identity)
                    XCTFail("Lost response must stay unconfirmed")
                } catch let TransferServiceError.transferFailed(reason) {
                    XCTAssertTrue(reason.contains("Submission unconfirmed"))
                }
                XCTAssertEqual(initial.lastRequest?.httpMethod, "POST")
            }
            let retry = FakeIrohaToriiTransport()
            let client = IrohaToriiClient(transport: retry)
            // Even a later contradictory rejection cannot make a second POST safe.
            for terminal in ["Applied", "Rejected", "Expired"] {
                retry.enqueue(Data("""
                {"hash":"\(hash)","scope":"global","resolved_from":"state",
                 "status":{"kind":"\(terminal)","block_height":100}}
                """.utf8))
                do {
                    _ = try await client.submitAndConfirm(payment, identity: identity)
                    XCTFail("Hash alone cannot prove receipt equality")
                } catch let TransferServiceError.transferFailed(reason) {
                    XCTAssertTrue(reason.contains("Do not resend"))
                    XCTAssertTrue(reason.contains(hash))
                }
                XCTAssertEqual(retry.lastRequest?.httpMethod, "GET")
                let held = try await PendingXorPayments().existing(identity.key)
                XCTAssertEqual(held, hash)
            }
            XCTAssertEqual(retry.requestedURLs.count, 3)
        }
    }

    func testInterruptedReservationAndCorruptStorageBlockNewPost() async throws {
        let identity = IrohaPaymentIdentity(
            ledger: .taira, asset: "XOR", sender: "from", recipient: UUID().uuidString, amount: "1"
        )
        let file = try PendingXorPayments.fileURL(for: identity.key)
        defer { try? FileManager.default.removeItem(at: file) }
        let payment = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: Self.hash)
        let initial = PendingXorPayments()
        let previous = try await initial.reserve(identity.key, hash: Self.hash)
        XCTAssertNil(previous)
        do {
            _ = try await initial.reserve(identity.key, hash: Self.hash)
            XCTFail("Concurrent reservation must be refused")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("in progress"))
        }
        let restored = try await PendingXorPayments().existing(identity.key)
        XCTAssertEqual(restored, Self.hash)
        let transport = FakeIrohaToriiTransport()
        try Data("{".utf8).write(to: file)
        do {
            _ = try await IrohaToriiClient(transport: transport).submitAndConfirm(payment, identity: identity)
            XCTFail("Unreadable reservation treated as absent")
        } catch is DecodingError {}
        XCTAssertTrue(transport.requestedURLs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("{".utf8))
    }

    func testInvalidLocalTransactionHashDoesNotReachTorii() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)
        let identity = IrohaPaymentIdentity(ledger: .taira, asset: "XOR", sender: "from", recipient: "to", amount: "1")
        for hash in [nil, "", String(repeating: "a", count: 64), Self.hash.uppercased()] {
            let signed = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: hash)
            do {
                _ = try await client.submitAndConfirm(signed, identity: identity)
                XCTFail("Expected invalid local transaction hash")
            } catch IrohaToriiRouteError.invalidHash {}
        }
        XCTAssertTrue(transport.requestedURLs.isEmpty)
    }
}

extension IrohaToriiClientTests {
    func testRoutedPagesRequireThePublicRouteOrCompleteFanout() throws {
        func check(_ path: String, _ headers: [String: String], status: Int = 200, prefix: String = "") throws {
            let url = try XCTUnwrap(URL(string: "https://taira.sora.org" + prefix + "/v1/" + path))
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
            try IrohaNoRedirectHTTPTransport.requireCompleteIrohaRouting(response)
        }
        let direct = [
            "content-type": "application/json; charset=utf-8", "x-iroha-route-lane-id": "0",
            "x-iroha-route-dataspace-id": "0", "x-iroha-routed-by": "local"
        ]
        var fanout = ["Content-Type": "application/json"]
        for name in ["attempted", "succeeded", "denied", "unavailable", "failed", "not-found"] {
            fanout["X-Iroha-Fanout-Routes-" + name] = ["attempted", "succeeded"].contains(name) ? "2" : "0"
        }
        for path in ["accounts", "accounts/owner/history", "accounts/owner/assets", "assets/definitions"] {
            try check(path, direct)
            try check(path, fanout)
            XCTAssertThrowsError(try check(path, ["Content-Type": "application/json"], prefix: "/torii"))
            for headers in [direct, fanout] {
                try check(path, headers, prefix: "/torii")
                XCTAssertThrowsError(try check(path, headers, status: 206))
                XCTAssertThrowsError(try check(path, headers, status: 202, prefix: "/torii"))
                var ranged = headers
                ranged["Content-Range"] = "bytes 0-99/200"
                XCTAssertThrowsError(try check(path, ranged))
                for key in headers.keys {
                    var incomplete = headers
                    incomplete.removeValue(forKey: key)
                    XCTAssertThrowsError(try check(path, incomplete), key)
                    incomplete[key] = "01"
                    XCTAssertThrowsError(try check(path, incomplete), key)
                }
            }
            var partial = direct
            partial["x-iroha-fanout-routes-attempted"] = "1"
            XCTAssertThrowsError(try check(path, partial))
        }
        try check("pipeline/transactions/status", [:])
    }

    func testRoutedFailuresNeverBecomeBalancesOrSettlement() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [IrohaTransportURLProtocol.self]
        let transport = IrohaNoRedirectHTTPTransport(configuration: configuration)
        for route in ["denied", "unavailable", "not-found", "failed"] {
            let url = try XCTUnwrap(URL(string: "https://taira.sora.org/partial/" + route))
            do {
                _ = try await transport.perform(URLRequest(url: url))
                XCTFail("Partial response accepted")
            } catch UniversalWalletHTTPTransportError.invalidResponse {}
        }
    }

    func testDeploymentBindsNetworkIDPrefixAndDataModel() async throws {
        for ledger in NativeXorTransfer.Ledger.allCases {
            let other: NativeXorTransfer.Ledger = ledger == .taira ? .minamoto : .taira
            let transport = FakeIrohaToriiTransport()
            let client = IrohaToriiClient(transport: transport)
            let model = pinned(ledger).dataModel.rawValue
            for (id, prefix, node) in [
                (ledger.genesis, ledger.prefix, model), (other.genesis, ledger.prefix, model), (ledger.genesis, other.prefix, model),
                (ledger.genesis, ledger.prefix, 9 - model), (ledger.genesis, ledger.prefix, 6)
            ] {
                let before = transport.requestedURLs.count
                let sameLedger = id == ledger.genesis && prefix == ledger.prefix
                transport.enqueue(Data("""
                {"network_id":"\(id)","network_prefix":\(prefix)}
                """.utf8))
                if sameLedger { transport.enqueue(Self.nodeCapabilities(node)) }
                do {
                    try await client.verifyPaymentNetwork(ledger)
                    XCTAssertTrue(sameLedger && node == model)
                } catch {
                    XCTAssertFalse(sameLedger && node == model)
                }
                XCTAssertEqual(transport.requestedURLs.dropFirst(before).map(\.absoluteString), [
                    ledger.origin + "/v1/accounts/capabilities", ledger.origin + "/v1/node/capabilities"
                ].prefix(sameLedger ? 2 : 1).map { $0 })
            }
        }
    }

    /// A new transaction schema stops payments. It does not change how an address is written, so reads go on.
    func testAnUnknownTransactionSchemaStopsPaymentsButNotReads() async throws {
        let schema = String(repeating: "0", count: 32)
        for (ledger, network, account) in [
            (NativeXorTransfer.Ledger.taira, UniversalWalletRegistry.taira, Self.account),
            (.minamoto, UniversalWalletRegistry.nexus, Self.nexusAccount)
        ] {
            let transport = FakeIrohaToriiTransport()
            let client = IrohaToriiClient(transport: transport)
            let identity = ledger == .taira ? Self.tairaCapabilities : Self.minamotoCapabilities
            let model = pinned(ledger).dataModel.rawValue
            transport.enqueue(identity)
            transport.enqueue(Self.nodeCapabilities(model, schema: schema))
            do {
                try await client.verifyPaymentNetwork(ledger)
                XCTFail("A payment must know the transaction schema")
            } catch NativeXorTransfer.Failure.unsupportedDeployment {}
            transport.enqueue(identity)
            transport.enqueue(Self.nodeCapabilities(model, schema: schema))
            transport.enqueue(Self.accountListItemJSON(account: account))
            _ = try await client.account(accountID: account, network: network)
            // The other data model still stops a read before it sends the address.
            let before = transport.requestedURLs.count
            transport.enqueue(identity)
            transport.enqueue(Self.nodeCapabilities(9 - model, schema: schema))
            do {
                _ = try await client.account(accountID: account, network: network)
                XCTFail("A read must know the data model")
            } catch NativeXorTransfer.Failure.unsupportedDeployment {}
            XCTAssertEqual(transport.requestedURLs.count, before + 2)
        }
    }

    func testSettlementRejectsWrongScopeOrHashAndNeverRepostsAnAmbiguousPayment() async throws {
        for (scope, hash) in [("local", Self.hash), ("global", String(repeating: "f", count: 64))] {
            let transport = FakeIrohaToriiTransport()
            let client = IrohaToriiClient(transport: transport)
            let identity = IrohaPaymentIdentity(ledger: .minamoto, asset: NativeXorTransfer.Ledger.minamoto.xor,
                                                sender: "from", recipient: UUID().uuidString, amount: "1")
            let payment = IrohaSignedTransfer(signedTransaction: Data([2]), transactionHashHex: Self.hash)
            transport.enqueue(Data("""
            {"payload":{"entrypoint_hash":"\(Self.hash)","signed_transaction_hash":"\(Self.hash)",
            "submitted_at_ms":1,"submitted_at_height":100}}
            """.utf8))
            transport.enqueue(Data("""
            {"hash":"\(hash)","scope":"\(scope)","resolved_from":"state","status":{"kind":"Applied","block_height":100}}
            """.utf8))
            do {
                _ = try await client.submitAndConfirm(payment, identity: identity)
                XCTFail("Wrong global settlement accepted")
            } catch let TransferServiceError.transferFailed(reason) {
                XCTAssertTrue(reason.contains(Self.hash))
            }
            // Neither a zero height nor a cached result can settle an outstanding payment.
            for (source, height) in [("state", 0), ("cache", 1)] {
                transport.enqueue(Data("""
                {"hash":"\(Self.hash)","scope":"global","resolved_from":"\(source)","status":{"kind":"Applied","block_height":\(height)}}
                """.utf8))
            }
            let terminal = scope == "local" ? "Rejected" : "Expired"
            transport.enqueue(Data("""
            {"hash":"\(Self.hash)","scope":"global","resolved_from":"state","status":{"kind":"\(terminal)"}}
            """.utf8))
            do {
                _ = try await client.submitAndConfirm(payment, identity: identity)
                XCTFail("A rejected or expired payment cannot succeed")
            } catch let TransferServiceError.transferFailed(reason) {
                XCTAssertTrue(reason.contains("rejected or expired"))
            }
            XCTAssertEqual(transport.requestedURLs.count, 5)
            XCTAssertTrue(transport.requestedURLs.dropFirst().allSatisfy {
                $0.absoluteString == identity.ledger.origin + "/v1/pipeline/transactions/status?hash=" + Self.hash + "&scope=global"
            })
            let pending = try await client.reconcilePendingPayment(identity)
            XCTAssertNil(pending)
        }
    }

    func testFirstTairaPaymentPaysForTheKeyItWrites() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)
        // An address of data model 4 holds the key, so there is nothing to ask or to write.
        for (ledger, account) in [(NativeXorTransfer.Ledger.taira, Self.account), (.minamoto, Self.nexusAccount)]
            where pinned(ledger).dataModel == .keyed {
            let fee = try await client.paymentFee(ledger: ledger, accountID: account)
            XCTAssertEqual(fee.limit, "0.01")
        }
        XCTAssertEqual(transport.requestedURLs.count, 0)
        try XCTSkipUnless(IrohaPinnedLedger.taira.dataModel == .committed, "Taira runs data model 4, which records no key.")
        let url = try XCTUnwrap(URL(string: NativeXorTransfer.Ledger.taira.origin + "/v1/accounts/" + Self.encodedAccount))
        for (status, limit, units) in [("recorded", "0.01", UInt64(10_000_000)), ("absent", "0.01715", 17_150_000)] {
            transport.enqueue(Data(#"{"account_id":"\#(Self.account)","controller":{"status":"\#(status)"}}"#.utf8))
            let fee = try await client.paymentFee(ledger: .taira, accountID: Self.account)
            XCTAssertEqual(fee.limit, limit)
            XCTAssertEqual(fee.units, units)
            XCTAssertEqual(transport.lastRequest?.url, url)
        }
        // A ledger that does not know the account yet has no key of it either. Any other failure is no answer.
        transport.failure = .httpStatusCode(404, Data())
        let unknown = try await client.paymentFee(ledger: .taira, accountID: Self.account)
        XCTAssertEqual(unknown.limit, "0.01715")
        for failure in [UniversalWalletHTTPTransportError.httpStatusCode(500, Data()), .rateLimited(statusCode: 429, retryAfter: nil)] {
            transport.failure = failure
            do {
                _ = try await client.paymentFee(ledger: .taira, accountID: Self.account)
                XCTFail("Guessed the fee without an answer")
            } catch let error as UniversalWalletHTTPTransportError { XCTAssertEqual(error, failure) }
        }
    }

    func testVerifiedXorTermsAndGlobalReceipt() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)
        for valid in [true, false] {
            transport.enqueueNetwork(.taira)
            transport.enqueue(Data("""
            {"id":"6TEAJqbb8oEPmLncoNiMRbLEK6tw","alias":"xor#universal","spec":{"scale":9}}
            """.utf8))
            let byteFee = valid ? "0" : "1"
            transport.enqueue(Data("""
            {"custom":{"root_fees_v1":{"id":"root_fees_v1","payload":{"base_fee":"0",
             "per_gas_unit_fee":"0.00005","fee_asset_id":"6TEAJqbb8oEPmLncoNiMRbLEK6tw",
             "per_byte_fee":"\(byteFee)","per_instruction_fee":"0.001"}}}}
            """.utf8))
            do {
                try await client.verifyXorTerms(ledger: .taira)
                XCTAssertTrue(valid)
            } catch NativeXorTransfer.Failure.unavailableFee {
                XCTAssertFalse(valid)
            }
        }

        let payment = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: Self.hash)
        transport.enqueue(Data("""
        {"payload":{"entrypoint_hash":"\(Self.hash)","signed_transaction_hash":"\(Self.hash)",
          "submitted_at_ms":1,"submitted_at_height":100,"signer":"node"}}
        """.utf8))
        transport.enqueue(Data("""
        {"hash":"\(Self.hash)","scope":"global","resolved_from":"state","status":{"kind":"Applied","block_height":100}}
        """.utf8))
        let recipient = UUID().uuidString
        let identity = IrohaPaymentIdentity(ledger: .taira, asset: NativeXorTransfer.Ledger.taira.xor,
                                            sender: "sender", recipient: recipient, amount: "0.5")
        func submit(_ signed: IrohaSignedTransfer) async throws -> String {
            try await client.submitAndConfirm(signed, identity: identity)
        }
        let applied = try await submit(payment)
        XCTAssertEqual(applied, Self.hash)
        XCTAssertEqual(transport.lastRequest?.url?.query, "hash=" + Self.hash + "&scope=global")

        transport.enqueue(Self.transactionReceiptJSON)
        do {
            let wrong = IrohaSignedTransfer(signedTransaction: Data([1]), transactionHashHex: String(repeating: "b", count: 64))
            _ = try await submit(wrong)
            XCTFail("Accepted another payment's receipt")
        } catch TransferServiceError.transferFailed {}
        XCTAssertEqual(transport.lastRequest?.httpMethod, "POST")

        // The earlier mismatched receipt remains pending. Retrying via a fresh
        // client only queries that transaction, even with fresh signed bytes.
        // Queue and cache answers are not final. The applied state has no
        // verified receipt, so the payment stays reserved and is never resent.
        let retry = FakeIrohaToriiTransport()
        let earlierHash = String(repeating: "b", count: 64)
        let file = try PendingXorPayments.fileURL(for: identity.key)
        defer { try? FileManager.default.removeItem(at: file) }
        retry.enqueue(Data("""
        {"hash":"\(earlierHash)","scope":"global","resolved_from":"queue","status":{"kind":"Rejected"}}
        """.utf8))
        retry.enqueue(Data("""
        {"hash":"\(earlierHash)","scope":"global","resolved_from":"cache","status":{"kind":"Expired"}}
        """.utf8))
        retry.enqueue(Data("""
        {"hash":"\(earlierHash)","scope":"global","resolved_from":"state","status":{"kind":"Applied","block_height":123}}
        """.utf8))
        do {
            _ = try await IrohaToriiClient(transport: retry).submitAndConfirm(payment, identity: identity)
            XCTFail("Reported a pending payment without a verified receipt")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("Applied without a verified receipt. Do not resend"))
            XCTAssertTrue(reason.contains(earlierHash))
        }
        XCTAssertEqual(retry.requestedURLs.count, 3)
        XCTAssertTrue(retry.requestedURLs.allSatisfy { $0.lastPathComponent == "status" })
        let held = try await PendingXorPayments().existing(identity.key)
        XCTAssertEqual(held, earlierHash)
    }

    func testRedirectDelegateRefusesAnotherEndpoint() throws {
        let url = try XCTUnwrap(URL(string: "https://taira.sora.org/v1/mcp"))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil))
        var called = false
        IrohaNoRedirectURLSessionDelegate().urlSession(
            session, task: session.dataTask(with: url), willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: URL(string: "https://other.example")!)
        ) { redirected in
            called = true
            XCTAssertNil(redirected)
        }
        XCTAssertTrue(called)
    }

    func testNoRedirectTransportReturnsSuccessAndRejectsRedirectStatus() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [IrohaTransportURLProtocol.self]
        let transport = IrohaNoRedirectHTTPTransport(configuration: configuration)
        let success = try await transport.perform(URLRequest(url: URL(string: "https://taira.sora.org/success")!))
        XCTAssertEqual(success, Data("Healthy".utf8))
        do {
            _ = try await transport.perform(URLRequest(url: URL(string: "https://taira.sora.org/redirect")!))
            XCTFail("A redirect status must not be accepted as success")
        } catch {
            XCTAssertEqual(error as? UniversalWalletHTTPTransportError, .httpStatusCode(307, Data("Healthy".utf8)))
        }
    }

    func testDelegatesReadEndpointsThroughValidatedToriiRoutes() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)

        transport.enqueue(Self.accountListJSON)
        let accounts = try await client.accounts(limit: 50, cursor: Self.cursor)
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/accounts?limit=50&cursor=\(Self.cursor)"
        )
        XCTAssertEqual(transport.lastRequest?.httpMethod, "GET")
        XCTAssertEqual(accounts.nextCursor, Self.nextCursor)

        transport.enqueueNetwork(.taira)
        transport.enqueue(Self.accountAssetsJSON)
        let assets = try await client.accountAssets(accountID: Self.account, limit: 500, cursor: Self.cursor)
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/accounts/\(Self.encodedAccount)/assets?limit=500&cursor=\(Self.cursor)"
        )
        XCTAssertNil(assets.nextCursor)

        transport.enqueueNetwork(.taira)
        transport.enqueue(Self.accountHistoryJSON)
        let history = try await client.accountHistory(
            accountID: Self.account,
            limit: 25,
            cursor: Self.cursor,
            filter: #"type = "TRANSFER""#
        )
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/accounts/\(Self.encodedAccount)/history?limit=25&cursor=\(Self.cursor)" +
                "&filter=type%20%3D%20%22TRANSFER%22"
        )
        XCTAssertEqual(history.nextCursor, Self.nextCursor)

        transport.enqueue(Self.assetDefinitionsJSON)
        _ = try await client.assetDefinitions(limit: 500, cursor: Self.cursor)
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/assets/definitions?limit=500&cursor=\(Self.cursor)"
        )

        for url in transport.requestedURLs {
            let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
            XCTAssertTrue(
                Set(names).isSubset(of: ["filter", "sort", "select", "limit", "cursor", "include_total"]),
                "Torii list routes reject \(names)"
            )
        }

        transport.enqueue(Self.transactionStatusJSON)
        _ = try await client.transactionStatus(hash: Self.hash, scope: .global)
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/pipeline/transactions/status?hash=\(Self.hash)&scope=global"
        )
    }

    func testDelegatesTransactionWritesWithExplicitTransportContracts() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)

        transport.enqueue(Self.transactionReceiptJSON)
        _ = try await client.submitTransaction(noritoBytes: Data([1, 2, 3]))
        XCTAssertEqual(transport.lastRequest?.url?.absoluteString, "https://taira.sora.org/v1/pipeline/transactions")
        XCTAssertEqual(transport.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Content-Type"), "application/x-norito")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(transport.lastRequest?.httpBody, Data([1, 2, 3]))
    }

    func testResolvesCanonicalTairaXORAliasAndDefinitionThroughSDKRoutes() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)

        transport.enqueue(Self.tairaXORAliasResolutionJSON)
        let resolution = try await client.resolveAssetAlias("xor#universal")
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/assets/aliases/resolve"
        )
        XCTAssertEqual(transport.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(
            try XCTUnwrap(transport.lastRequest?.httpBody)
                .jsonObject?["alias"] as? String,
            "xor#universal"
        )
        XCTAssertEqual(
            resolution.assetDefinitionID,
            UniversalWalletRegistry.tairaNativeXorAssetDefinitionId
        )

        transport.enqueue(Self.tairaXORDefinitionJSON)
        let definition = try await client.assetDefinition(selector: "xor#universal")
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/assets/definitions/xor%23universal"
        )
        XCTAssertEqual(definition.id, UniversalWalletRegistry.tairaNativeXorAssetDefinitionId)
        XCTAssertNotNil(definition.spec)
        XCTAssertNil(definition.spec?.scale)
    }

    private static let tairaCapabilities = Data("""
    {"network_prefix":369,"network_id":"\(IrohaConnectNetworkID.taira.literal)"}
    """.utf8)
    private static let minamotoCapabilities = Data("""
    {"network_prefix":753,"network_id":"hash:92BA5E1F9D6327C0CF8591C9F879D9F2F2A87C2B43EFEC86B3717138B6719BD3#FE85"}
    """.utf8)

    func testUsesMinamotoForNexusAndRefusesWrongDeployment() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)

        transport.enqueueNetwork(.minamoto)
        transport.enqueue(Self.accountHistoryJSON)
        _ = try await client.accountHistory(
            accountID: Self.nexusAccount,
            limit: 10,
            network: UniversalWalletRegistry.nexus
        )
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://minamoto.sora.org/v1/accounts/\(Self.encodedNexusAccount)/history?limit=10"
        )

        let count = transport.requestedURLs.count
        do {
            _ = try await client.accountHistory(accountID: Self.nexusAccount, baseURL: "https://nexus.example",
                                                network: UniversalWalletRegistry.nexus)
            XCTFail("A persisted endpoint must not override Minamoto")
        } catch {
            XCTAssertEqual(error as? IrohaToriiRouteError, .invalidBaseURL)
            XCTAssertEqual(transport.requestedURLs.count, count)
        }
        transport.enqueue(Self.tairaCapabilities)
        do {
            _ = try await client.accountAssets(accountID: Self.nexusAccount, network: UniversalWalletRegistry.nexus)
            XCTFail("An unexpected deployment must not receive an address")
        } catch {
            XCTAssertEqual(transport.requestedURLs.count, count + 1)
            XCTAssertEqual(transport.lastRequest?.url?.path, "/v1/accounts/capabilities")
        }
    }

    func testRejectsWrongNetworkIrohaAccountIDsBeforeFetch() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)

        do {
            _ = try await client.account(accountID: Self.nexusAccount)
            XCTFail("Expected Nexus account to be rejected for default Taira reads")
        } catch {
            XCTAssertEqual(error as? IrohaAddressError, IrohaAddressError(code: .unexpectedNetworkPrefix))
            XCTAssertNil(transport.lastRequest)
        }

        do {
            _ = try await client.account(accountID: Self.nexusAccount, baseURL: "https://nexus.example",
                                         network: UniversalWalletRegistry.nexus)
            XCTFail("A runtime override must never receive a wallet address")
        } catch IrohaToriiRouteError.invalidBaseURL {
            XCTAssertNil(transport.lastRequest)
        }
        transport.enqueueNetwork(.minamoto)
        transport.enqueue(Self.accountListItemJSON(account: Self.nexusAccount))
        _ = try await client.account(
            accountID: Self.nexusAccount,
            network: UniversalWalletRegistry.nexus
        )
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://minamoto.sora.org/v1/accounts/\(Self.encodedNexusAccount)"
        )
    }
}

extension IrohaToriiClientTests {
    private final class FakeIrohaToriiTransport: UniversalWalletHTTPTransport {
        var losePostResponse = false
        private var queuedResponses: [Data] = []
        private(set) var lastRequest: URLRequest?
        private(set) var requestedURLs: [URL] = []
        var failure: UniversalWalletHTTPTransportError?

        func enqueue(_ data: Data) {
            queuedResponses.append(data)
        }

        /// The ledger's identity, then its data model: a read sends an address only after both match.
        func enqueueNetwork(_ ledger: NativeXorTransfer.Ledger) {
            enqueue(ledger == .taira ? IrohaToriiClientTests.tairaCapabilities : IrohaToriiClientTests.minamotoCapabilities)
            enqueue(IrohaToriiClientTests.nodeCapabilities(pinned(ledger).dataModel.rawValue))
        }

        func perform(_ request: URLRequest) async throws -> Data {
            lastRequest = request
            request.url.map { requestedURLs.append($0) }
            if losePostResponse, request.httpMethod == "POST" { throw URLError(.timedOut) }
            if let failure { throw failure }
            return queuedResponses.isEmpty ? Data("{}".utf8) : queuedResponses.removeFirst()
        }
    }

    /// What a node of a data model answers to `GET /v1/node/capabilities`.
    private static func nodeCapabilities(_ dataModel: Int, schema: String = "7ab5ff9c572efb316deac478f19209c5") -> Data {
        Data(#"{"data_model_version":\#(dataModel),"signed_transaction_schema_hash_hex":"\#(schema)"}"#.utf8)
    }

    private final class IrohaTransportURLProtocol: URLProtocol {
        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            guard let url = request.url,
                  let response = HTTPURLResponse(
                      url: url, statusCode: url.path == "/redirect" ? 307 : 200,
                      httpVersion: nil, headerFields: url.path.hasPrefix("/partial/")
                          ? ["X-Iroha-Fanout-Routes-" + url.lastPathComponent: "1"] : ["Content-Type": "text/plain"]
                  ) else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("Healthy".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    private static let account = "testuﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y"
    private static let encodedAccount =
        "testu%EF%BE%9B1Pc%EF%BE%852%EF%BE%97t%EF%BE%89a%EF%BE%98L%EF%BE%95%EF%BD%BD2M%E3%83%B1" +
        "%EF%BE%90%EF%BE%8E%EF%BD%B3%EF%BE%93%E3%83%B1%EF%BD%B7%EF%BE%86%EF%BD%B2M%EF%BE%92S%EF" +
        "%BE%8F%EF%BD%B1%E3%83%B1%EF%BD%B7J%E3%83%B1FmJ%EF%BE%87Ms6YN687Y"
    private static let nexusAccount = "sorauﾛ1Pcﾅ2ﾗtﾉaﾘLﾕｽ2MヱﾐﾎｳﾓヱｷﾆｲMﾒSﾏｱヱｷJヱFmJﾇMs6YN687Y"
    private static let encodedNexusAccount =
        "sorau%EF%BE%9B1Pc%EF%BE%852%EF%BE%97t%EF%BE%89a%EF%BE%98L%EF%BE%95%EF%BD%BD2M%E3%83%B1" +
        "%EF%BE%90%EF%BE%8E%EF%BD%B3%EF%BE%93%E3%83%B1%EF%BD%B7%EF%BE%86%EF%BD%B2M%EF%BE%92S%EF" +
        "%BE%8F%EF%BD%B1%E3%83%B1%EF%BD%B7J%E3%83%B1FmJ%EF%BE%87Ms6YN687Y"
    private static let hash = String(repeating: "a", count: 63) + "1"
    private static let cursor = "AQ85p7D_UiA0KVpysGJxmhOHWzUwMTUsbnVsbCxudWxsXQ"
    private static let nextCursor = "AQ8i6N21Sx9weHBz63OYcjWdWzQ1MTcsbnVsbCxudWxsXQ"

    private static let accountListJSON = Data("""
    {
      "items": [{ "id": "\(account)" }],
      "next_cursor": "\(nextCursor)"
    }
    """.utf8)

    private static func accountListItemJSON(account: String) -> Data {
        Data("""
        {
          "id": "\(account)"
        }
        """.utf8)
    }

    private static let accountAssetsJSON = Data("""
    {
      "items": [
        {
          "account_id": "\(account)",
          "asset": "xor#sora",
          "quantity": "340282366920938463463374607431768211455",
          "scope": "global"
        }
      ],
      "next_cursor": null
    }
    """.utf8)

    private static let assetDefinitionsJSON = Data("""
    {
      "items": [{ "id": "6TEAJqbb8oEPmLncoNiMRbLEK6tw", "alias": "xor#universal", "spec": { "scale": null } }],
      "next_cursor": null
    }
    """.utf8)

    private static let accountHistoryJSON = Data("""
    {
      "items": [
        {
          "id": "movement-1",
          "source": "block_store",
          "type": "TRANSFER",
          "timestamp_ms": 1704067200000,
          "status": "SUCCESS",
          "result_ok": true,
          "direction": "outgoing",
          "account_id": "\(account)",
          "counterparty_account_id": "i105-peer",
          "asset_id": "6TEAJqbb8oEPmLncoNiMRbLEK6tw#\(account)",
          "asset_definition_id": "6TEAJqbb8oEPmLncoNiMRbLEK6tw",
          "amount": "1.25"
        }
      ],
      "next_cursor": "\(nextCursor)"
    }
    """.utf8)

    private static let transactionStatusJSON = Data("""
    {
      "hash": "\(hash)",
      "status": {
        "kind": "committed",
        "block_height": 42
      },
      "scope": "global",
      "resolved_from": "pipeline"
    }
    """.utf8)

    private static let transactionReceiptJSON = Data("""
    {
      "payload": {
        "tx_hash": "\(hash)",
        "entrypoint_hash": "\(hash)",
        "submitted_at_ms": 1,
        "submitted_at_height": 1
      }
    }
    """.utf8)

    private static let tairaXORAliasResolutionJSON = Data("""
    {
      "alias": "xor#universal",
      "asset_definition_id": "6TEAJqbb8oEPmLncoNiMRbLEK6tw",
      "asset_name": "xor",
      "source": "world_state",
      "alias_binding": {
        "alias": "xor#universal",
        "status": "permanent",
        "bound_at_ms": 1786967275740
      }
    }
    """.utf8)

    private static let tairaXORDefinitionJSON = Data("""
    {
      "id": "6TEAJqbb8oEPmLncoNiMRbLEK6tw",
      "name": "xor",
      "alias": "xor#universal",
      "spec": { "scale": null }
    }
    """.utf8)
}

private extension Data {
    var jsonObject: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: self)) as? [String: Any]
    }
}

private func pinned(_ ledger: NativeXorTransfer.Ledger) -> IrohaPinnedLedger {
    ledger == .taira ? .taira : .minamoto
}

final class IrohaPaymentFormatTests: XCTestCase {
    private let sender = IrohaFixture.bytes("8dea60946dd00558e61254c7aadeccabd1e39d5b9a12a45b678e22209f19426f")
    private let recipient = IrohaFixture.bytes("9a676c350154f7b7183c5b2f44a49f926a75967260840f43062afdcf4259b995")

    /// The web wallet writes these transactions byte for byte (tests/unit/iroha-native-transfer-parity.spec.ts). Its
    /// Ed25519 signatures are deterministic, so they are given here.
    func testSignedTransferMatchesTheWebWalletOnBothLedgers() throws {
        let web: [(NativeXorTransfer.Ledger, signature: String, hash: String, digest: String)] = [
            (
                .taira,
                "9e780dcf4a2685d4a20fbc70d146bc63268990aa74d3b6b86bcb4154d7b42a1993ce9cf3fba14d3f7f1d292f9cc749f797d10ac0a83a5ae9cc79c236ead24709",
                "0d13b33099738791e497d16c64d90115d3ddab50abffff887821ffd3c6d4ccd5",
                "dc851263d6f0b45626b82aa40475ca01a2e30beb455c72e78bd8410c3bf7ae38"
            ),
            (
                .minamoto,
                "89b9a42182962c32250811f150be99e9a2bb1e3fab0556ffc4a0b3e665b8c91db351e1be6586e5cffd0c66eca1c57d4e20d519e7dc9d8df446efe5108e9aee0e",
                "da852fde6ccab6a8b39c4afade04d37d71df4e6038bb8d43964aa0bf3a1dbf93",
                "5162f631cd46186c28a235dab5323c380647e64cc5753a27779eecb1d09b384c"
            )
        ]
        for (ledger, signature, hash, digest) in web {
            let account = NativeXorTransfer.accountID(of: recipient, on: ledger)
            let payment = try NativeXorTransfer(
                ledger: ledger, sender: sender, recipient: account, amount: "0.5", fee: "0.01", created: 1_797_033_600_000
            )
            XCTAssertEqual(payment.transactionHash, hash)
            let signed = try payment.finalize(signature: IrohaFixture.bytes(signature), now: payment.created)
            XCTAssertEqual(IrohaFixture.hex(SHA256.hash(data: signed)), digest)

            // An account of the other data model is refused, never converted.
            let other: NativeXorTransfer.Ledger = ledger == .taira ? .minamoto : .taira
            XCTAssertThrowsError(try NativeXorTransfer(
                ledger: ledger, sender: sender, recipient: NativeXorTransfer.accountID(of: recipient, on: other),
                amount: "0.5", fee: "0.01", created: payment.created
            ))
        }
    }

    /// A payment in progress stays recognised when its ledger migrates and both accounts get new addresses.
    func testPaymentKeepsItsKeyWhenTheAddressesChangeFormat() throws {
        for (ledger, prefix) in [(NativeXorTransfer.Ledger.minamoto, 753), (.taira, 369)] {
            func identity(_ dataModel: IrohaDataModel, amount: String = "0.5") throws -> IrohaPaymentIdentity {
                let address = { try IrohaAddressCodec.encode(
                    publicKeyHex: IrohaFixture.hex($0 as Data), chainDiscriminant: prefix, dataModel: dataModel
                ) }
                return try IrohaPaymentIdentity(
                    ledger: ledger, asset: ledger.xor, sender: address(sender), recipient: address(recipient), amount: amount
                )
            }
            XCTAssertEqual(try identity(.keyed).key, try identity(.committed).key)
            XCTAssertNotEqual(try identity(.keyed).earlierKey, try identity(.committed).earlierKey)
            XCTAssertNotEqual(try identity(.keyed).key, try identity(.keyed, amount: "0.6").key)
        }
    }

    func testRecipientInAnotherFormatGetsAClearMessage() throws {
        let key = IrohaFixture.hex(recipient)
        for prefix in [369, 753] {
            let other = try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: prefix, dataModel: .committed)
            let found = try XCTUnwrap(IrohaRecipientProblem.find(in: other, chainDiscriminant: prefix))
            XCTAssertEqual(found, .newer)
            XCTAssertNil(IrohaRecipientProblem.find(
                in: try IrohaAddressCodec.encode(publicKeyHex: key, chainDiscriminant: prefix), chainDiscriminant: prefix
            ))
        }
        // No pinned ledger has moved yet, so nothing finds `.retired`. Its message waits for the next migration.
        for problem in [IrohaRecipientProblem.newer, .retired] {
            XCTAssertEqual(problem.localizedMessage(for: Locale(identifier: "en")), problem.reason)
            for language in ["id", "ja", "pt", "pt-PT", "ru", "tr", "vi", "zh-Hans"] {
                let message = try XCTUnwrap(problem.localizedMessage(for: Locale(identifier: language)), language)
                XCTAssertFalse(message.isEmpty, language)
                XCTAssertNotEqual(message, problem.reason, "\(language) is not translated")
            }
        }
        XCTAssertEqual(IrohaRecipientProblem.find(in: "not an address", chainDiscriminant: 369), .invalid)
        XCTAssertNil(IrohaRecipientProblem.invalid.localizedMessage(for: Locale(identifier: "en")))
    }
}
