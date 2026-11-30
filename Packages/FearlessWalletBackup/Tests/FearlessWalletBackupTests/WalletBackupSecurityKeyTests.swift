import AuthenticationServices
import CryptoKit
import XCTest
#if SWIFT_PACKAGE
    @testable import FearlessWalletBackup
#else
    @testable import fearless
#endif

@MainActor
final class WalletBackupSecurityKeyTests: XCTestCase {
    private let salt = Data(repeating: 0x17, count: 32)
    private let first = Data([1])
    private let second = Data([2])

    private func authenticatorData(rpID: String = "fearlesswallet.io", flags: UInt8 = 0x05) -> Data {
        Data(SHA256.hash(data: Data(rpID.utf8))) + Data([flags, 0, 0, 0, 0])
    }

    func testEnrollmentExcludesExistingKeyAndVerifiesNewKeyWithFreshChallenge() async throws {
        guard #available(iOS 26.4, macOS 26.4, *) else { throw XCTSkip("External PRF requires iOS or macOS 26.4") }
        let secret = Data(repeating: 0x2A, count: 32)
        var registrationChallenge: Data?
        var assertionCount = 0
        let adapter = WalletBackupSecurityKey { request in
            if let registration = request as? ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest {
                XCTAssertEqual(registration.relyingPartyIdentifier, "fearlesswallet.io")
                XCTAssertEqual(registration.userVerificationPreference, .required)
                XCTAssertEqual(registration.residentKeyPreference, .discouraged)
                XCTAssertEqual(registration.excludedCredentials.map(\.credentialID), [self.first])
                XCTAssertEqual(registration.credentialParameters.first?.algorithm, .ES256)
                XCTAssertEqual(registration.prf?.shouldCheckForSupport, true)
                XCTAssertEqual(registration.challenge.count, 32)
                registrationChallenge = registration.challenge
                return .registration(id: self.second, supportsPRF: true)
            }
            let assertion = try XCTUnwrap(request as? ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest)
            XCTAssertEqual(assertion.relyingPartyIdentifier, "fearlesswallet.io")
            XCTAssertEqual(assertion.userVerificationPreference, .required)
            XCTAssertEqual(assertion.allowedCredentials.map(\.credentialID), [self.second])
            XCTAssertEqual(assertion.prf?.inputValues?.saltInput1, self.salt)
            XCTAssertEqual(assertion.challenge.count, 32)
            XCTAssertNotEqual(assertion.challenge, registrationChallenge)
            assertionCount += 1
            return .assertion(
                id: self.second,
                authenticatorData: self.authenticatorData(),
                secret: SymmetricKey(data: secret)
            )
        }
        let enrolled = try await adapter.enroll(salt: salt, excluding: [first])
        XCTAssertEqual(enrolled.id, second)
        XCTAssertEqual(enrolled.secret, secret)
        XCTAssertEqual(assertionCount, 1)
    }

    func testRestoreUsesAnyEnrolledCredential() async throws {
        guard #available(iOS 26.4, macOS 26.4, *) else { throw XCTSkip("External PRF requires iOS or macOS 26.4") }
        let adapter = WalletBackupSecurityKey { request in
            let assertion = try XCTUnwrap(request as? ASAuthorizationSecurityKeyPublicKeyCredentialAssertionRequest)
            XCTAssertEqual(assertion.allowedCredentials.map(\.credentialID), [self.first, self.second])
            return .assertion(
                id: self.second,
                authenticatorData: self.authenticatorData(),
                secret: SymmetricKey(size: .bits256)
            )
        }
        let restored = try await adapter.unlock(salt: salt, credentials: [first, second])
        XCTAssertEqual(restored.id, second)
        XCTAssertEqual(restored.secret.count, 32)
    }

    func testRejectsWrongCredentialOrRPUnverifiedPresenceAndMissingOrInvalidPRFOutput() async throws {
        guard #available(iOS 26.4, macOS 26.4, *) else { throw XCTSkip("External PRF requires iOS or macOS 26.4") }
        let key = SymmetricKey(size: .bits256)
        let cases: [WalletBackupSecurityKey.Credential] = [
            .registration(id: first, supportsPRF: true),
            .assertion(id: second, authenticatorData: authenticatorData(), secret: key),
            .assertion(id: first, authenticatorData: authenticatorData(rpID: "example.org"), secret: key),
            .assertion(id: first, authenticatorData: authenticatorData(flags: 0x01), secret: key),
            .assertion(id: first, authenticatorData: authenticatorData(flags: 0x04), secret: key),
            .assertion(id: first, authenticatorData: Data(), secret: key),
            .assertion(id: first, authenticatorData: authenticatorData(), secret: nil),
            .assertion(id: first, authenticatorData: authenticatorData(), secret: SymmetricKey(size: .bits128))
        ]
        for response in cases {
            let adapter = WalletBackupSecurityKey { _ in response }
            do {
                _ = try await adapter.unlock(salt: salt, credentials: [first])
                XCTFail("Invalid assertion unlocked the backup")
            } catch is WalletBackupSecurityKey.KeyError {}
        }
    }

    func testMalformedInputNeverStartsAKeyRequest() async throws {
        let adapter = WalletBackupSecurityKey { _ in
            XCTFail("Invalid input reached AuthenticationServices")
            throw CancellationError()
        }
        let invalidInputs: [(Data, [Data])] = [
            (Data(), [first]), (salt, []), (salt, [Data()]), (salt, [Data(count: 1024)]), (salt, [first, first])
        ]
        for (inputSalt, ids) in invalidInputs {
            do {
                _ = try await adapter.unlock(salt: inputSalt, credentials: ids)
                XCTFail("Malformed input accepted")
            } catch is WalletBackupSecurityKey.KeyError {}
        }
    }

    func testEnrollmentRejectsDuplicateOrUnsupportedKeyBeforeReadback() async throws {
        guard #available(iOS 26.4, macOS 26.4, *) else { throw XCTSkip("External PRF requires iOS or macOS 26.4") }
        for (id, supportsPRF) in [(first, true), (second, false)] {
            let adapter = WalletBackupSecurityKey { request in
                XCTAssertTrue(request is ASAuthorizationSecurityKeyPublicKeyCredentialRegistrationRequest)
                return .registration(id: id, supportsPRF: supportsPRF)
            }
            do {
                _ = try await adapter.enroll(salt: salt, excluding: [first])
                XCTFail("Invalid registration accepted")
            } catch is WalletBackupSecurityKey.KeyError {}
        }
    }

    func testCanceledTaskDoesNotPresentKeyRequest() async throws {
        guard #available(iOS 26.4, macOS 26.4, *) else { throw XCTSkip("External PRF requires iOS or macOS 26.4") }
        let adapter = WalletBackupSecurityKey { _ in
            XCTFail("Canceled task started a key request")
            throw CancellationError()
        }
        let task = Task { @MainActor in
            try await adapter.enroll(salt: salt, excluding: [])
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Canceled operation succeeded")
        } catch is CancellationError {}
    }
}
