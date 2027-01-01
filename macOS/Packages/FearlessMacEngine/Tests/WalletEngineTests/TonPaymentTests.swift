import CryptoKit
import Foundation
import TonSwift
import WalletCore
import XCTest
@testable import WalletEngine

/// Comments on TON payments, and payments of TON tokens.
final class TonPaymentTests: XCTestCase {
    private typealias Stub = TonLedgerStub
    private let chain = TonNetwork.mainnet.chainID
    private var ledger: TonLedgerStub!
    private var network: NetworkServices!
    private var wallet: WalletID!

    override func setUp() async throws { try await start() }
    override func tearDownWithError() throws { try removeStorage(ledger.directory) }

    private func start() async throws {
        ledger = TonLedgerStub()
        network = ledger.network()
        wallet = try await ledger.makeWallet()
    }

    private func toncoin(_ units: String = "250000000", comment: String? = nil, to recipient: String = Stub.friendly(Stub.recipient)) throws -> TransferRequest {
        try TransferRequest(walletID: wallet, assetID: .native(chain), recipient: recipient, amount: XCTUnwrap(TokenAmount(units: units, decimals: 9)), comment: comment)
    }

    private func jetton(_ units: String, decimals: Int = 6, master: String = Stub.usdt, comment: String? = nil, to recipient: String = Stub.friendly(Stub.recipient)) throws -> TransferRequest {
        try TransferRequest(walletID: wallet, assetID: AssetID(chainID: chain, key: "jetton:" + master), recipient: recipient,
                            amount: XCTUnwrap(TokenAmount(units: units, decimals: decimals)), comment: comment)
    }

    private func send(_ request: TransferRequest) async throws -> [TransferProgress] {
        var stages: [TransferProgress] = []
        for try await stage in try await network.submit(request, approval: .password(ledger.password)) { stages.append(stage) }
        return stages
    }

    // MARK: Comments

    func testACommentIsSentSignedAndRecorded() async throws {
        let request = try toncoin(comment: "  104857 Ünï ✓ ")
        let prepared = await network.prepare(request)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        let stages = try await send(request)
        XCTAssertEqual(stages.last, .finalized)
        let boc = try XCTUnwrap(ledger.state.value.sent.first), order = try Stub.order(boc)
        XCTAssertEqual(order.comment, "104857 Ünï ✓")
        XCTAssertEqual(order.value, 250_000_000)
        XCTAssertEqual(order.to, Stub.recipient)
        let signed = try TonTransferTransactionBuilder.inspectSignedMessage(boc)
        let key = try await Data(hexStringSSF: ledger.store.tonAccount(for: wallet).publicKey)
        XCTAssertTrue(try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(signed.signature, for: Data(hexStringSSF: signed.signingPayloadHashHex)))
        let row = try await ledger.store.localActivity(wallet).first
        XCTAssertEqual(row?.comment, "104857 Ünï ✓")
        XCTAssertEqual(row?.status, .success)
        XCTAssertEqual(row?.fee?.units, "400100")
    }

    func testARecipientThatNeedsACommentGetsOneOrNothing() async throws {
        ledger.state.mutate { $0.accounts[Stub.recipient]?.needsMemo = true }
        for comment in [nil, "", "   "] {
            let prepared = await network.prepare(try toncoin(comment: comment))
            guard case let .comment(text)? = prepared.issues.first, prepared.issues.count == 1 else { return XCTFail("\(prepared.issues)") }
            XCTAssertTrue(text.contains("needs a comment"), text)
            XCTAssertFalse(prepared.canSubmit)
            XCTAssertNotNil(prepared.maxSendable)
            do { _ = try await send(toncoin(comment: comment)); XCTFail("Sent without the comment") } catch {}
        }
        let token = await network.prepare(try jetton("1000000"))
        guard case .comment? = token.issues.first else { return XCTFail("\(token.issues)") }
        XCTAssertTrue(ledger.state.value.sent.isEmpty)
        let stages = try await { let request = try toncoin(comment: "104857"); _ = await network.prepare(request); return try await send(request) }()
        XCTAssertEqual(stages.last, .finalized)
    }

