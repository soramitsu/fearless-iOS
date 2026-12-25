import CryptoKit
import Foundation
import IrohaCrypto
import WalletCore
import XCTest
@testable import IrohaConnect

/// A website's side of one session: the recorded handoff, whose app key is a test key,
/// with transaction requests that it encrypts itself.
@MainActor
private final class TestSite: IrohaSocket {
    struct Handoff: Decodable { let walletURI, accountID: String; let open, publicKey: Data }
    private struct Transfer: Decodable { let network: String; let payload: Data; let created: Double }

    let handoff: Handoff
    private(set) var frames: [Data] = []
    private var incoming: [Data]
    private var reader: CheckedContinuation<Data, Error>?
    private var sequence: UInt64 = 1

    init() throws {
        func fixture<T: Decodable>(_ name: String, _ type: T.Type) throws -> T {
            let file = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
            return try JSONDecoder().decode(type, from: Data(contentsOf: file))
        }
        handoff = try fixture("browser", Handoff.self)
        transfer = try XCTUnwrap(fixture("asset-transfers", [Transfer].self).first { $0.network == "taira" })
        incoming = [handoff.open]
    }

    private let transfer: Transfer
    /// The recorded transfer's time to live.
    private static let lifetime = 100.0

    func receive() async throws -> Data {
        if !incoming.isEmpty { return incoming.removeFirst() }
        return try await withCheckedThrowingContinuation { reader = $0 }
    }

    func send(_ frame: Data) async throws { frames.append(frame) }

    func close() {
        reader?.resume(throwing: CancellationError())
        reader = nil
    }

    private func deliver(_ frame: Data) {
        if let reader {
            self.reader = nil
            reader.resume(returning: frame)
        } else { incoming.append(frame) }
    }

