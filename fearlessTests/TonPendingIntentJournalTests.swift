import CryptoKit
@testable import fearless
import SoraKeystore
import TonAPI
import TonSwift
import XCTest

final class TonPendingIntentJournalTests: XCTestCase {
    private static let now: UInt64 = 1_700_000_000
    private static let mnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
    private static let account = try! TonKeyDerivation.deriveAccount(mnemonic: mnemonic)
    private static let senderRaw = try! TonSwift.Address.parse(account.addressNonBounceable).toRaw()
    private static let recipientRaw = try! TonSwift.Address.parse(
        "EQAimhPwOYc5Z1JP_pddxo82SHOl67T0Lklw91pKtSX2Q094"
    ).toRaw()

    func testExtractedJournalValidationAcceptsEveryPersistedPhase() throws {
        for emulated in [false, true] {
            for confirmed in [false, true] {
                var pending = try makePending(emulated: emulated)
                pending.confirmed = confirmed
                let data = try TonPendingIntentJournalCodec.encode(pending)
                let decoded = try TonPendingIntentJournalCodec.decode(data, expectedSenderRaw: Self.senderRaw)
                XCTAssertEqual(decoded, pending)
                XCTAssertEqual(try TonPendingIntentJournalCodec.encode(decoded), data)
            }
        }
    }

    func testExtractedJournalPayloadValidationRejectsForeignSenderWithoutChangingBytes() throws {
        let original = try TonPendingIntentJournalCodec.encode(makePending(emulated: false))
        let before = original
        XCTAssertThrowsError(try TonPendingIntentJournalCodec.decode(original, expectedSenderRaw: Self.recipientRaw)) {
            XCTAssertEqual($0 as? TonPendingIntentJournalError, .corrupted)
        }
        XCTAssertEqual(original, before)
        XCTAssertNoThrow(try TonPendingIntentJournalCodec.decode(original, expectedSenderRaw: Self.senderRaw))
    }

    func testExtractedJournalRequestValidationRejectsForeignAssetTag() throws {
        let text = String(decoding: try TonPendingIntentJournalCodec.encode(makePending(emulated: false)), as: UTF8.self)
        let corrupted = replacing(text, "\"asset\":\"native-ton\"", with: "\"asset\":\"jetton\"")
        XCTAssertThrowsError(try TonPendingIntentJournalCodec.decode(corrupted, expectedSenderRaw: Self.senderRaw)) {
            XCTAssertEqual($0 as? TonPendingIntentJournalError, .corrupted)
        }
    }

    func testExtractedJournalSignatureValidationRejectsStructurallyValidUnsignedBearer() throws {
        let pending = try makePending(emulated: false)
        let text = String(decoding: try TonPendingIntentJournalCodec.encode(pending), as: UTF8.self)
        let corrupted = try replacingWithStructurallyValidInvalidSignature(text, pending: pending)
        XCTAssertThrowsError(try TonPendingIntentJournalCodec.decode(corrupted, expectedSenderRaw: Self.senderRaw)) {
            XCTAssertEqual($0 as? TonPendingIntentJournalError, .corrupted)
        }
    }

    func testVersionedJournalRoundTripRebuildsExactBearerWithoutSecrets() throws {
        let pending = try makePending(emulated: true)
        let inspection = try TonTransferTransactionBuilder.inspectSignedMessage(
            pending.message.boc
        )
        XCTAssertEqual(inspection.messageHashHex, pending.message.messageHashHex)
        XCTAssertEqual(
            inspection.signingPayloadHashHex,
            pending.message.signingPayloadHashHex
        )

        let encoded = try TonPendingIntentJournalCodec.encode(pending)
        let decoded = try TonPendingIntentJournalCodec.decode(
            encoded,
            expectedSenderRaw: Self.senderRaw
        )

        XCTAssertEqual(decoded, pending)
        XCTAssertEqual(
            pending.feeQuote?.quoteIDHex,
            "0eb547b83019bdb5d66d62e35bc31053c00cbd68ba80599e9af1ccddd17e6958"
        )
        XCTAssertEqual(
            Data(SHA256.hash(data: encoded)).map { String(format: "%02x", $0) }.joined(),
            "3238980e4f69c2fdd20fa2666a713771b4bec2ee4154255f154f827679a05067"
        )

        let legacyData = try legacyFoundation17Encoding(of: encoded)
        XCTAssertEqual(
            Data(SHA256.hash(data: legacyData)).map { String(format: "%02x", $0) }.joined(),
            "b3d3d3d094dd14e4990e20f2ae569af11c02c50d6d9269d773ff591d1cda4500"
        )
        XCTAssertEqual(
            try TonPendingIntentJournalCodec.decode(
                legacyData,
                expectedSenderRaw: Self.senderRaw
            ),
            pending
        )
        XCTAssertLessThanOrEqual(encoded.count, TonPendingIntentJournalCodec.maximumRecordBytes)
        let text = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertFalse(text.contains(Self.mnemonic))
        XCTAssertFalse(text.contains(Self.account.privateKey.base64EncodedString()))
        XCTAssertTrue(text.contains(pending.message.messageHashHex))
        XCTAssertTrue(text.contains(pending.feeQuote!.quoteIDHex))

        var confirmed = pending
        confirmed.confirmed = true
        let confirmedData = try TonPendingIntentJournalCodec.encode(confirmed)
        XCTAssertTrue(String(decoding: confirmedData, as: UTF8.self).contains("\"phase\":\"confirmed\""))
        XCTAssertEqual(
            try TonPendingIntentJournalCodec.decode(
                confirmedData,
                expectedSenderRaw: Self.senderRaw
            ),
            confirmed
        )
    }

