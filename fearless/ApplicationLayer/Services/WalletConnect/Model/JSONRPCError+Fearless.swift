import Foundation
import FearlessWalletConnect

extension JSONRPCError {
    // SignReasonCode
    static let userRejected = JSONRPCError(
        code: 4001,
        message: "User rejected request"
    )

    /// What a dApp hears when its request cannot be served: fixed text only.
    ///
    /// An error's own text can hold the address and key of the user's node, a file path or another app's request, so
    /// only the errors that carry a reply of their own keep it. Everything else is an internal error; its details are
    /// for the user's alert and the log.
    static func dAppReply(to error: Error) -> JSONRPCError {
        switch error {
        case let error as WalletConnectRequestError:
            return error.rpcError
        case let error as PendingSendError:
            // The dApp learns that an earlier transaction blocks this one, never which or for how much.
            return error.walletConnectError
        case let error as JSONRPCError where fixedReplies.contains(error):
            return error
        default:
            return .internalError
        }
    }

    /// The replies whose text this app or the protocol wrote. A node's error of the same type is not one of them.
    private static let fixedReplies: Set<JSONRPCError> = [
        .userRejected, .parseError, .invalidRequest, .methodNotFound, .invalidParams, .internalError
    ]
}

extension JSONRPCError: ErrorContentConvertible {
    func toErrorContent(for _: Locale?) -> ErrorContent {
        ErrorContent(title: "\(code)", message: message)
    }
}
