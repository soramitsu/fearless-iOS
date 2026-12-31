@testable import fearless
import HTTPTypes
import OpenAPIRuntime
import TonAPI
import TonSwift
import XCTest

/// The TON client against answers that tonapi.io really gave (`TonLiveAnswers`). Answers written by hand had hidden
/// that the service lists delivered messages in the child transactions only and leaves an empty message body out.
final class TonLiveAnswerTests: XCTestCase {
    private static let emulated: [(name: String, answer: TonLiveAnswer)] = [
        ("plain transfer", TonLiveAnswers.plain), ("transfer with a comment", TonLiveAnswers.comment),
        ("jetton transfer", TonLiveAnswers.jetton), ("first transfer of a new wallet", TonLiveAnswers.firstSend)
    ]

    // MARK: - Fee parity

    func testTheAppSignsExactlyTheMessageThatWasEmulated() throws {
        for (name, answer) in Self.emulated {
            let message = try TonTransferTransactionBuilder.buildForFeeEstimation(
                request: request(answer), publicKey: XCTUnwrap(Data(hex: answer.publicKey)), now: answer.validUntil - 120
            )
            XCTAssertEqual(try TonSwift.Address.parse(message.walletAddress).toRaw(), answer.wallet, name)
            XCTAssertEqual(message.signingPayloadHashHex, answer.payloadHash, name)
            XCTAssertEqual(message.includesStateInit, answer.sequenceNumber == 0, name)
        }
    }

    func testAnUnsignedPreviewIsAcceptedWithTheWholeCostToTheSender() async throws {
        for (name, answer) in Self.emulated {
            let result = try await remote(answer.answer).emulateUnsigned(
                message: unsigned(answer), intent: intent(answer)
            )
            XCTAssertTrue(result.accepted, name)
            XCTAssertEqual(result.totalFeeNanotons, answer.cost, name)
        }
    }

    func testTheSignedCheckAcceptsTheSameAnswerWithTheSameCost() async throws {
        for (name, answer) in Self.emulated {
            let result = try await remote(reviewed(answer)).emulateSigned(message: signed(answer), intent: intent(answer))
            XCTAssertTrue(result.accepted, name)
            XCTAssertEqual(result.totalFeeNanotons, answer.cost, name)
        }
    }

    func testTheCostIsWhatTheServiceSaysTheAccountLoses() throws {
        for (name, answer) in Self.emulated where answer.jettonAmount == nil {
            let event = try XCTUnwrap(object(answer.review)["event"] as? [String: Any])
            XCTAssertEqual((event["extra"] as? NSNumber)?.int64Value, -Int64(answer.cost), name)
        }
    }

    func testAnAnswerForAnotherTransferIsRefused() async throws {
        let plain = TonLiveAnswers.plain
        let changed: [(String, String, String)] = [
            ("amount", "\"value\":50000000", "\"value\":50000001"),
            ("recipient", "0d0db1e0b998d65ea677758f7e3eddcfe9b85b6ad5d2c07669985764d1361b9b", String(repeating: "17", count: 32)),
            ("number of actions", "\"total_actions\":1", "\"total_actions\":2"),
            ("skipped action", "\"skipped_actions\":0", "\"skipped_actions\":1"),
            ("sender's wallet", "wallet_v4r2", "wallet_v5r1")
        ]
        for (name, old, new) in changed {
            XCTAssertTrue(plain.answer.contains(old), name)
            let result = try await remote(plain.answer.replacingOccurrences(of: old, with: new)).emulateUnsigned(
                message: unsigned(plain), intent: intent(plain)
            )
            XCTAssertFalse(result.accepted, name)
        }
        // A message without a body is a plain transfer only: it must not pass for one that should carry a comment.
        let comment = TonLiveAnswers.comment
        let body = try XCTUnwrap(deliveredBody(comment.answer))
        let bodyless = comment.answer.replacingOccurrences(of: "\"raw_body\":\"\(body)\",", with: "")
            .replacingOccurrences(of: ",\"raw_body\":\"\(body)\"", with: "")
        XCTAssertNotEqual(bodyless, comment.answer)
        let result = try await remote(bodyless).emulateUnsigned(message: unsigned(comment), intent: intent(comment))
        XCTAssertFalse(result.accepted)
    }