    func testCodecRejectsNoncanonicalCorruptAndCrossSenderRecords() throws {
        let encoded = try TonPendingIntentJournalCodec.encode(makePending(emulated: false))
        let text = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        let messageHash = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )["signedMessageHashHex"] as! String
        let quoteID = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )["quoteIDHex"] as! String

        let corruptions: [Data] = [
            Data(),
            Data(repeating: 0x41, count: TonPendingIntentJournalCodec.maximumRecordBytes + 1),
            Data("not-json".utf8),
            Data((" " + text).utf8),
            replacing(
                text,
                "\"amountNanotons\":\"100000000\",\"asset\":\"native-ton\",\"bounce\":true",
                with: "\"amountNanotons\":\"100000000\",\"bounce\":true,\"asset\":\"native-ton\""
            ),
            replacing(text, "\"schemaVersion\":1", with: "\"schemaVersion\":2"),
            replacing(text, "\"possiblyExposed\"", with: "\"unknownPhase123\""),
            replacing(text, "\"native-ton\"", with: "\"jettonxxxx\""),
            replacing(text, "\"mainnet\"", with: "\"testnet\""),
            replacing(text, Self.senderRaw, with: Self.recipientRaw),
            replacing(text, "\"amountNanotons\":\"100000000\"", with: "\"amountNanotons\":\"000000001\""),
            replacing(text, TonAPIClientFactory.canonicalAuthenticatedOrigin.absoluteString, with: "https://evil.example"),
            replacing(text, messageHash, with: "A" + messageHash.dropFirst()),
            replacing(text, quoteID, with: String(repeating: "0", count: 64)),
            replacing(text, "\"quotedFeeNanotons\":12345", with: "\"quotedFeeNanotons\":0"),
            replacingFirstBase64Byte(text, key: "signedBocBase64"),
            try replacingWithStructurallyValidInvalidSignature(text, pending: makePending(emulated: false)),
            replacingFirstBase64Byte(text, key: "unsignedBocBase64"),
            Data(text.dropLast().utf8)
        ]

        for (index, corruption) in corruptions.enumerated() {
            XCTAssertThrowsError(
                try TonPendingIntentJournalCodec.decode(
                    corruption,
                    expectedSenderRaw: Self.senderRaw
                ),
                "corruption \(index) unexpectedly decoded"
            ) { error in
                XCTAssertEqual(error as? TonPendingIntentJournalError, .corrupted)
            }
        }

        XCTAssertThrowsError(
            try TonPendingIntentJournalCodec.decode(
                encoded,
                expectedSenderRaw: Self.recipientRaw
            )
        ) { error in
            XCTAssertEqual(error as? TonPendingIntentJournalError, .corrupted)
        }
    }

    func testCanonicalEncodingEscapesUnicodeMemoAndOmitsNilMemo() throws {
        let comment = "quoted \"memo\" / path \\ café 😀"
        let pending = try makePending(emulated: true, comment: comment)
        let encoded = try TonPendingIntentJournalCodec.encode(pending)
        let text = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertTrue(
            text.contains("\"comment\":\"quoted \\\"memo\\\" / path \\\\ café 😀\"")
        )
        XCTAssertFalse(text.contains("\\/"))
        let decoded = try TonPendingIntentJournalCodec.decode(
            encoded,
            expectedSenderRaw: Self.senderRaw
        )
        XCTAssertEqual(decoded, pending)
        XCTAssertEqual(try TonPendingIntentJournalCodec.encode(decoded), encoded)

        let noComment = try makePending(emulated: false, comment: nil)
        let noCommentData = try TonPendingIntentJournalCodec.encode(noComment)
        XCTAssertFalse(String(decoding: noCommentData, as: UTF8.self).contains("\"comment\""))
        XCTAssertEqual(
            try TonPendingIntentJournalCodec.decode(
                noCommentData,
                expectedSenderRaw: Self.senderRaw
            ),
            noComment
        )
    }

    func testJournalConflictAndKeychainFailuresFailClosed() throws {
        let journal = TonInMemoryPendingIntentJournal()
        let first = try makePending(emulated: false)
        try journal.save(first)
        XCTAssertEqual(try journal.load(senderRaw: Self.senderRaw), first)

        var conflicting = first
        let alteredMessage = try TonTransferTransactionBuilder.buildAndSign(
            request: TonTransferTransactionRequest(
                senderAddress: Self.senderRaw,
                recipientAddress: Self.recipientRaw,
                amountNanotons: "100000001",
                sequenceNumber: 7,
                includeStateInit: false,
                validUntil: Self.now + 120,
                bounce: true,
                comment: "journal"
            ),
            privateKeySeed: Self.account.privateKey,
            now: Self.now
        )
        conflicting = TonPendingSignedIntent(
            identity: first.identity,
            intent: first.intent,
            message: alteredMessage,
            walletState: first.walletState,
            feeQuote: first.feeQuote,
            emulation: nil
        )
        XCTAssertThrowsError(try journal.save(conflicting)) { error in
            XCTAssertEqual(error as? TonPendingIntentJournalError, .conflict)
        }
        XCTAssertThrowsError(
            try journal.delete(
                senderRaw: Self.senderRaw,
                expectedMessageHashHex: String(repeating: "0", count: 64)
            )
        ) { error in
            XCTAssertEqual(error as? TonPendingIntentJournalError, .conflict)
        }

        let keychainJournal = TonKeychainPendingIntentJournal(
            keystore: AlwaysFailingKeystore()
        )
        XCTAssertThrowsError(try keychainJournal.load(senderRaw: Self.senderRaw)) { error in
            XCTAssertEqual(error as? TonPendingIntentJournalError, .unavailable)
        }
        XCTAssertThrowsError(try keychainJournal.save(first)) { error in
            XCTAssertEqual(error as? TonPendingIntentJournalError, .unavailable)
        }
        XCTAssertThrowsError(
            try keychainJournal.delete(
                senderRaw: Self.senderRaw,
                expectedMessageHashHex: first.message.messageHashHex
            )
        ) { error in
            XCTAssertEqual(error as? TonPendingIntentJournalError, .unavailable)
        }
    }

    private func makePending(
        emulated: Bool,
        comment: String? = "journal"
    ) throws -> TonPendingSignedIntent {
        let details = TonNativeSendRequest(
            mnemonic: Self.mnemonic,
            senderAddress: Self.senderRaw,
            recipientAddress: Self.recipientRaw,
            amountNanotons: "100000000",
            bounce: true,
            comment: comment
        )
        let identity = try TonTransferIntentIdentity(request: details)
        let intent = try TonEmulationIntent(request: details)
        let walletState = TonWalletRemoteState(sequenceNumber: 7, isInitialized: true)
        let transaction = TonTransferTransactionRequest(
            senderAddress: identity.sender,
            recipientAddress: identity.recipient,
            amountNanotons: identity.amountNanotons,
            sequenceNumber: walletState.sequenceNumber,
            includeStateInit: false,
            validUntil: Self.now + 120,
            bounce: identity.bounce,
            comment: identity.comment
        )
        let unsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(
            request: transaction,
            publicKey: Self.account.publicKey,
            now: Self.now
        )
        let quote = try TonTransferFeeQuote(
            templateCreatedAt: Self.now,
            issuedAt: Self.now,
            expiresAt: Self.now + 30,
            endpointOrigin: TonAPIClientFactory.canonicalAuthenticatedOrigin.absoluteString,
            publicKey: Self.account.publicKey,
            identity: identity,
            intent: intent,
            transactionRequest: transaction,
            walletState: walletState,
            unsignedMessage: unsigned,
            feeNanotons: 12345
        )
        let signed = try TonTransferTransactionBuilder.buildAndSign(
            request: transaction,
            privateKeySeed: Self.account.privateKey,
            now: Self.now
        )
        return TonPendingSignedIntent(
            identity: identity,
            intent: intent,
            message: signed,
            walletState: walletState,
            feeQuote: quote,
            emulation: emulated
                ? TonEmulationResult(accepted: true, totalFeeNanotons: 12345)
                : nil
        )
    }

    private func replacing(_ source: String, _ target: String, with replacement: String) -> Data {
        let mutated = source.replacingOccurrences(of: target, with: replacement)
        XCTAssertNotEqual(mutated, source, "mutation target missing: \(target)")
        return Data(mutated.utf8)
    }

    private func legacyFoundation17Encoding(of canonicalData: Data) throws -> Data {
        var text = try XCTUnwrap(String(data: canonicalData, encoding: .utf8))
        let quotedFee = "\"quotedFeeNanotons\":12345,"
        let quotedFeeRange = try XCTUnwrap(text.range(of: quotedFee))
        text.removeSubrange(quotedFeeRange)
        let endpointRange = try XCTUnwrap(text.range(of: "\"quoteEndpointOrigin\":"))
        text.insert(contentsOf: quotedFee, at: endpointRange.lowerBound)
        return Data(text.utf8)
    }

    private func replacingFirstBase64Byte(_ source: String, key: String) -> Data {
        let object = try! JSONSerialization.jsonObject(with: Data(source.utf8)) as! [String: Any]
        let base64 = object[key] as! String
        let replacement = (base64.first == "A" ? "B" : "A") + base64.dropFirst()
        return replacing(source, base64, with: replacement)
    }

    private func replacingWithStructurallyValidInvalidSignature(
        _ source: String,
        pending: TonPendingSignedIntent
    ) throws -> Data {
        let quote = try XCTUnwrap(pending.feeQuote)
        let invalid = try TonTransferTransactionBuilder.rebuildSignedMessage(
            request: quote.transactionRequest,
            publicKey: quote.publicKey,
            signature: Data(repeating: 0, count: 64),
            now: quote.templateCreatedAt
        )
        let withBoc = source.replacingOccurrences(
            of: pending.message.bocBase64,
            with: invalid.bocBase64
        )
        let withHash = withBoc.replacingOccurrences(
            of: pending.message.messageHashHex,
            with: invalid.messageHashHex
        )
        XCTAssertNotEqual(withHash, source)
        return Data(withHash.utf8)
    }

    private final class AlwaysFailingKeystore: KeystoreProtocol {
        func addKey(_: Data, with _: String) throws { throw KeystoreError.unexpectedFail }
        func updateKey(_: Data, with _: String) throws { throw KeystoreError.unexpectedFail }
        func fetchKey(for _: String) throws -> Data { throw KeystoreError.unexpectedFail }
        func checkKey(for _: String) throws -> Bool { throw KeystoreError.unexpectedFail }
        func deleteKey(for _: String) throws { throw KeystoreError.unexpectedFail }
    }
}