    func testCommentsThatCannotBeSentAreRefused() async throws {
        for comment in [String(repeating: "a", count: 124), String(repeating: "é", count: 62), "one\ntwo", "hidden\u{200B}text", "left\u{202E}right"] {
            let prepared = await network.prepare(try toncoin(comment: comment))
            guard case .comment? = prepared.issues.first else { XCTFail("Accepted \(comment.debugDescription): \(prepared.issues)"); continue }
            XCTAssertFalse(prepared.canSubmit)
        }
        let longest = await network.prepare(try toncoin(comment: " " + String(repeating: "é", count: 61) + "a "))
        XCTAssertTrue(longest.canSubmit, "\(longest.issues)")
        XCTAssertEqual(try Stub.order(XCTUnwrap(ledger.state.value.quoted.last)).comment?.utf8.count, 123)
    }

    /// Taking only the address out of a link would drop the comment that an exchange needs.
    func testAPaymentLinkIsRefusedWithAClearMessage() async throws {
        let address = Stub.friendly(Stub.recipient)
        for link in ["ton://transfer/\(address)?amount=1000000000&text=104857", "TON://transfer/\(address)", "https://app.tonkeeper.com/transfer/\(address)?text=104857"] {
            guard case let .invalid(reason) = await network.validateRecipient(link, on: chain) else { XCTFail("Accepted \(link)"); continue }
            XCTAssertTrue(reason.contains("Payment links are not supported") && reason.contains("memo"), reason)
            let prepared = await network.prepare(try toncoin(to: link))
            XCTAssertFalse(prepared.canSubmit)
        }
        guard case .valid = await network.validateRecipient(address, on: chain) else { return XCTFail("Refused an address") }
    }

    func testOnlyTheReviewedPaymentIsSent() async throws {
        let other = Stub.account(0x21)
        ledger.state.mutate { $0.accounts[other] = .init(balance: 1) }
        _ = await network.prepare(try toncoin(comment: "1"))
        for changed in try [toncoin(comment: "2"), toncoin(), toncoin("250000001", comment: "1"), toncoin(comment: "1", to: Stub.friendly(other)), jetton("1000000", comment: "1")] {
            do { _ = try await send(changed); XCTFail("Sent a payment that was not reviewed") } catch {}
        }
        XCTAssertTrue(ledger.state.value.sent.isEmpty)
    }

    /// Chrome once sent a fixed text with every payment. An empty field sends an empty body.
    func testWithoutACommentNothingIsAdded() async throws {
        for comment in [nil, "", "  \n"] {
            let request = try toncoin(comment: comment)
            _ = await network.prepare(request)
            _ = try await send(request)
            let boc = try XCTUnwrap(ledger.state.value.sent.last), order = try Stub.order(boc)
            XCTAssertNil(order.comment)
            XCTAssertEqual(order.bodyBits, 0)
            XCTAssertEqual(order.bodyRefs, 0)
            let row = try await ledger.store.localActivity(wallet).first { $0.status == .success }
            XCTAssertNil(row?.comment)
            await network.userSawReceipt(try Stub.messageHash(boc), on: chain)
            ledger.state.mutate { $0.sequence += 1 }
        }
        let token = try jetton("1000000")
        _ = await network.prepare(token)
        _ = try await send(token)
        let order = try Stub.order(XCTUnwrap(ledger.state.value.sent.last))
        XCTAssertNil(order.comment)
        XCTAssertEqual(order.jetton?.forward, "1")
        XCTAssertEqual(order.bodyRefs, 0)
    }

