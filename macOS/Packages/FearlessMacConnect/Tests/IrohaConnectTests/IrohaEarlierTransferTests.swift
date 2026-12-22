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

    /// The recorded transfer, sent by the connected account now.
    func payment() throws -> Data {
        var bytes = transfer.payload
        let network = try IrohaPairingInput.handoff(handoff.walletURI).networkID.bytes
        bytes.replaceSubrange(6..<38, with: network)
        let created = try XCTUnwrap(bytes.range(of: IrohaConnectWireCodec.encodeUInt64(UInt64(transfer.created))))
        bytes.replaceSubrange(created, with: IrohaConnectWireCodec.encodeUInt64(UInt64(Date().timeIntervalSince1970 * 1000)))
        // The sender (twice) and the recipient change places. Each is a 75-byte public key field.
        var keys: [Range<Data.Index>] = []
        let start = Data([0x4a, 0x21, 0, 0, 0, 0, 0, 0, 0, 1, 0])
        while let next = bytes.range(of: start, in: (keys.last?.upperBound ?? 0)..<bytes.endIndex) {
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

    init(accountID: String, notice: EarlierTransferNotice?) {
        self.accountID = accountID
        self.notice = notice
    }

    func read(_ receipts: [TransferReceipt]) { if notice?.receipts == receipts { notice = nil } }

    func approveConnection(walletID: WalletID, approval: UserApproval, challenge: IrohaConnectionChallenge) async throws -> IrohaConnectionProof {
        try IrohaConnectionProof(accountID: accountID, publicKey: key.publicKey.rawRepresentation,
                                 signature: key.signature(for: challenge.preimage(accountID: accountID)))
    }

    func signTransaction(walletID: WalletID, approval: UserApproval, transaction: IrohaReviewedTransaction) async throws -> Data {
        if let notice { throw WalletError.earlierTransfer(notice) }
        signed += 1
        return try key.signature(for: IrohaPairingSession.hash(transaction.payload))
    }
}

@MainActor
final class IrohaEarlierTransferTests: XCTestCase {
    private let earlier = String(repeating: "ab", count: 32)

    private func connected(_ notice: EarlierTransferNotice? = nil) async throws -> (IrohaConnectModel, TestSite, TestSigner) {
        let site = try TestSite()
        let signer = TestSigner(accountID: site.handoff.accountID, notice: notice)
        let model = IrohaConnectModel(signer: signer, readReceipts: { await signer.read($0) }, verifyNetwork: { _, _ in }) { _ in site }
        await model.vaultChanged(.unlocked)
        await model.open(site.handoff.walletURI)
        try await wait { if case .review = model.phase { true } else { false } }
        await model.approve(walletID: WalletID(), approval: .password("test"), allowTransactions: true)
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
            await model.signTransaction(approval: .password("test"))
            XCTAssertEqual(model.earlierTransfer?.notice, notice)
            XCTAssertNil(model.failure)
            XCTAssertNotNil(model.transaction, "The request stays open")
        }
        XCTAssertEqual(site.frames.count, 1, "The website hears nothing about the earlier payment")
        await model.acknowledge(notice.receipts)
        await model.signTransaction(approval: .password("test"))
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
        try await wait { site.frames.count == 2 }
        XCTAssertNil(model.transaction)
        XCTAssertNotNil(try site.answer().range(of: Data(IrohaTransactionReviewError.accountMismatch.websiteReply.utf8)) ??
            site.answer().range(of: Data(IrohaTransactionReviewError.invalid.websiteReply.utf8)))
    }

    private func wait(for predicate: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !predicate() {
            guard ContinuousClock.now < deadline else { return XCTFail("Timed out") }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
