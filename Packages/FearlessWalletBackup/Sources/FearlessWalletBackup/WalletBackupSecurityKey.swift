import AuthenticationServices
import CryptoKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Derives backup wrapping keys on an external FIDO2 authenticator. Only the credential ID
/// and the PRF salt are needed to repeat an assertion on a replacement device.
@MainActor
public final class WalletBackupSecurityKey {
    private static let relyingParty = "fearlesswallet.io"
    enum KeyError: LocalizedError {
        case requiresUpdate, unsupportedKey, duplicateKey, invalidCredential, authorizationFailed

        var errorDescription: String? {
            switch self {
            case .requiresUpdate:
                return NSLocalizedString("Security key backup requires iOS or macOS 26.4 or later.", comment: "")
            case .unsupportedKey:
                return NSLocalizedString("Use a FIDO2 security key that supports the PRF extension.", comment: "")
            case .duplicateKey:
                return NSLocalizedString("This security key is already enrolled in this backup.", comment: "")
            case .invalidCredential:
                return NSLocalizedString("This security key could not unlock the wallet backup.", comment: "")
            case .authorizationFailed:
                return NSLocalizedString(
                    "Security key verification failed. Reconnect your key and try again.",
                    comment: ""
                )
            }
        }
    }

    enum Credential {
        case registration(id: Data, supportsPRF: Bool?)
        case assertion(id: Data, authenticatorData: Data, secret: SymmetricKey?)
    }

    public static var isSupported: Bool {
        if #available(iOS 26.4, macOS 26.4, *) {
            return true
        }
        return false
    }

    private let authorize: (ASAuthorizationRequest) async throws -> Credential

    public convenience init(window: ASPresentationAnchor) {
        self.init { request in
            guard #available(iOS 26.4, macOS 26.4, *) else { throw KeyError.requiresUpdate }
            let session = WalletBackupSecurityKeySession(request: request, window: window)
            return try await session.perform()
        }
    }

    init(authorize: @escaping (ASAuthorizationRequest) async throws -> Credential) {
        self.authorize = authorize
    }

    public func enroll(salt: Data, excluding: [Data]) async throws -> (id: Data, secret: Data) {
        guard #available(iOS 26.4, macOS 26.4, *) else { throw KeyError.requiresUpdate }
        try Task.checkCancellation()
        guard salt.count == 32 else { throw KeyError.invalidCredential }
        let exclusions = try Self.descriptors(for: excluding)
        let challenge = try WalletBackupFile.randomBytes()
        let userID = try WalletBackupFile.randomBytes()
        let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(
            relyingPartyIdentifier: Self.relyingParty
        )
        let name = NSLocalizedString("Fearless wallet backup", comment: "Credential name on a security key")
        let request = provider.createCredentialRegistrationRequest(
            challenge: challenge, displayName: name, name: name, userID: userID
        )
        request.credentialParameters = [.init(algorithm: .ES256)]
        request.attestationPreference = .none
        request.residentKeyPreference = .discouraged
        request.userVerificationPreference = .required
        request.excludedCredentials = exclusions
        request.prf = .checkForSupport

        guard case let .registration(id, supportsPRF) = try await authorize(request) else {
            throw KeyError.invalidCredential
        }
        guard !excluding.contains(id) else { throw KeyError.duplicateKey }
        guard supportsPRF != false else { throw KeyError.unsupportedKey }
        // Some authenticators only produce PRF output during assertions. Verify the actual
        // recovery operation before offering to save a backup encrypted for this key.
        return try await unlock(salt: salt, credentials: [id])
    }

    public func unlock(salt: Data, credentials: [Data]) async throws -> (id: Data, secret: Data) {
        guard #available(iOS 26.4, macOS 26.4, *) else { throw KeyError.requiresUpdate }
        try Task.checkCancellation()
        guard salt.count == 32, !credentials.isEmpty else { throw KeyError.invalidCredential }
        let allowed = try Self.descriptors(for: credentials)
        let challenge = try WalletBackupFile.randomBytes()
        let rpID = Self.relyingParty
        let provider = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: rpID)
        let request = provider.createCredentialAssertionRequest(challenge: challenge)
        request.allowedCredentials = allowed
        request.userVerificationPreference = .required
        request.prf = .inputValues(.saltInput1(salt))

        guard case let .assertion(id, authenticatorData, secret) = try await authorize(request),
              credentials.contains(id), authenticatorData.count >= 37,
              authenticatorData.prefix(32).elementsEqual(SHA256.hash(data: Data(rpID.utf8))),
              authenticatorData[authenticatorData.startIndex + 32] & 0x05 == 0x05 else {
            // The authenticator data must name our RP and set the user presence and verification flags.
            throw KeyError.invalidCredential
        }
        try Task.checkCancellation()
        guard let secret, secret.bitCount == 256 else { throw KeyError.unsupportedKey }
        return (id, secret.withUnsafeBytes { Data($0) })
    }

    private static func descriptors(for ids: [Data]) throws
        -> [ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor] {
        guard ids.allSatisfy({ (1 ... 1023).contains($0.count) }), Set(ids).count == ids.count else {
            throw KeyError.invalidCredential
        }
        return ids.map { .init(credentialID: $0, transports: [.usb, .nfc]) }
    }
}

@available(iOS 26.4, macOS 26.4, *)
@MainActor
private final class WalletBackupSecurityKeySession: NSObject, ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding {
    private let controller: ASAuthorizationController
    private let window: ASPresentationAnchor
    private var continuation: CheckedContinuation<WalletBackupSecurityKey.Credential, Error>?

    init(request: ASAuthorizationRequest, window: ASPresentationAnchor) {
        self.window = window
        controller = ASAuthorizationController(authorizationRequests: [request])
        super.init()
        controller.delegate = self
        controller.presentationContextProvider = self
    }

    func perform() async throws -> WalletBackupSecurityKey.Credential {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                controller.performRequests()
            }
        } onCancel: {
            Task { @MainActor in
                self.controller.cancel()
                self.finish(.failure(CancellationError()))
            }
        }
    }

    func presentationAnchor(for _: ASAuthorizationController) -> ASPresentationAnchor {
        window
    }

    func authorizationController(
        controller _: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        switch authorization.credential {
        case let credential as ASAuthorizationSecurityKeyPublicKeyCredentialRegistration:
            finish(.success(.registration(id: credential.credentialID, supportsPRF: credential.prf?.isSupported)))
        case let credential as ASAuthorizationSecurityKeyPublicKeyCredentialAssertion:
            finish(.success(.assertion(
                id: credential.credentialID, authenticatorData: credential.rawAuthenticatorData,
                secret: credential.prf?.first
            )))
        default:
            finish(.failure(WalletBackupSecurityKey.KeyError.invalidCredential))
        }
    }

    func authorizationController(controller _: ASAuthorizationController, didCompleteWithError error: Error) {
        switch (error as? ASAuthorizationError)?.code {
        case .canceled:
            finish(.failure(CancellationError()))
        case .matchedExcludedCredential:
            finish(.failure(WalletBackupSecurityKey.KeyError.duplicateKey))
        default:
            finish(.failure(WalletBackupSecurityKey.KeyError.authorizationFailed))
        }
    }

    private func finish(_ result: Result<WalletBackupSecurityKey.Credential, Error>) {
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}