    func testTheWholeBalanceCanBeSentAfterARead() async throws {
        let draft = await network.prepare(try toncoin("0"))
        let most = try XCTUnwrap(draft.maxSendable)
        // 1% of the fee stays behind for the rent of the time that the review takes.
        XCTAssertEqual(most.units, String(2_000_000_000 - 400_100 - 4001))
        let request = try toncoin(most.units)
        let prepared = await network.prepare(request)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        let above = await network.prepare(try toncoin(String(2_000_000_000 - 400_100 - 4000)))
        guard case .insufficientBalanceForFee? = above.issues.first else { return XCTFail("\(above.issues)") }
        ledger.state.mutate { $0.fee += 4001 }
        let stages = try await send(request)
        XCTAssertEqual(stages.last, .finalized)
    }

    func testTheTotalMustStillFitTheBalanceAfterTheReview() async throws {
        let request = try toncoin("1999000000")
        let prepared = await network.prepare(request)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        ledger.state.mutate { $0.accounts[Stub.owner]?.balance = 1_999_400_099 }
        do { _ = try await send(request); XCTFail("Sent more than the balance covers") } catch {}
        XCTAssertTrue(ledger.state.value.sent.isEmpty)
    }

    /// Storage rent grows by the second. Before this fix a review that took some seconds could not be approved.
    func testTheFeeMayGrowALittleDuringTheReview() async throws {
        let request = try toncoin()
        _ = await network.prepare(request)
        ledger.state.mutate { $0.fee += 5000 }
        do { _ = try await send(request); XCTFail("Accepted a fee more than 1% above the reviewed one") } catch {}
        XCTAssertTrue(ledger.state.value.sent.isEmpty)
        ledger.state.mutate { $0.fee -= 5000 }
        _ = await network.prepare(request)
        ledger.state.mutate { $0.fee += 12 }
        let stages = try await send(request)
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertTrue(TonPayment.accepts(390_000, reviewed: 400_100))
        XCTAssertFalse(TonPayment.accepts(404_102, reviewed: 400_100))
    }

    // MARK: Tokens

    /// The attached TON is an amount of TON. It has no link to the decimals of the token.
    func testTokensOfSixAndNineDecimalsCarryTheSameTON() async throws {
        let nine = Stub.account(9)
        ledger.state.mutate { $0.jettons[nine] = .init(name: "Nine", symbol: "NINE", decimals: 9, verification: "none", held: [Stub.owner: "5000000000"]) }
        _ = await network.heldTokens(of: wallet, on: chain)
        for (master, decimals, units, symbol) in [(Stub.usdt, 6, "2500000", "USD₮"), (nine, 9, "2500000000", "NINE")] {
            let request = try jetton(units, decimals: decimals, master: master, comment: "Rent")
            let prepared = await network.prepare(request)
            XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
            XCTAssertEqual(prepared.fee?.assetID, .native(chain))
            XCTAssertEqual(prepared.fee?.attached?.units, "100000000")
            // 400000 + 100 for the wallet's own transaction, 2000000 used by the token's contracts, 60 for the change.
            XCTAssertEqual(prepared.fee?.amount.units, "2400160")
            ledger.state.mutate { $0.sent = [] }
            let stages = try await send(request)
            XCTAssertEqual(stages.last, .finalized)
            let order = try Stub.order(XCTUnwrap(ledger.state.value.sent.first))
            XCTAssertEqual(order.value, 100_000_000)
            XCTAssertEqual(order.to, Stub.holder(Stub.owner, master))
            XCTAssertTrue(order.bounce)
            XCTAssertEqual(order.comment, "Rent")
            XCTAssertEqual(order.jetton?.units, units)
            XCTAssertEqual(order.jetton?.recipient, Stub.recipient)
            XCTAssertEqual(order.jetton?.response, Stub.owner)
            XCTAssertEqual(order.jetton?.forward, "1")
            let rows = try await ledger.store.localActivity(wallet), row = try XCTUnwrap(rows.first { $0.assetID == request.assetID })
            XCTAssertEqual(row.assetID, request.assetID)
            XCTAssertEqual(row.amount.plainString, "2.5")
            XCTAssertEqual(row.assetSymbol, symbol == "NINE" ? "NINE" : nil)
            XCTAssertEqual(row.status, .success)
            XCTAssertEqual(row.fee?.units, "2400160")
            await network.userSawReceipt(try XCTUnwrap(row.hash), on: chain)
            ledger.state.mutate { $0.sequence += 1 }
        }
    }