/// What becomes of a message whose outcome was unknown when the person confirms again. A missing answer is never taken
/// for "it did not land": the person hears about it before anything else is signed, and no message holds for good.
final class TonRecordedMessageTests: XCTestCase {
    func testLostAnswer_whenALaggingServerStillShowsTheOldState_thenTheUserHearsBeforeAnythingIsSigned() async throws {
        let wallet = try TonHeldWallet()
        // The payment lands and its answer is lost. The server shows the state from before, long after its time.
        wallet.server.shownSequenceNumber = 7
        wallet.server.showsMessages = false
        let hash = try await wallet.lose(wallet.payment())
        XCTAssertEqual(wallet.server.executed, [hash])
        wallet.now = wallet.start + 120 + 61

        for request in try [wallet.payment(), wallet.payment(amount: "2000000"), wallet.payment()] {
            let answer = try await wallet.confirm(request)
            XCTAssertEqual(answer, .unverified(hash))
        }
        XCTAssertEqual(wallet.server.signedHashes, [hash], "Nothing else was signed")
        XCTAssertEqual(try wallet.recordedHash(), hash, "The record stays until the user has seen that")

        try await wallet.acknowledge(hash)
        XCTAssertNil(try wallet.recordedHash())
        // The user looked, and wants another one. The server is still behind, so it can't land, and is told as well.
        let next = try await wallet.confirm(wallet.payment()).unknownHash()
        XCTAssertNotEqual(next, hash)
        XCTAssertEqual(wallet.server.executed, [hash])
        wallet.server.shownSequenceNumber = nil
        wallet.server.showsMessages = true
        let told = try await wallet.confirm(wallet.payment())
        XCTAssertEqual(told, .unverified(next))
        XCTAssertEqual(wallet.server.executed, [hash])
    }

    func testMessage_whenThePhonesClockRunsAhead_thenTheUserHearsFirstAndOnlyOneCanLand() async throws {
        let wallet = try TonHeldWallet()
        wallet.server.executesAtOnce = false
        let first = try await wallet.lose(wallet.payment())
        // The phone's clock jumps an hour ahead. For the chain the message is still good.
        wallet.now += 3600
        let answer = try await wallet.confirm(wallet.payment())
        XCTAssertEqual(answer, .unverified(first))
        XCTAssertEqual(wallet.server.signedHashes, [first])

        try await wallet.acknowledge(first)
        let second = try await wallet.confirm(wallet.payment()).unknownHash()
        wallet.server.execute()
        XCTAssertEqual(wallet.server.broadcasts, [first, second])
        XCTAssertEqual(wallet.server.executed, [first], "Both carry the same sequence number")
    }

