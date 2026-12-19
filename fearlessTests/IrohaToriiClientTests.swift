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

    func testDeploymentBindsBothNetworkIDAndPrefix() async throws {
        for ledger in NativeXorTransfer.Ledger.allCases {
            let other: NativeXorTransfer.Ledger = ledger == .taira ? .minamoto : .taira
            let transport = FakeIrohaToriiTransport()
            let client = IrohaToriiClient(transport: transport)
            for (id, prefix) in [(ledger.genesis, ledger.prefix), (other.genesis, ledger.prefix), (ledger.genesis, other.prefix)] {
                transport.enqueue(Data("""
                {"network_id":"\(id)","network_prefix":\(prefix)}
                """.utf8))
                do {
                    try await client.verifyPaymentNetwork(ledger)
                    XCTAssertEqual(id, ledger.genesis)
                    XCTAssertEqual(prefix, ledger.prefix)
                } catch {
                    XCTAssertTrue(id != ledger.genesis || prefix != ledger.prefix)
                }
                XCTAssertEqual(transport.lastRequest?.url?.absoluteString, ledger.origin + "/v1/accounts/capabilities")
            }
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

    func testVerifiedXorTermsAndGlobalReceipt() async throws {
        let transport = FakeIrohaToriiTransport()
        let client = IrohaToriiClient(transport: transport)
        for valid in [true, false] {
            transport.enqueue(Self.tairaCapabilities)
            transport.enqueue(Data("""
            {"id":"6TEAJqbb8oEPmLncoNiMRbLEK6tw","alias":"xor#universal","spec":{"scale":9}}
            """.utf8))
            transport.enqueue(Data("""
            {"data_model_version":4,"signed_transaction_schema_hash_hex":"7ab5ff9c572efb316deac478f19209c5"}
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
        let reconciled = try await IrohaToriiClient(transport: retry).submitAndConfirm(payment, identity: identity)
        XCTAssertEqual(reconciled, earlierHash)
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
            let settled = try await client.reconcilePendingPayment(identity)
            XCTAssertEqual(settled, hash)
            XCTAssertEqual(transport.lastRequest?.httpMethod, "GET")
        }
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

        transport.enqueue(Self.tairaCapabilities)
        transport.enqueue(Self.accountAssetsJSON)
        let assets = try await client.accountAssets(accountID: Self.account, limit: 500, cursor: Self.cursor)
        XCTAssertEqual(
            transport.lastRequest?.url?.absoluteString,
            "https://taira.sora.org/v1/accounts/\(Self.encodedAccount)/assets?limit=500&cursor=\(Self.cursor)"
        )
        XCTAssertNil(assets.nextCursor)

        transport.enqueue(Self.tairaCapabilities)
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

        transport.enqueue(Self.minamotoCapabilities)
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
        transport.enqueue(Self.minamotoCapabilities)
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

        func enqueue(_ data: Data) {
            queuedResponses.append(data)
        }

        func perform(_ request: URLRequest) async throws -> Data {
            lastRequest = request
            request.url.map { requestedURLs.append($0) }
            if losePostResponse, request.httpMethod == "POST" { throw URLError(.timedOut) }
            return queuedResponses.isEmpty ? Data("{}".utf8) : queuedResponses.removeFirst()
        }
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