    /// The recorded transfer, sent by the connected account now, or so that it expires in some seconds.
    func payment(expiresIn seconds: Double? = nil) throws -> Data {
        var bytes = transfer.payload
        let network = try IrohaPairingInput.handoff(handoff.walletURI).networkID.bytes
        bytes.replaceSubrange(6..<38, with: network)
        let created = try XCTUnwrap(bytes.range(of: IrohaConnectWireCodec.encodeUInt64(UInt64(transfer.created))))
        let start = Date().timeIntervalSince1970 + (seconds.map { $0 - Self.lifetime } ?? 0)
        bytes.replaceSubrange(created, with: IrohaConnectWireCodec.encodeUInt64(UInt64(start * 1000)))
        // The sender (twice) and the recipient change places. Each is a 75-byte public key field.
        var keys: [Range<Data.Index>] = []
        let field = Data([0x4a, 0x21, 0, 0, 0, 0, 0, 0, 0, 1, 0])
        while let next = bytes.range(of: field, in: (keys.last?.upperBound ?? 0)..<bytes.endIndex) {
            keys.append(next.lowerBound..<next.lowerBound + 75)
        }
        XCTAssertEqual(keys.count, 3)
        let sender = Data(bytes[keys[0]]), recipient = Data(bytes[keys[2]])
        for (key, value) in zip(keys, [recipient, recipient, sender]) { bytes.replaceSubrange(key, with: value) }
        // The instruction is framed: its size at 23, its checksum at 31, its flags at 39, then its bytes.
        let frame = try XCTUnwrap(bytes.range(of: Data("NRT0".utf8))).lowerBound
        let size = Int(bytes[frame + 23]) | Int(bytes[frame + 24]) << 8
        var crc = UInt64.max
        for byte in bytes[(frame + 40)..<(frame + 40 + size)] {
            crc ^= UInt64(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xc96c5795d7870f42 : 0) }
        }
        bytes.replaceSubrange((frame + 31)..<(frame + 39), with: IrohaConnectWireCodec.encodeUInt64(~crc))
        return bytes
    }

    func request(_ transaction: Data) throws {
        typealias Codec = IrohaConnectWireCodec
        sequence += 1
        let body = Codec.encodeUInt32(2) + Codec.encodeField(Codec.encodeField(transaction))
        let envelope = Codec.encodeNoritoFrame(Codec.encodeStruct([Codec.encodeUInt64(sequence), body]))
        let sealed = try ChaChaPoly.seal(envelope, using: keys().app, nonce: nonce(sequence), authenticating: context(sequence))
        let content = Codec.encodeStruct([Codec.encodeUInt32(0), Codec.encodeField(sealed.ciphertext + sealed.tag)])
        let session = try IrohaPairingInput.handoff(handoff.walletURI).sessionID
        let array = session.reduce(into: Data()) { $0 += Codec.encodeUInt64(1) + [$1] }
        deliver(Codec.encodeStruct([array, Codec.encodeUInt32(0), Codec.encodeUInt64(sequence),
                                    Codec.encodeUInt32(1) + Codec.encodeField(content)]))
    }

    /// The wallet's last answer in the clear.
    func answer() throws -> Data {
        let frame = try XCTUnwrap(frames.last)
        let number = UInt64(frames.count)
        // The ciphertext is the frame's last field.
        for start in frame.indices.dropLast(28) {
            let box = frame[start...]
            guard let sealed = try? ChaChaPoly.SealedBox(nonce: nonce(number), ciphertext: box.dropLast(16), tag: box.suffix(16)),
                  let text = try? ChaChaPoly.open(sealed, using: keys().wallet, authenticating: context(number, wallet: true)) else { continue }
            return text
        }
        throw IrohaConnectError.authenticationFailed
    }

    private func nonce(_ sequence: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(repeating: 0, count: 4) + IrohaConnectWireCodec.encodeUInt64(sequence))
    }

    private func context(_ sequence: UInt64, wallet: Bool = false) throws -> Data {
        let direction = wallet ? IrohaConnectDirection.walletToApp : .appToWallet
        return try Data("connect:v1".utf8) + IrohaPairingInput.handoff(handoff.walletURI).sessionID
            + [UInt8(direction.rawValue)] + IrohaConnectWireCodec.encodeUInt64(sequence) + [1]
    }

    /// The session's keys, from the wallet's public key in its approval.
    private func keys() throws -> (app: SymmetricKey, wallet: SymmetricKey) {
        let approval = try XCTUnwrap(frames.first)
        let session = try IrohaPairingInput.handoff(handoff.walletURI).sessionID
        let unit = Data([1, 0, 0, 0, 0, 0, 0, 0])
        // Arrays carry a length before every byte: the session's identifier, then the wallet's key.
        var arrays: [Data] = []
        var index = approval.startIndex
        while index + 288 <= approval.endIndex, arrays.count < 2 {
            let bytes = (0..<32).compactMap { step -> UInt8? in
                approval[(index + step * 9)..<(index + step * 9 + 8)] == unit ? approval[index + step * 9 + 8] : nil
            }
            if bytes.count == 32 {
                arrays.append(Data(bytes))
                index += 288
            } else { index += 1 }
        }
        XCTAssertEqual(arrays.first, session)
        let wallet = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: XCTUnwrap(arrays.last))
        let shared = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x33, count: 32))
            .sharedSecretFromKeyAgreement(with: wallet)
            .hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data("iroha:x25519:hkdf:v1".utf8),
                                     sharedInfo: Data("iroha:x25519:session-key".utf8), outputByteCount: 32)
        let salt = try ((Data("iroha-connect|salt|".utf8) + session) as NSData).blake2b(32)
        func key(_ name: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: shared, salt: salt, info: Data("iroha-connect|\(name)".utf8), outputByteCount: 32)
        }
        return (key("k_app"), key("k_wallet"))
    }
}

/// Refuses while the test's earlier payment is unread, as the engine does.
private actor TestSigner: IrohaConnectSigning {
    private let key = try! Curve25519.Signing.PrivateKey(rawRepresentation: Data(repeating: 0x77, count: 32))
    private let accountID: String
    private(set) var signed = 0
    var notice: EarlierTransferNotice?
    private var dismissals = 0
    private var delay = Duration.zero

    init(accountID: String, notice: EarlierTransferNotice?) {
        self.accountID = accountID
        self.notice = notice
    }

    func dismissNextPrompt() { dismissals += 1 }
    func answer(after delay: Duration) { self.delay = delay }

    private func prompt() async throws {
        try await Task.sleep(for: delay)
        guard dismissals == 0 else {
            dismissals -= 1
            throw WalletError.biometricsCancelled
        }
    }

    func read(_ receipts: [TransferReceipt]) { if notice?.receipts == receipts { notice = nil } }

    func approveConnection(walletID: WalletID, approval: UserApproval, challenge: IrohaConnectionChallenge) async throws -> IrohaConnectionProof {
        try await prompt()
        return try IrohaConnectionProof(accountID: accountID, publicKey: key.publicKey.rawRepresentation,
                                 signature: key.signature(for: challenge.preimage(accountID: accountID, publicKey: key.publicKey.rawRepresentation)))
    }

    func signTransaction(walletID: WalletID, approval: UserApproval, transaction: IrohaReviewedTransaction) async throws -> Data {
        if let notice { throw WalletError.earlierTransfer(notice) }
        try await prompt()
        signed += 1
        return try key.signature(for: IrohaPairingSession.hash(transaction.payload))
    }
}