    func testAWalletWithLittleTONAttachesLessAndOneWithTooLittleIsTold() async throws {
        ledger.state.mutate { $0.accounts[Stub.owner]?.balance = 60_000_000 }
        let small = await network.prepare(try jetton("1000000"))
        XCTAssertTrue(small.canSubmit, "\(small.issues)")
        XCTAssertEqual(small.fee?.attached?.units, "50000000")
        try await start()
        ledger.state.mutate { $0.accounts[Stub.owner]?.balance = 54_999_999 }
        let none = await network.prepare(try jetton("1000000"))
        XCTAssertEqual(none.issues, [.insufficientBalanceForFee(fee: try XCTUnwrap(TokenAmount(units: "55000000", decimals: 9)))])
        XCTAssertFalse(none.canSubmit)
        XCTAssertTrue(ledger.state.value.quoted.isEmpty)
    }

    func testAmountsAboveTheTokenBalanceAndEmptyDrafts() async throws {
        let above = await network.prepare(try jetton("12500001"))
        XCTAssertEqual(above.issues, [.insufficientBalance(available: try XCTUnwrap(TokenAmount(units: "12500000", decimals: 6)))])
        let draft = await network.prepare(try jetton("0"))
        XCTAssertEqual(draft.issues, [.amountIsZero])
        XCTAssertEqual(draft.maxSendable?.units, "12500000")
        XCTAssertNotNil(draft.fee)
        let all = await network.prepare(try jetton("12500000"))
        XCTAssertTrue(all.canSubmit, "\(all.issues)")
        let wrongDecimals = await network.prepare(try jetton("1000", decimals: 9))
        XCTAssertEqual(wrongDecimals.issues, [.unsupportedAsset])
        let unknown = await network.prepare(try jetton("1", master: Stub.account(0x44)))
        XCTAssertEqual(unknown.issues, [.unsupportedAsset])
    }

    func testAPaymentThatTheTestRunRefusesIsNeverSigned() async throws {
        for outcome in [Stub.Outcome.refusedBySender, .refusedByRecipient, .noNotice] {
            try await start()
            ledger.state.mutate { $0.outcome = outcome }
            let prepared = await network.prepare(try jetton("1000000"))
            XCTAssertFalse(prepared.canSubmit, "\(outcome)")
            guard case .network? = prepared.issues.first else { XCTFail("\(outcome): \(prepared.issues)"); continue }
            do { _ = try await send(jetton("1000000")); XCTFail("\(outcome)") } catch {}
            XCTAssertTrue(ledger.state.value.sent.isEmpty)
        }
    }

    func testTheTokensPlaceIsAskedFromItsMasterContract() async throws {
        ledger.state.mutate { $0.walletOverride = Stub.account(0x66) }
        let prepared = await network.prepare(try jetton("1000000"))
        XCTAssertFalse(prepared.canSubmit)
        XCTAssertTrue(ledger.state.value.quoted.isEmpty)
        XCTAssertEqual(ledger.count("/methods/get_wallet_address?args=" + Stub.owner), 1)
    }

    func testTokensAreNotSentToTokenContractsOrReportedAddresses() async throws {
        ledger.state.mutate { $0.accounts[Stub.recipient]?.interfaces = ["jetton_wallet_governed"] }
        let contract = await network.prepare(try jetton("1000000"))
        guard case let .invalidRecipient(text)? = contract.issues.first else { return XCTFail("\(contract.issues)") }
        XCTAssertTrue(text.contains("token contract"))
        try await start()
        ledger.state.mutate { $0.accounts[Stub.recipient]?.isScam = true }
        let reported = await network.prepare(try jetton("1000000"))
        guard case .invalidRecipient? = reported.issues.first else { return XCTFail("\(reported.issues)") }
        let own = await network.prepare(try jetton("1000000", to: Stub.friendly(Stub.owner)))
        XCTAssertEqual(own.issues, [.recipientIsSender])
    }