    func testMessageThatMayStillLandHoldsTheAccountUntilAMinuteAfterItsTime() async throws {
        let wallet = try TonHeldWallet()
        wallet.server.executesAtOnce = false
        let hash = try await wallet.lose(wallet.payment())
        let record = try wallet.recordedBytes()
        for (seconds, expected) in [
            (0, TonHeldWallet.Answer.unknown(hash)), (180, .unknown(hash)), (181, .unverified(hash))
        ] {
            wallet.now = wallet.start + UInt64(seconds)
            for request in try [wallet.payment(), wallet.payment(amount: "2000000"), wallet.jetton()] {
                let answer = try await wallet.confirm(request)
                XCTAssertEqual(answer, expected, "after \(seconds) s")
            }
        }
        XCTAssertEqual(wallet.server.signedHashes, [hash])
        XCTAssertEqual(try wallet.recordedBytes(), record)
    }

    func testUsedSequenceNumberIsToldWithoutWaitingForTheTime() async throws {
        let wallet = try TonHeldWallet()
        // Another wallet with the same key used the sequence number, so this message can't land.
        wallet.server.executesAtOnce = false
        let hash = try await wallet.lose(wallet.payment())
        wallet.server.shownSequenceNumber = 8
        let answer = try await wallet.confirm(wallet.payment())
        XCTAssertEqual(answer, .unverified(hash))
        try await wallet.acknowledge(hash)
        let next = try await wallet.confirm(wallet.payment()).unknownHash()
        XCTAssertNotEqual(next, hash)
    }

    func testMessageThatTheIndexShowsLateIsToldAsSent() async throws {
        for sameAgain in [true, false] {
            let wallet = try TonHeldWallet()
            wallet.server.showsMessages = false
            let hash = try await wallet.lose(wallet.payment())
            // The account shows the used sequence number before the index of messages shows the message: the send and
            // the new quote read the account three times, and the fourth read is the one after the look-up.
            wallet.server.readsWallet = { server, reads in server.showsMessages = reads > 3 }
            let answer = try await wallet.confirm(wallet.payment(amount: sameAgain ? "1000000" : "2000000"))
            XCTAssertEqual(answer, sameAgain ? .sent(hash) : .wentThrough(hash))
            XCTAssertEqual(wallet.server.signedHashes, [hash])
        }
    }

    func testReadThatFailsKeepsTheRecordHoweverOldItIs() async throws {
        let wallet = try TonHeldWallet()
        wallet.server.executesAtOnce = false
        let hash = try await wallet.lose(wallet.payment())
        let record = try wallet.recordedBytes()
        wallet.now += 100_000
        let failures: [(String, (TonLaggingServer) -> Void)] = [
            ("the look-up", { $0.failsLookUps = true }),
            ("the account", { $0.failsWallet = true }),
            ("the second look-up", { $0.readsWallet = { server, _ in server.failsLookUps = true } })
        ]
        for (name, fail) in failures {
            let answer = try await wallet.confirm(wallet.payment()) { fail(wallet.server) }
            XCTAssertEqual(answer, .unknown(hash), name)
            XCTAssertEqual(try wallet.recordedBytes(), record, name)
            wallet.server.failsLookUps = false
            wallet.server.failsWallet = false
            wallet.server.readsWallet = nil
        }
        XCTAssertEqual(wallet.server.signedHashes, [hash])
        // The next good answers settle it.
        let answer = try await wallet.confirm(wallet.payment())
        XCTAssertEqual(answer, .unverified(hash))
    }

    func testMessageWhoseTransferFailedOnTheChainDoesNotHoldForGood() async throws {
        let wallet = try TonHeldWallet()
        let hash = try await wallet.lose(wallet.payment()) { wallet.server.refusesMessages = true }
        let answer = try await wallet.confirm(wallet.payment())
        XCTAssertEqual(answer, .unverified(hash))
        try await wallet.acknowledge(hash)
        wallet.server.refusesMessages = false
        let next = try await wallet.confirm(wallet.payment())
        XCTAssertNotEqual(next, .sent(hash))
        XCTAssertEqual(wallet.server.executed.count, 2)
    }

    /// The website keeps the signed message. A TON account that another wallet app deleted counts from 0 again, so a
    /// message that lasted longer could be handed in once more and pay the website a second time.
    func testWebsitesMessageExpiresWithinMinutesWhateverItAskedFor() async throws {
        let start: UInt64 = 1_700_000_000
        for asked in [60, 299, 300, 301, 86400, UInt64(UInt32.max) - start] {
            for sequenceNumber in [0, 7] as [UInt64] {
                let wallet = try TonHeldWallet(start: start)
                wallet.server.executesAtOnce = false
                wallet.server.shownSequenceNumber = sequenceNumber
                let request = try wallet.websiteRequest(validUntil: start + asked)
                _ = try await wallet.lose(request)
                let boc = try XCTUnwrap(wallet.record()).message.boc
                let signed = try TonTransferTransactionBuilder.inspectSignedMessage(boc, tonConnect: request)
                XCTAssertEqual(signed.validUntil, start + min(asked, 300), "asked for \(asked) s")
                XCTAssertEqual(signed.sequenceNumber, sequenceNumber)
            }
        }
    }

    func testNothingIsSignedForAWebsiteThatLastsLonger() throws {
        let wallet = try TonHeldWallet(), key = try LegacyNativeTonFixture.privateKey().prefix(32)
        let connect = try wallet.websiteRequest(validUntil: UInt64(UInt32.max))
        func sign(lifetime: UInt64) throws -> TonSignedExternalMessage {
            try TonTransferTransactionBuilder.buildAndSign(
                request: TonTransferTransactionRequest(
                    asset: .tonConnect, senderAddress: connect.senderAddress,
                    recipientAddress: connect.messages[0].recipientAddress, amountNanotons: connect.amountNanotons,
                    sequenceNumber: 7, validUntil: wallet.start + lifetime, bounce: connect.messages[0].bounce,
                    comment: nil, tonConnect: connect
                ),
                privateKeySeed: key, now: wallet.start
            )
        }
        XCTAssertEqual(try sign(lifetime: 300).validUntil, wallet.start + 300)
        XCTAssertThrowsError(try sign(lifetime: 301)) {
            XCTAssertEqual($0 as? TonTransferTransactionBuilderError, .invalidExpiration)
        }
    }