@MainActor
final class IrohaEarlierTransferTests: XCTestCase {
    private let earlier = String(repeating: "ab", count: 32)

    private func connected(_ notice: EarlierTransferNotice? = nil,
                           allowTransactions: Bool = true) async throws -> (IrohaConnectModel, TestSite, TestSigner) {
        let site = try TestSite()
        let signer = TestSigner(accountID: site.handoff.accountID, notice: notice)
        let model = IrohaConnectModel(signer: signer, readReceipts: { await signer.read($0) }, verifyNetwork: { _, _ in }) { _ in site }
        await model.vaultChanged(.unlocked)
        await model.open(site.handoff.walletURI)
        try await wait { if case .review = model.phase { true } else { false } }
        await model.approve(walletID: WalletID(), approval: .password("test"), allowTransactions: allowTransactions)
        XCTAssertEqual(site.frames.count, 1)
        return (model, site, signer)
    }

    func testAnEarlierPaymentStopsTheSignatureUntilTheUserReadAboutIt() async throws {
        let notice = EarlierTransferNotice(chainID: IrohaConnectNetwork.taira.chainID,
                                           entries: [.init(hash: earlier, state: .told(.unverified))])
        let (model, site, signer) = try await connected(notice)
        try site.request(site.payment())
        try await wait { model.transaction != nil }
        for _ in 0..<2 {
            try await model.signTransaction(XCTUnwrap(model.transaction), approval: .password("test"))
            XCTAssertEqual(model.earlierTransfer?.notice, notice)
            XCTAssertNil(model.failure)
            XCTAssertNotNil(model.transaction, "The request stays open")
        }
        XCTAssertEqual(site.frames.count, 1, "The website hears nothing about the earlier payment")
        await model.acknowledge(notice.receipts)
        try await model.signTransaction(XCTUnwrap(model.transaction), approval: .password("test"))
        try await wait { model.transaction == nil }
        XCTAssertNil(model.earlierTransfer)
        XCTAssertEqual(site.frames.count, 2)
        let count = await signer.signed
        XCTAssertEqual(count, 1)
        // The user can also give up: the website learns only that the request was declined.
        model.dismissEarlierTransfer()
        try site.request(site.payment())
        try await wait { model.transaction != nil }
        await model.declineTransaction()
        XCTAssertNil(try site.answer().range(of: Data(earlier.utf8)))
        XCTAssertNotNil(try site.answer().range(of: Data("USER_DENIED".utf8)))
    }

    func testAnUnreadableTransactionGetsAFixedAnswer() async throws {
        let (model, site, _) = try await connected()
        try site.request(Data("not a transaction".utf8))
        try await wait { site.frames.count == 2 && model.failure != nil }
        XCTAssertEqual(model.failure?.hasPrefix("A transaction from the website was refused."), true, "The user learns why nothing opened")
        XCTAssertNil(model.transaction)
        XCTAssertNotNil(try site.answer().range(of: Data(IrohaTransactionReviewError.accountMismatch.websiteReply.utf8)) ??
            site.answer().range(of: Data(IrohaTransactionReviewError.invalid.websiteReply.utf8)))
    }

    func testAConnectionWithoutTransactionsSaysWhyItRefusedOne() async throws {
        let (model, site, signer) = try await connected(allowTransactions: false)
        let presented = model.presentation
        try site.request(site.payment())
        try await wait { model.failure != nil }
        XCTAssertNotNil(try site.answer().range(of: Data("UNAUTHORIZED".utf8)))
        XCTAssertEqual(model.failure?.contains("only shares your account"), true)
        XCTAssertNil(model.transaction)
        XCTAssertEqual(model.presentation, presented, "A refused request does not raise the window")
        let count = await signer.signed
        XCTAssertEqual(count, 0)
        guard case .connected = model.phase else { return XCTFail("The connection stays") }
    }

