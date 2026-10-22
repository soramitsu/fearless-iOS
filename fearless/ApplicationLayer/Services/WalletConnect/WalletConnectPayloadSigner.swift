import Foundation
import Commons

protocol WalletConnectPayloadSigner {
    func sign() async throws -> AnyCodable
}
