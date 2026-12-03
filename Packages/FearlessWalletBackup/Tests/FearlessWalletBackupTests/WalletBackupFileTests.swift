import XCTest
@testable import FearlessWalletBackup

final class WalletBackupFileTests: XCTestCase {
    private let payload = Data("fixture wallet signing material".utf8)
    private let firstID = Data([11])
    private let secondID = Data([22])
    private let firstKey = Data(repeating: 1, count: 32)
    private let secondKey = Data(repeating: 2, count: 32)

    func testKeysAndPassphraseEachRecoverAfterAddingSpareToExistingFile() throws {
        var draft = try WalletBackupFile.Draft()
        try draft.add(kind: .yubikey, credential: firstID, secret: firstKey)
        let original = try WalletBackupFile.read(draft.encode(payload: payload))
        var updated = try original.unlock(credential: firstID, secret: firstKey).draft
        try updated.add(kind: .yubikey, credential: secondID, secret: secondKey)
        let passphrase = "long passphrase café"
        let secret = try WalletBackupFile.passphraseSecret(passphrase, salt: updated.salt)
        try updated.add(kind: .passphrase, credential: Data(), secret: secret)
        let bytes = try updated.encode(payload: payload)
        let file = try WalletBackupFile.read(bytes)
        XCTAssertNil(bytes.range(of: payload))
        XCTAssertNil(bytes.range(of: Data(passphrase.utf8)))
        XCTAssertEqual(file.credentials, [firstID, secondID])
        XCTAssertTrue(file.hasPassphrase)
        for (id, key) in [(firstID, firstKey), (secondID, secondKey), (Data(), secret)] {
            XCTAssertEqual(try file.unlock(credential: id, secret: key).payload, payload)
        }
        XCTAssertThrowsError(try original.unlock(credential: secondID, secret: secondKey))
        XCTAssertThrowsError(try file.unlock(credential: firstID, secret: secondKey))
        XCTAssertThrowsError(try file.unlock(credential: Data(), secret: secondKey))
    }

    func testPassphraseWorkFactorAndUnicodeNormalizationMatchIndependentVector() throws {
        let salt = Data(0 ..< 32)
        let secret = try WalletBackupFile.passphraseSecret("long passphrase cafe\u{301}", salt: salt)
        XCTAssertEqual(
            secret.map { String(format: "%02x", $0) }.joined(),
            "b0f8c4396d4d4d056d6107f0979f9d2d44964166835e12a89e7ab8ce22c4c331"
        )
    }

    func testAlteredPayloadAndRecipientListFailAuthentication() throws {
        var draft = try WalletBackupFile.Draft()
        try draft.add(kind: .yubikey, credential: firstID, secret: firstKey)
        try draft.add(kind: .yubikey, credential: secondID, secret: secondKey)
        let original = try XCTUnwrap(JSONSerialization
            .jsonObject(with: draft.encode(payload: payload)) as? [String: Any])
        let recipients = try XCTUnwrap(original["recipients"] as? [[String: Any]])
        for altered in [Array(recipients.reversed()), [recipients[0]]] {
            var object = original
            object["recipients"] = altered
            let file = try WalletBackupFile.read(JSONSerialization.data(withJSONObject: object))
            XCTAssertThrowsError(try file.unlock(credential: firstID, secret: firstKey))
        }
        var object = original
        let encoded = try XCTUnwrap(object["ciphertext"] as? String)
        var ciphertext = try XCTUnwrap(Data(base64Encoded: encoded))
        ciphertext[ciphertext.startIndex] ^= 1
        object["ciphertext"] = ciphertext.base64EncodedString()
        let file = try WalletBackupFile.read(JSONSerialization.data(withJSONObject: object))
        XCTAssertThrowsError(try file.unlock(credential: firstID, secret: firstKey))
        object["version"] = 2
        XCTAssertThrowsError(try WalletBackupFile.read(JSONSerialization.data(withJSONObject: object)))
    }

    func testRejectsDuplicateAndOutOfBoundsRecipientsOrPayloads() throws {
        var draft = try WalletBackupFile.Draft()
        XCTAssertThrowsError(try draft.encode(payload: payload))
        XCTAssertThrowsError(try draft.add(kind: .yubikey, credential: Data(), secret: firstKey))
        XCTAssertThrowsError(try draft.add(kind: .yubikey, credential: Data(count: 1024), secret: firstKey))
        XCTAssertThrowsError(try draft.add(kind: .passphrase, credential: firstID, secret: firstKey))
        for i in 1 ... WalletBackupFile.maxKeys {
            try draft.add(kind: .yubikey, credential: Data([UInt8(i)]), secret: firstKey)
        }
        XCTAssertThrowsError(try draft.add(kind: .yubikey, credential: Data([17]), secret: firstKey))
        try draft.add(kind: .passphrase, credential: Data(), secret: secondKey)
        XCTAssertThrowsError(try draft.add(kind: .passphrase, credential: Data(), secret: firstKey))
        XCTAssertThrowsError(try draft.encode(payload: Data()))
        XCTAssertThrowsError(try draft.encode(payload: Data(count: WalletBackupFile.maxSize)))
        XCTAssertThrowsError(try WalletBackupFile.read(Data(count: WalletBackupFile.maxSize + 1)))
    }
}