    func testWebsitesMessageHoldsTheAccountForMinutesHoweverLongItCanLand() async throws {
        let years: UInt64 = 1_700_000_000 + 10 * 365 * 86400
        for (validUntil, isOfAnEarlierVersion) in [(years, false), (years, true), (UInt64(UInt32.max), true)] {
            let wallet = try TonHeldWallet()
            wallet.server.executesAtOnce = false
            let request = try wallet.websiteRequest(validUntil: validUntil)
            var hash = try await wallet.lose(request)
            if isOfAnEarlierVersion {
                hash = try wallet.rewriteRecordWithTheWebsitesExpiry()
                XCTAssertEqual(try wallet.record()?.message.validUntil, validUntil)
            }
            wallet.now = wallet.start + 360
            var answer = try await wallet.confirm(wallet.payment())
            XCTAssertEqual(answer, .unknown(hash))
            wallet.now += 1
            answer = try await wallet.confirm(wallet.payment())
            XCTAssertEqual(answer, .unverified(hash))
            try await wallet.acknowledge(hash)
            // The website's message can still land, but only instead of the next one.
            let next = try await wallet.confirm(wallet.payment()).unknownHash()
            wallet.server.execute()
            XCTAssertEqual(wallet.server.broadcasts, [hash, next])
            XCTAssertEqual(wallet.server.executed, [hash])
        }
    }

    func testClockThatWasSetBackDoesNotHoldTheAccount() async throws {
        for isWebsites in [false, true] {
            let wallet = try TonHeldWallet()
            wallet.server.executesAtOnce = false
            let hash = isWebsites
                ? try await wallet.lose(wallet.websiteRequest(validUntil: wallet.start + 100_000))
                : try await wallet.lose(wallet.payment())
            wallet.now = wallet.start - 3600
            let answer = try await wallet.confirm(wallet.payment())
            XCTAssertEqual(answer, .unverified(hash))
        }
    }

    func testRecordOfAReleasedVersionIsToldOnceAndLetsTheNextGo() async throws {
        // The bytes that 4.2.1 to 4.2.4 put into the Keychain are pinned in `TonPendingIntentJournalTests`; here they
        // are read by another run of the app, which knows nothing else about the message.
        let kinds: [(String, (TonHeldWallet) throws -> TonHeldWallet.Request)] = [
            ("TON", { try .own($0.payment()) }),
            ("jetton", { try .own($0.jetton()) }),
            ("website", { try .website($0.websiteRequest(validUntil: UInt64(UInt32.max))) })
        ]
        for (kind, request) in kinds {
            for isFoundation17Order in [false, true] {
                let wallet = try TonHeldWallet()
                wallet.server.executesAtOnce = false
                var hash = try await wallet.lose(request(wallet))
                if kind == "website" {
                    hash = try wallet.rewriteRecordWithTheWebsitesExpiry()
                }
                if isFoundation17Order {
                    try wallet.rewriteRecordInFoundation17Order()
                }
                let released = try wallet.recordedBytes()
                wallet.restart()
                wallet.now += 86400

                var answer = try await wallet.confirm(wallet.payment(amount: "2000000"))
                XCTAssertEqual(answer, .unverified(hash), kind)
                XCTAssertEqual(try wallet.recordedBytes(), released, kind)
                wallet.restart()
                answer = try await wallet.confirm(wallet.payment(amount: "2000000"))
                XCTAssertEqual(answer, .unverified(hash), "\(kind), told again after a restart")

                try await wallet.acknowledge(hash)
                XCTAssertNil(try wallet.recordedHash(), kind)
                let next = try await wallet.confirm(wallet.payment(amount: "2000000")).unknownHash()
                XCTAssertNotEqual(next, hash, kind)
            }
        }
    }

    func testWebsitesReplyNeverForgetsAMessageNobodyCanVerify() async throws {
        let wallet = try TonHeldWallet()
        wallet.server.executesAtOnce = false
        let request = try wallet.websiteRequest(validUntil: wallet.start + 100_000)
        let hash = try await wallet.lose(request)
        wallet.now += 361
        let answer = try await wallet.confirm(request)
        XCTAssertEqual(answer, .unverified(hash))
        do {
            try await wallet.service().acknowledgeTonConnect(request: request, messageHashHex: hash)
            XCTFail("Only the user settles it")
        } catch {}
        XCTAssertEqual(try wallet.recordedHash(), hash)

        // The user's own payment is none of the website's either.
        let own = try TonHeldWallet()
        own.server.executesAtOnce = false
        let payment = try await own.lose(own.payment())
        own.now += 361
        let blocked = try await own.confirm(request)
        XCTAssertEqual(blocked, .unverified(payment))
        try await own.service().acknowledgeTonConnect(request: request, messageHashHex: payment)
        XCTAssertEqual(try own.recordedHash(), payment)
    }

    // MARK: - Expired messages that the chain proves unsent

    func testExpiredMessageThatTheChainProvesUnsentMakesWayWithoutAnyQuestion() async throws {
        for restarts in [false, true] {
            for isWebsites in [false, true] {
                let wallet = try TonHeldWallet()
                wallet.server.executesAtOnce = false
                let hash = isWebsites
                    ? try await wallet.lose(wallet.websiteRequest(validUntil: wallet.start + 120))
                    : try await wallet.lose(wallet.payment())
                let validUntil = try XCTUnwrap(wallet.record()).message.validUntil
                wallet.now = validUntil + 1
                wallet.server.blockTime = validUntil + 61
                wallet.server.executesAtOnce = true
                if restarts { wallet.restart() }

                guard case let .sent(next) = try await wallet.confirm(wallet.payment()) else {
                    return XCTFail("Nothing left the account, so the new payment needs no question")
                }
                XCTAssertNotEqual(next, hash)
                XCTAssertEqual(wallet.server.broadcasts, [hash, next], "The old message was never handed in again")
                XCTAssertEqual(wallet.server.executed, [next], "Exactly one payment left the account")
                XCTAssertEqual(wallet.server.askedAfter, [validUntil + 60], "A minute past the message's own time")
            }
        }
    }