    /// A wallet that is asked for more than it holds reports success, sends nothing and pays the fee: that is how
    /// tonapi.io answered for the whole balance of a public wallet on 31 December 2026.
    func testAMessageThatTheWalletDropsIsRefused() async throws {
        let plain = TonLiveAnswers.plain
        var answer = try object(plain.answer)
        XCTAssertEqual((answer["children"] as? [Any])?.count, 1)
        answer["children"] = [Any]()
        let dropped = try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: answer), encoding: .utf8))
        let result = try await remote(dropped).emulateUnsigned(message: unsigned(plain), intent: intent(plain))
        XCTAssertFalse(result.accepted)
    }

    func testTheLargestPaymentLeavesRoomForTheFee() {
        let amount = { (balance: String, fee: String?) in
            TonSendReserve.amount(balance: Decimal(string: balance)!, fee: fee.flatMap { Decimal(string: $0) })
        }
        XCTAssertEqual(amount("75.351345026", nil), Decimal(string: "0.01"))
        XCTAssertEqual(amount("0.004", nil), Decimal(string: "0.002"), "A small balance can still get a quote")
        XCTAssertEqual(amount("0", nil), 0)
        XCTAssertEqual(amount("-1", nil), 0)
        XCTAssertEqual(amount("75.351345026", "0.000389823"), Decimal(string: "0.000409823"))
        // The smallest and the largest amount that a wallet sends differ by eight bytes, 533 nanotons each, and the first
        // payment of a new account, the dearest kind, may cost a hundredth more when it is signed.
        let growth = 903_715 / TonTransferFeeQuote.maximumFeeIncreaseDivisor
        XCTAssertGreaterThan(TonSendReserve.margin * 1_000_000_000, Decimal(8 * 533 + growth))
    }

    func testAnswersThatWereRefusedForAnotherKindOfTransferStayRefused() async throws {
        for (name, answer) in Self.emulated.dropFirst() {
            let result = try await remote(answer.answer).emulateUnsigned(
                message: unsigned(answer), intent: intent(TonLiveAnswers.plain)
            )
            XCTAssertFalse(result.accepted, name)
        }
    }

    // MARK: - Confirmation

    func testSettledTransfersAreConfirmed() async throws {
        for (name, answer) in [
            ("plain", TonLiveAnswers.settledPlain), ("comment", TonLiveAnswers.settledComment),
            ("first send", TonLiveAnswers.settledFirstSend)
        ] {
            let result = try await remote(answer.answer).reconcile(message: signed(answer), intent: intent(answer))
            XCTAssertEqual(result, .confirmed, name)
        }
    }

    func testASettledTransferNeverConfirmsAnother() async throws {
        let plain = TonLiveAnswers.settledPlain
        for other in [TonLiveAnswers.settledComment, TonLiveAnswers.settledFirstSend] {
            do {
                let result = try await remote(other.answer).reconcile(message: signed(plain), intent: intent(plain))
                XCTFail("Another transfer was taken for this one: \(result)")
            } catch {
                XCTAssertEqual(error as? TonTransferRemoteError, .transferNotAccepted)
            }
        }
    }

    // MARK: - Proof that a message was not used

    func testTheSequenceNumberIsReadFromTheAccountInTheNamedBlock() async throws {
        let used = try sender(TonLiveAnswers.usedAccount, publicKey: Self.usedAccountKey(), isFirst: false)
        let fresh = signed(TonLiveAnswers.firstSend)
        let block = "(-1,8000000000000000,115297426," +
            "2df150cc56584cfcb4622be84fadcc32c62d0e56b9bc35d76bae34b0ea2af1c3," +
            "e736b2e2cca745ba3fc570f60fe0335c75d1fff04b4de2ba76f28bba2c82643e)"

        for (message, state, expected) in [
            (used, TonLiveAnswers.usedAccountState, UInt64(17717)),
            (fresh, TonLiveAnswers.unusedAccountState, 0)
        ] {
            let transport = TonLiveTransport(answers: [
                "getBlockchainMasterchainHead": TonLiveAnswers.masterchainHead, "getRawAccountState": state
            ])
            let number = try await client(transport).sequenceNumber(ofSenderOf: message, inBlockAfter: Self.headTime - 1)
            XCTAssertEqual(number, expected)
            XCTAssertTrue(
                try XCTUnwrap(transport.paths.last?.removingPercentEncoding).contains(block),
                "The state must be read at the block that was named: \(transport.paths)"
            )
        }
    }

    func testABlockThatIsNotNewerThanTheMessageProvesNothing() async throws {
        let transport = TonLiveTransport(answers: ["getBlockchainMasterchainHead": TonLiveAnswers.masterchainHead])
        let number = try await client(transport).sequenceNumber(
            ofSenderOf: signed(TonLiveAnswers.firstSend), inBlockAfter: Self.headTime
        )
        XCTAssertNil(number)
        XCTAssertEqual(transport.paths.count, 1, "The account is not even read")
    }

    func testAStateThatDoesNotProveTheSequenceNumberIsRefused() async throws {
        let used = try sender(TonLiveAnswers.usedAccount, publicKey: Self.usedAccountKey(), isFirst: false)
        let stranger = try sender(TonLiveAnswers.usedAccount, publicKey: Data(repeating: 7, count: 32), isFirst: false)
        let otherBlock = TonLiveAnswers.usedAccountState.replacingOccurrences(of: "115297426", with: "115297425")
        for (name, message, state) in [
            ("another block", used, otherBlock),
            ("another wallet's key", stranger, TonLiveAnswers.usedAccountState),
            ("an account that a used wallet can't have", used, TonLiveAnswers.unusedAccountState),
            ("no account for a used wallet", used, TonLiveAnswers.emptyAccountState),
            ("no account for a wallet that held TON", signed(TonLiveAnswers.firstSend), TonLiveAnswers.emptyAccountState)
        ] {
            let transport = TonLiveTransport(answers: [
                "getBlockchainMasterchainHead": TonLiveAnswers.masterchainHead, "getRawAccountState": state
            ])
            do {
                let number = try await client(transport).sequenceNumber(ofSenderOf: message, inBlockAfter: Self.headTime - 1)
                XCTFail("\(name) gave \(String(describing: number))")
            } catch {
                XCTAssertEqual(error as? TonTransferRemoteError, .unsupportedAccountState, name)
            }
        }
    }

    // MARK: - Rent between the quote and the signed check

    func testAQuoteCoversTheRentThatGrowsBeforeItIsSigned() async throws {
        let wallet = try TonHeldWallet()
        let quote = try await wallet.service().quote(wallet.payment())
        let most = quote.feeNanotons + quote.feeNanotons / 100
        XCTAssertGreaterThan(most, quote.feeNanotons + 3)
        XCTAssertTrue(quote.covers(signedFeeNanotons: quote.feeNanotons))
        XCTAssertTrue(quote.covers(signedFeeNanotons: quote.feeNanotons - 1), "Paying less than shown needs no new review")
        XCTAssertTrue(quote.covers(signedFeeNanotons: quote.feeNanotons + 3), "Measured: 2 or 3 nanotons in 50 seconds")
        XCTAssertTrue(quote.covers(signedFeeNanotons: most))
        XCTAssertFalse(quote.covers(signedFeeNanotons: most + 1))
        XCTAssertFalse(quote.covers(signedFeeNanotons: .max))
        XCTAssertFalse(quote.covers(signedFeeNanotons: 0))
        XCTAssertFalse(quote.covers(signedFeeNanotons: nil))
    }

    // MARK: - Live, read-only, on request

    /// Set TON_LIVE_CHECK=1 (as TEST_RUNNER_TON_LIVE_CHECK for xcodebuild) to ask the real service about a public wallet.
    /// Nothing is signed with a key or broadcast.
    func testLiveQuoteForAPublicWallet() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["TON_LIVE_CHECK"] == "1", "Only on request")
        let answer = TonLiveAnswers.comment
        // Without a key the service takes one request a second.
        let live = TonAPIRemoteClient(
            client: TonAPIClientFactory(tonAPIURL: TonAPIClientFactory.canonicalAuthenticatedOrigin, token: "").tonAPIClient()
        )
        let state = try await live.walletState(address: answer.wallet)
        XCTAssertTrue(state.isInitialized)
        let now = UInt64(Date().timeIntervalSince1970)
        for comment in [nil, "Fearless fee check"] as [String?] {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let transfer = TonNativeEstimateRequest(
                asset: .nativeTon, network: .mainnet, publicKey: try XCTUnwrap(Data(hex: answer.publicKey)),
                senderAddress: answer.wallet, recipientAddress: answer.recipient, amountNanotons: "50000000",
                bounce: false, comment: comment
            )
            let message = try TonTransferTransactionBuilder.buildForFeeEstimation(
                request: TonTransferTransactionRequest(
                    senderAddress: answer.wallet, recipientAddress: answer.recipient, amountNanotons: "50000000",
                    sequenceNumber: state.sequenceNumber, includeStateInit: false, validUntil: now + 120,
                    bounce: false, comment: comment
                ),
                publicKey: try XCTUnwrap(Data(hex: answer.publicKey)), now: now
            )
            let result = try await live.emulateUnsigned(message: message, intent: TonEmulationIntent(request: transfer))
            XCTAssertTrue(result.accepted)
            print("TON live quote, comment \(comment ?? "none"): \(result.totalFeeNanotons ?? 0) nanotons")
        }
    }

    // MARK: - Helpers

    private static let headTime: UInt64 = 1_798_682_860

    /// The key that the recorded state holds for the used account: 32 bytes behind the sequence number and wallet ID.
    private static func usedAccountKey() throws -> Data {
        let state = try XCTUnwrap(
            (JSONSerialization.jsonObject(with: Data(TonLiveAnswers.usedAccountState.utf8)) as? [String: Any])?["state"] as? String
        )
        let root = try XCTUnwrap(Cell.fromBoc(src: XCTUnwrap(Data(hex: state))).first)
        var key: Data?
        func visit(_ cell: Cell) throws {
            if cell.bits.length == 321 {
                let slice = try cell.beginParse()
                _ = try slice.loadUint(bits: 32)
                _ = try slice.loadUint(bits: 32)
                key = try slice.loadBytes(32)
            }
            try cell.refs.forEach(visit)
        }
        try visit(root)
        return try XCTUnwrap(key)
    }

    private func sender(_ address: String, publicKey: Data, isFirst: Bool) throws -> TonSignedExternalMessage {
        TonSignedExternalMessage(
            boc: Data(), bocBase64: "", messageHashHex: "", signingPayloadHashHex: "", publicKey: publicKey,
            walletAddress: address, sequenceNumber: 0, validUntil: Self.headTime - 1, includesStateInit: isFirst
        )
    }

    private func jetton(_ answer: TonLiveAnswer) throws -> TonJettonTransferDetails? {
        guard let recipient = answer.jettonRecipient, let amount = answer.jettonAmount else { return nil }
        return try TonJettonTransferDetails(
            masterAddress: "0:b113a994b5024a16719f69139328eb759596c38a25f59028b146fecdc3621dfe",
            recipientAddress: recipient, amount: amount
        )
    }

    private func asset(_ jetton: TonJettonTransferDetails?) -> TonTransferAsset {
        jetton.map { .jetton(masterAddress: $0.masterAddress) } ?? .nativeTon
    }

    private func request(_ answer: TonLiveAnswer) throws -> TonTransferTransactionRequest {
        let jetton = try jetton(answer)
        return TonTransferTransactionRequest(
            asset: asset(jetton), senderAddress: answer.wallet, recipientAddress: answer.recipient,
            amountNanotons: answer.amount, sequenceNumber: answer.sequenceNumber, includeStateInit: nil,
            validUntil: answer.validUntil, bounce: answer.bounce, comment: answer.comment, jetton: jetton
        )
    }

    private func estimate(_ answer: TonLiveAnswer) throws -> TonNativeEstimateRequest {
        let jetton = try jetton(answer)
        return TonNativeEstimateRequest(
            asset: asset(jetton), network: .mainnet, publicKey: Data(repeating: 1, count: 32),
            senderAddress: answer.wallet, recipientAddress: answer.recipient, amountNanotons: answer.amount,
            bounce: answer.bounce, comment: answer.comment, jetton: jetton
        )
    }

    private func intent(_ answer: TonLiveAnswer) throws -> TonEmulationIntent {
        try TonEmulationIntent(request: estimate(answer))
    }

    private func unsigned(_ answer: TonLiveAnswer) throws -> TonUnsignedEmulationMessage {
        TonUnsignedEmulationMessage(
            boc: try XCTUnwrap(Data(base64Encoded: answer.boc)), bocBase64: answer.boc,
            messageHashHex: answer.messageHash, signingPayloadHashHex: answer.payloadHash,
            publicKey: Data(hex: answer.publicKey) ?? Data(), walletAddress: answer.wallet,
            sequenceNumber: answer.sequenceNumber, validUntil: answer.validUntil,
            includesStateInit: answer.sequenceNumber == 0
        )
    }

    private func signed(_ answer: TonLiveAnswer) -> TonSignedExternalMessage {
        TonSignedExternalMessage(
            boc: Data(base64Encoded: answer.boc) ?? Data(), bocBase64: answer.boc,
            messageHashHex: answer.messageHash, signingPayloadHashHex: answer.payloadHash,
            publicKey: Data(hex: answer.publicKey) ?? Data(), walletAddress: answer.wallet,
            sequenceNumber: answer.sequenceNumber, validUntil: answer.validUntil,
            includesStateInit: answer.sequenceNumber == 0
        )
    }

    private func object(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    /// The answer to a signed check: the same trace with the service's own review of it.
    private func reviewed(_ answer: TonLiveAnswer) throws -> String {
        var review = try object(answer.review)
        review["trace"] = try object(answer.answer)
        return try String(data: JSONSerialization.data(withJSONObject: review), encoding: .utf8) ?? ""
    }

    private func deliveredBody(_ answer: String) throws -> String? {
        let child = (try object(answer)["children"] as? [[String: Any]])?.first?["transaction"] as? [String: Any]
        return (child?["in_msg"] as? [String: Any])?["raw_body"] as? String
    }

    private func remote(_ answer: String) throws -> TonAPIRemoteClient {
        try client(TonLiveTransport(answers: [
            "emulateMessageToTrace": answer, "emulateMessageToWallet": answer, "getBlockchainTransactionByMessageHash": answer
        ]))
    }

    private func client(_ transport: TonLiveTransport) throws -> TonAPIRemoteClient {
        try TonAPIRemoteClient(trustedTestClient: Client(
            serverURL: XCTUnwrap(URL(string: "https://ton-api-fixture.invalid")), transport: transport
        ))
    }
}

/// Answers each operation with recorded JSON and keeps the paths that were asked for.
final class TonLiveTransport: ClientTransport, @unchecked Sendable {
    private let answers: [String: String]
    private let lock = NSLock()
    private var asked: [String] = []

    init(answers: [String: String]) {
        self.answers = answers
    }

    var paths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    private func record(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        asked.append(path)
    }

    func send(
        _ request: HTTPRequest, body _: HTTPBody?, baseURL _: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        record(request.path ?? "")
        guard let answer = answers[operationID] else { throw URLError(.unsupportedURL) }
        var headers = HTTPFields()
        headers[.contentType] = "application/json"
        return (HTTPResponse(status: .ok, headerFields: headers), HTTPBody(Data(answer.utf8)))
    }
}