    /// The first payment changes the balance and the wallet's number. The next draft must not use what was read before it landed.
    func testASecondPaymentStartsFromWhatTheFirstLeft() async throws {
        let first = try toncoin(), second = try toncoin("100000000")
        _ = await network.prepare(first)
        ledger.state.mutate { $0.landed = false }
        let network = network!, ledger = ledger!
        for try await stage in try await network.submit(first, approval: .password(ledger.password)) {
            guard case .broadcast = stage else { continue }
            ledger.state.mutate { $0.sequence += 1; $0.accounts[Stub.owner]?.balance = 1_749_600_000; $0.landed = true }
        }
        await network.userSawReceipt(try Stub.messageHash(XCTUnwrap(ledger.state.value.sent.first)), on: chain)
        let prepared = await network.prepare(second)
        XCTAssertTrue(prepared.canSubmit, "\(prepared.issues)")
        // The new balance less the fee of 400100 and one percent of it.
        XCTAssertEqual(prepared.maxSendable?.units, "1749195899")
        let stages = try await send(second)
        XCTAssertEqual(stages.last, .finalized)
        XCTAssertEqual(ledger.state.value.sent.count, 2)
    }

    func testATokenPaymentThatCameBackIsAFailure() async throws {
        let request = try jetton("1000000")
        _ = await network.prepare(request)
        ledger.state.mutate { $0.landed = false }
        let network = network!, ledger = ledger!
        let stream = try await network.submit(request, approval: .password(ledger.password))
        var last: TransferProgress?
        for try await stage in stream {
            last = stage
            if case .broadcast = stage { ledger.state.mutate { $0.outcome = .refusedByRecipient; $0.landed = true } }
        }
        guard case let .failed(reason)? = last else { return XCTFail("\(String(describing: last))") }
        XCTAssertTrue(reason.contains("came back"), reason)
        let row = try await ledger.store.localActivity(wallet).first
        XCTAssertEqual(row?.status, .failed)
    }

    func testAnUnfinishedTokenPaymentStaysPendingAndHoldsTheAccount() async throws {
        let request = try jetton("1000000")
        _ = await network.prepare(request)
        ledger.state.mutate { $0.landed = false }
        var last: TransferProgress?
        for try await stage in try await network.submit(request, approval: .password(ledger.password)) { last = stage }
        guard case .outcomeUnknown? = last else { return XCTFail("\(String(describing: last))") }
        let native = try toncoin()
        _ = await network.prepare(native)
        do { _ = try await send(native); XCTFail("Paid while the token payment could still land") } catch { XCTAssertNotNil(Stop(error)) }
        XCTAssertEqual(ledger.state.value.sent.count, 1)
        ledger.state.mutate { $0.landed = true }
        await network.reconcile(try await ledger.store.localTransfers())
        let row = try await ledger.store.localActivity(wallet).first
        XCTAssertEqual(row?.status, .success)
    }

    func testTheOrderMatchesTheSharedBuilderBitForBit() throws {
        let key = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let sender = try WalletV4R2(publicKey: key).address().toRaw()
        for comment in [nil, "104857", String(repeating: "Ω", count: 128)] {
            let request = try TonJettonPayment.request(master: Stub.usdt, wallet: Stub.account(7), publicKey: key, sender: sender, recipient: Stub.recipient, units: "340282366920938463463374607431768211",
                                                       attached: 50_000_000, comment: comment, sequence: 3, includeStateInit: false, validUntil: 2_000_000_000)
            let details = try TonJettonTransferDetails(masterAddress: Stub.usdt, recipientAddress: Stub.recipient, amount: "340282366920938463463374607431768211")
            XCTAssertEqual(request.tonConnect?.messages.first?.payloadHashHex,
                           try TonTransferTransactionBuilder.messageBodyHashHex(comment: comment, jetton: details, senderAddress: sender))
            XCTAssertEqual(request.amountNanotons, "50000000")
        }
    }
}