    func testMessageThatLandedIsNeverPaidAgainHoweverFarBehindTheIndexIs() async throws {
        for restarts in [false, true] {
            let wallet = try TonHeldWallet()
            // It landed, the index of messages doesn't show it, and the usual reads still show the old number.
            let hash = try await wallet.lose(wallet.payment())
            XCTAssertEqual(wallet.server.executed, [hash])
            wallet.server.showsMessages = false
            wallet.server.shownSequenceNumber = 7
            wallet.server.blockTime = wallet.start + 100_000
            wallet.now += 100_000
            if restarts { wallet.restart() }
            for request in try [wallet.payment(), wallet.payment(amount: "2000000"), wallet.jetton()] {
                let answer = try await wallet.confirm(request)
                XCTAssertEqual(answer, .unverified(hash))
            }
            XCTAssertEqual(wallet.server.signedHashes, [hash], "Nothing else was signed")
            XCTAssertEqual(wallet.server.executed, [hash])
        }
    }

    func testMessageThatWasFoundIsNotTakenForUnsentWhateverTheNumberSays() async throws {
        // A wallet that was deleted after its first message counts from the same number again.
        for sameAgain in [true, false] {
            let wallet = try TonHeldWallet()
            let hash = try await wallet.lose(wallet.payment())
            wallet.server.provenSequenceNumber = 7
            wallet.server.shownSequenceNumber = 7
            wallet.server.blockTime = wallet.start + 1000
            wallet.now += 1000
            let answer = try await wallet.confirm(wallet.payment(amount: sameAgain ? "1000000" : "2000000"))
            XCTAssertEqual(answer, sameAgain ? .sent(hash) : .wentThrough(hash))
            XCTAssertEqual(wallet.server.signedHashes, [hash])
        }
    }

    func testWithoutProofTheRecordStaysAsItWas() async throws {
        let cases: [(String, (TonHeldWallet) -> Void, TonHeldWallet.Settled)] = [
            ("no newer block", { $0.server.blockTime = $0.start + 180 }, .unverified),
            ("the node does not answer", { $0.server.failsProof = true }, .unverified),
            ("the look-up fails", { $0.server.failsLookUps = true }, .unknown)
        ]
        for (name, prepare, expected) in cases {
            let wallet = try TonHeldWallet()
            wallet.server.executesAtOnce = false
            let hash = try await wallet.lose(wallet.payment())
            let record = try wallet.recordedBytes()
            wallet.now += 1000
            wallet.server.blockTime = wallet.start + 1000
            prepare(wallet)
            let answer = try await wallet.confirm(wallet.payment())
            XCTAssertEqual(answer, expected == .unverified ? .unverified(hash) : .unknown(hash), name)
            XCTAssertEqual(try wallet.recordedBytes(), record, name)
            XCTAssertEqual(wallet.server.signedHashes, [hash], name)
        }
    }

    func testPhonesClockAloneNeverProvesThatAMessageExpired() async throws {
        let wallet = try TonHeldWallet()
        wallet.server.executesAtOnce = false
        let hash = try await wallet.lose(wallet.payment())
        // The phone runs an hour ahead. By the chain's time the message can still land.
        wallet.now += 3600
        wallet.server.blockTime = wallet.start + 30
        let answer = try await wallet.confirm(wallet.payment())
        XCTAssertEqual(answer, .unverified(hash))
        XCTAssertEqual(wallet.server.signedHashes, [hash])
        wallet.server.execute()
        XCTAssertEqual(wallet.server.executed, [hash])
    }

    func testMessageThatIsStillGoodIsNotEvenAskedAbout() async throws {
        let wallet = try TonHeldWallet()
        wallet.server.executesAtOnce = false
        let hash = try await wallet.lose(wallet.payment())
        wallet.now += 100
        wallet.server.blockTime = wallet.start + 100_000
        let answer = try await wallet.confirm(wallet.payment())
        XCTAssertEqual(answer, .unknown(hash))
        XCTAssertEqual(wallet.server.askedAfter, [])
    }

    func testAnAcknowledgementBeforeTheUserWasToldChangesNothing() async throws {
        let wallet = try TonHeldWallet()
        wallet.server.executesAtOnce = false
        let hash = try await wallet.lose(wallet.payment())
        do {
            try await wallet.acknowledge(hash)
            XCTFail("Nobody was told about it yet")
        } catch {}
        XCTAssertEqual(try wallet.recordedHash(), hash)
    }
}

/// An account that signs, its Keychain record and the server it asks, as the confirmation screen uses them.
final class TonHeldWallet: @unchecked Sendable {
    enum Request {
        case own(TonNativeEstimateRequest)
        case website(TonConnectTransferRequest)
    }

    enum Settled {
        case unknown
        case unverified
    }

    enum Answer: Equatable {
        case sent(String)
        case unknown(String)
        case wentThrough(String)
        case unverified(String)

        func unknownHash(file: StaticString = #filePath, line: UInt = #line) throws -> String {
            guard case let .unknown(hash) = self else {
                XCTFail("Expected an unknown outcome, not \(self)", file: file, line: line)
                throw TonPendingIntentJournalError.unavailable
            }
            return hash
        }
    }

    let start: UInt64
    var now: UInt64
    let server = TonLaggingServer()
    let account: LegacyTonAccount
    private let privateKey: Data
    private let keystore = TonRecordKeystore()
    private var coordinator: TonPendingIntentCoordinator

    init(start: UInt64 = 1_700_000_000) throws {
        self.start = start
        now = start
        account = try LegacyNativeTonFixture.account()
        privateKey = try LegacyNativeTonFixture.privateKey()
        coordinator = TonPendingIntentCoordinator(journal: TonKeychainPendingIntentJournal(keystore: keystore))
    }

    func restart() {
        coordinator = TonPendingIntentCoordinator(journal: TonKeychainPendingIntentJournal(keystore: keystore))
    }

    func service() -> TonSendService {
        TonSendService(remote: server, pendingCoordinator: coordinator, clock: { self.now })
    }

    func payment(amount: String = "1000000") throws -> TonNativeEstimateRequest {
        TonNativeEstimateRequest(
            publicKey: account.publicKey, senderAddress: account.address,
            recipientAddress: "EQAimhPwOYc5Z1JP_pddxo82SHOl67T0Lklw91pKtSX2Q094", amountNanotons: amount, bounce: true
        )
    }