    func testADismissedTouchIDPromptLeavesTheRequestOpenWithoutAnError() async throws {
        let site = try TestSite()
        let signer = TestSigner(accountID: site.handoff.accountID, notice: nil)
        let model = IrohaConnectModel(signer: signer, verifyNetwork: { _, _ in }) { _ in site }
        await model.vaultChanged(.unlocked)
        await model.open(site.handoff.walletURI)
        try await wait { if case .review = model.phase { true } else { false } }
        await signer.dismissNextPrompt()
        await model.approve(walletID: WalletID(), approval: .biometrics(reason: "test"), allowTransactions: true)
        guard case .review = model.phase else { return XCTFail("The connection request stays open") }
        XCTAssertNil(model.failure)
        XCTAssertFalse(model.busy)
        XCTAssertTrue(site.frames.isEmpty)
        await model.approve(walletID: WalletID(), approval: .biometrics(reason: "test"), allowTransactions: true)
        guard case .connected = model.phase else { return XCTFail("Expected a connection") }

        try site.request(site.payment())
        try await wait { model.transaction != nil }
        await signer.dismissNextPrompt()
        try await model.signTransaction(XCTUnwrap(model.transaction), approval: .biometrics(reason: "test"))
        XCTAssertNotNil(model.transaction)
        XCTAssertNil(model.failure)
        XCTAssertEqual(site.frames.count, 1, "The website hears nothing")
        try await model.signTransaction(XCTUnwrap(model.transaction), approval: .biometrics(reason: "test"))
        XCTAssertNil(model.transaction)
        XCTAssertEqual(site.frames.count, 2)
    }

    func testAnExpiredTransactionIsAnsweredAndTheConnectionStays() async throws {
        let (model, site, signer) = try await connected()
        let expired = Data(IrohaTransactionReviewError.expired.websiteReply.utf8)
        try site.request(site.payment(expiresIn: 1))
        try await wait { model.transaction != nil }
        let reviewed = try XCTUnwrap(model.transaction)
        try await wait { model.transaction == nil && model.failure != nil }
        XCTAssertEqual(model.failure?.contains("expired"), true)
        XCTAssertNotNil(try site.answer().range(of: expired))
        XCTAssertFalse(model.replacesExpired)
        // Its time also runs out while the user is still at the Touch ID prompt: the late signature is never sent.
        await signer.answer(after: .milliseconds(1500))
        try site.request(site.payment(expiresIn: 1))
        try await wait { model.transaction != nil }
        XCTAssertTrue(model.replacesExpired, "The user learns that this is another transaction")
        try await model.signTransaction(XCTUnwrap(model.transaction), approval: .biometrics(reason: "test"))
        XCTAssertNil(model.transaction)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(site.frames.count, 3)
        XCTAssertNotNil(try site.answer().range(of: expired))
        // The same connection carries the website's next transaction, but not an approval that was meant for the last one.
        await signer.answer(after: .zero)
        let signed = await signer.signed
        try site.request(site.payment())
        try await wait { model.transaction != nil }
        XCTAssertNil(model.failure)
        XCTAssertNotEqual(model.transaction, reviewed)
        await model.signTransaction(reviewed, approval: .password("test"))
        let afterTheOldApproval = await signer.signed
        XCTAssertEqual(afterTheOldApproval, signed)
        XCTAssertNotNil(model.transaction)
        XCTAssertEqual(site.frames.count, 3)
        try await model.signTransaction(XCTUnwrap(model.transaction), approval: .password("test"))
        XCTAssertNil(model.failure)
        XCTAssertEqual(site.frames.count, 4)
        XCTAssertNil(try site.answer().range(of: expired))
        guard case .connected = model.phase else { return XCTFail("The connection stays") }
        // The next one replaces nothing that expired.
        try site.request(site.payment())
        try await wait { model.transaction != nil }
        XCTAssertFalse(model.replacesExpired)
    }

    private func wait(for predicate: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !predicate() {
            guard ContinuousClock.now < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