    func jetton() throws -> TonNativeEstimateRequest {
        let master = "0:" + String(repeating: "11", count: 32)
        return try TonNativeEstimateRequest(
            asset: .jetton(masterAddress: master), publicKey: account.publicKey, senderAddress: account.address,
            recipientAddress: "0:" + String(repeating: "22", count: 32),
            amountNanotons: TonJettonTransferDetails.attachedNanotons, bounce: true,
            jetton: TonJettonTransferDetails(
                masterAddress: master, recipientAddress: "0:" + String(repeating: "33", count: 32), amount: "5"
            )
        )
    }

    func websiteRequest(validUntil: UInt64, id: String = "session/rpc-1") throws -> TonConnectTransferRequest {
        try TonConnectTransferRequest(
            publicKey: account.publicKey, senderAddress: account.address, network: .mainnet, validUntil: validUntil,
            replayIdentifier: id,
            messages: [TonConnectTransferMessage(
                recipientAddress: "0:" + String(repeating: "22", count: 32), amountNanotons: "123"
            )]
        )
    }

    /// Quotes and sends, as one confirmation does. `quoted` runs between the two.
    func confirm(_ request: Request, quoted: () -> Void = {}) async throws -> Answer {
        let service = service()
        let credentials: () throws -> TonSigningCredentials = { [privateKey] in
            TonSigningCredentials(mnemonic: "", legacyNativePrivateKey: privateKey)
        }
        do {
            switch request {
            case let .own(payment):
                let quote = try await service.quote(payment)
                quoted()
                return try .sent(await service.send(
                    payment, feeQuote: quote, legacyAccount: account, signingCredentials: credentials
                ).messageHashHex)
            case let .website(connect):
                let quote = try await service.quoteTonConnect(connect)
                quoted()
                return try .sent(await service.sendTonConnect(
                    connect, feeQuote: quote, legacyAccount: account, signingCredentials: credentials
                ).messageHashHex)
            }
        } catch let TonSendServiceError.broadcastOutcomeUnknown(hash) {
            return .unknown(hash)
        } catch let TonSendServiceError.priorIntentConfirmed(identity, hash) {
            XCTAssertEqual(try record()?.identity, identity)
            return .wentThrough(hash)
        } catch let TonSendServiceError.priorIntentUnverified(identity, hash) {
            XCTAssertEqual(try record()?.identity, identity)
            return .unverified(hash)
        }
    }

    func confirm(_ request: TonNativeEstimateRequest, quoted: () -> Void = {}) async throws -> Answer {
        try await confirm(.own(request), quoted: quoted)
    }

    func confirm(_ request: TonConnectTransferRequest) async throws -> Answer {
        try await confirm(.website(request))
    }

    /// Sends `request`; its answer is lost on the way back.
    func lose(_ request: Request, before: () -> Void = {}) async throws -> String {
        before()
        let showsMessages = server.showsMessages
        server.showsMessages = false
        defer { server.showsMessages = showsMessages }
        return try await confirm(request).unknownHash()
    }

    func lose(_ request: TonNativeEstimateRequest, before: () -> Void = {}) async throws -> String {
        try await lose(.own(request), before: before)
    }

    func lose(_ request: TonConnectTransferRequest) async throws -> String {
        try await lose(.website(request))
    }

    /// The user closed the message about it.
    func acknowledge(_ hash: String) async throws {
        let identity = try XCTUnwrap(record()).identity
        try await service().acknowledgeConfirmedTransfer(
            senderAddress: account.address, identity: identity, messageHashHex: hash
        )
    }

    func record() throws -> TonPendingSignedIntent? {
        try TonKeychainPendingIntentJournal(keystore: keystore).load(senderRaw: senderRaw())
    }

    func recordedHash() throws -> String? {
        try record()?.message.messageHashHex
    }

    func recordedBytes() throws -> [String: Data] {
        keystore.keys
    }

    /// The order that released versions wrote on iOS 17 and later.
    func rewriteRecordInFoundation17Order() throws {
        for (tag, data) in keystore.keys {
            var text = String(decoding: data, as: UTF8.self)
            let fee = try XCTUnwrap(text.range(of: #""quotedFeeNanotons":[0-9]+,"#, options: .regularExpression))
            let entry = String(text[fee])
            text.removeSubrange(fee)
            try text.insert(contentsOf: entry, at: XCTUnwrap(text.range(of: "\"quoteEndpointOrigin\":")).lowerBound)
            XCTAssertNotEqual(Data(text.utf8), data)
            keystore.keys[tag] = Data(text.utf8)
        }
    }

    /// Versions before 4.2.5 signed the expiry that a website asked for. Turns the record into the one they wrote, as if
    /// the server had got that message, and returns its hash.
    func rewriteRecordWithTheWebsitesExpiry() throws -> String {
        let pending = try XCTUnwrap(record()), quote = try XCTUnwrap(pending.feeQuote)
        let connect = try XCTUnwrap(pending.identity.tonConnect), current = quote.transactionRequest
        let transaction = TonTransferTransactionRequest(
            asset: current.asset, network: current.network, senderAddress: current.senderAddress,
            recipientAddress: current.recipientAddress, amountNanotons: current.amountNanotons,
            sequenceNumber: current.sequenceNumber, includeStateInit: current.includeStateInit,
            validUntil: connect.validUntil, bounce: current.bounce, comment: current.comment, tonConnect: connect
        )
        let unsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(
            request: transaction, publicKey: account.publicKey, now: quote.templateCreatedAt
        )
        let signature = try Curve25519.Signing.PrivateKey(rawRepresentation: privateKey.prefix(32))
            .signature(for: XCTUnwrap(Data(hex: unsigned.signingPayloadHashHex)))
        let message = try TonTransferTransactionBuilder.rebuildSignedMessage(
            request: transaction, publicKey: account.publicKey, signature: signature, now: quote.templateCreatedAt
        )
        let released = try TonTransferFeeQuote(
            templateCreatedAt: quote.templateCreatedAt, issuedAt: quote.issuedAt, expiresAt: quote.expiresAt,
            endpointOrigin: quote.endpointOrigin, publicKey: quote.publicKey, identity: quote.identity,
            intent: quote.intent, transactionRequest: transaction, walletState: quote.walletState,
            unsignedMessage: unsigned, feeNanotons: quote.feeNanotons, executionEffects: quote.executionEffects
        )
        keystore.keys = [:]
        try TonKeychainPendingIntentJournal(keystore: keystore).save(TonPendingSignedIntent(
            identity: pending.identity, intent: pending.intent, message: message, walletState: pending.walletState,
            feeQuote: released, emulation: pending.emulation, confirmed: pending.confirmed
        ))
        server.got(message, insteadOf: pending.message)
        restart()
        return message.messageHashHex
    }

    private func senderRaw() throws -> String {
        try TonSwift.Address.parse(account.address).toRaw()
    }
}

private final class TonRecordKeystore: KeystoreProtocol {
    var keys: [String: Data] = [:]

    func addKey(_ key: Data, with identifier: String) throws { keys[identifier] = key }
    func updateKey(_ key: Data, with identifier: String) throws { keys[identifier] = key }
    func checkKey(for identifier: String) throws -> Bool { keys[identifier] != nil }
    func deleteKey(for identifier: String) throws { keys[identifier] = nil }
    func fetchKey(for identifier: String) throws -> Data {
        guard let key = keys[identifier] else {
            throw KeystoreError.noKeyFound
        }
        return key
    }
}

/// A chain that executes each sequence number once, behind a server that may show an older state.
final class TonLaggingServer: TonTransferRemoteProtocol, @unchecked Sendable {
    var reviewedSignedOperationOrigin: String? = TonAPIClientFactory.canonicalAuthenticatedOrigin.absoluteString

    private(set) var sequenceNumber: UInt64 = 7
    /// The hashes of the messages that landed, in order.
    private(set) var executed: [String] = []
    private(set) var broadcasts: [String] = []
    private(set) var signedHashes: [String] = []
    private var waiting: [TonSignedExternalMessage] = []

    /// Off: messages wait until `execute()`.
    var executesAtOnce = true
    /// The sequence number the server shows, when it is not the account's own.
    var shownSequenceNumber: UInt64?
    var showsMessages = true
    /// The chain has another transaction for a message than the reviewed one.
    var refusesMessages = false
    var failsLookUps = false
    var failsWallet = false
    /// The time of the newest block whose state can be read; nil when the server offers no such read.
    var blockTime: UInt64?
    /// The sequence number in that block, when it is not the account's own.
    var provenSequenceNumber: UInt64?
    var failsProof = false
    /// The times that a block was asked to be past.
    private(set) var askedAfter: [UInt64] = []
    /// Runs as the account is read, with the number of reads so far.
    var readsWallet: ((TonLaggingServer, Int) -> Void)?
    private var walletReads = 0

    /// Every waiting message lands if its sequence number is still free and its time is not over, as the wallet's
    /// contract has it.
    func execute() {
        for message in waiting where message.sequenceNumber == sequenceNumber && (blockTime ?? 0) < message.validUntil {
            executed.append(message.messageHashHex)
            sequenceNumber += 1
        }
        waiting = []
    }

    func got(_ message: TonSignedExternalMessage, insteadOf other: TonSignedExternalMessage) {
        waiting = waiting.map { $0 == other ? message : $0 }
        broadcasts = broadcasts.map { $0 == other.messageHashHex ? message.messageHashHex : $0 }
        signedHashes = signedHashes.map { $0 == other.messageHashHex ? message.messageHashHex : $0 }
    }

    /// The waiting messages are never executed.
    func drop() {
        waiting = []
    }

    func jettonWallet(
        ownerAddress _: String, assetAddress _: String, amount _: String, precision _: Int
    ) async throws -> TonResolvedJettonWallet {
        TonResolvedJettonWallet(
            masterAddress: "0:" + String(repeating: "11", count: 32),
            walletAddress: "0:" + String(repeating: "22", count: 32)
        )
    }

    func walletState(address _: String) async throws -> TonWalletRemoteState {
        guard !failsWallet else {
            throw URLError(.timedOut)
        }
        walletReads += 1
        readsWallet?(self, walletReads)
        return TonWalletRemoteState(sequenceNumber: shownSequenceNumber ?? sequenceNumber, isInitialized: true)
    }

    func recipientRequiresMemo(address _: String) async throws -> Bool { false }

    func sequenceNumber(
        ofSenderOf _: TonSignedExternalMessage, inBlockAfter time: UInt64
    ) async throws -> UInt64? {
        askedAfter.append(time)
        guard !failsProof else {
            throw URLError(.timedOut)
        }
        guard let blockTime, blockTime > time else {
            return nil
        }
        return provenSequenceNumber ?? sequenceNumber
    }

    func emulateUnsigned(
        message _: TonUnsignedEmulationMessage, intent: TonEmulationIntent
    ) async throws -> TonEmulationResult {
        try emulation(intent)
    }

    func emulateSigned(
        message: TonSignedExternalMessage, intent: TonEmulationIntent
    ) async throws -> TonEmulationResult {
        signedHashes.append(message.messageHashHex)
        return try emulation(intent)
    }

    func broadcast(message: TonSignedExternalMessage) async throws {
        broadcasts.append(message.messageHashHex)
        waiting.append(message)
        if executesAtOnce {
            execute()
        }
    }

    func reconcile(
        message: TonSignedExternalMessage, intent _: TonEmulationIntent
    ) async throws -> TonReconciliationResult {
        guard !failsLookUps else {
            throw URLError(.timedOut)
        }
        guard showsMessages, executed.contains(message.messageHashHex) else {
            return .notFound
        }
        guard !refusesMessages else {
            throw TonTransferRemoteError.transferNotAccepted
        }
        return .confirmed
    }

    private func emulation(_ intent: TonEmulationIntent) throws -> TonEmulationResult {
        guard intent.tonConnect != nil else {
            return TonEmulationResult(accepted: true, totalFeeNanotons: 1000)
        }
        func account(_ address: String) -> [String: Any] {
            ["address": address, "is_scam": false, "is_wallet": true]
        }
        let action: [String: Any] = [
            "type": "TonTransfer", "status": "ok",
            "TonTransfer": [
                "sender": account(intent.senderAddress), "recipient": account(intent.recipientAddress), "amount": 123
            ],
            "simple_preview": ["name": "TON transfer", "description": "Fixture", "value": "123", "accounts": []]
        ]
        let actions = try JSONDecoder().decode(
            [Components.Schemas.Action].self, from: JSONSerialization.data(withJSONObject: [action])
        )
        return try TonEmulationResult(
            accepted: true, totalFeeNanotons: 1000, executionEffects: TonConnectExecutionEffects(actions: actions)
        )
    }
}
