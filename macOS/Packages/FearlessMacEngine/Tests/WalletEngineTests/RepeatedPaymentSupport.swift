import Foundation
import WalletCore
@testable import WalletEngine

/// The notice that stopped a payment before it was signed.
struct Stop {
    enum Reason { case mayStillLand, notChecked, reachedNetwork, unverified, replaceable, other }
    let hashes: [String]
    let reasons: [Reason]
    let text: String
    fileprivate let receipts: [TransferReceipt]

    init?(_ error: Error) {
        guard case let .earlierTransfer(notice)? = error as? WalletError else { return nil }
        hashes = notice.hashes
        receipts = notice.receipts
        text = error.localizedDescription
        reasons = notice.entries.map { entry in
            switch entry.state {
            case .mayStillLand: .mayStillLand
            case .notChecked: .notChecked
            case .told(.reachedNetwork): .reachedNetwork
            case .told(.unverified): .unverified
            case .told(.replaceable): .replaceable
            case .told(.sent): .other
            }
        }
    }
}

extension TrackingSchedule {
    /// Gives up on a payment at once, so that a test can confirm the next one.
    static let impatient = TrackingSchedule(evmDeadline: 0.2, substrateDeadline: 0.2, bitcoinDeadline: 0.2, shortDeadline: 0.2,
                                            rereadDelay: 0.01, firstDelay: 0.01, maximumDelay: 0.05)
}

extension NetworkServices {
    /// The notice was on a visible window.
    func userSaw(_ stop: Stop) async { await acknowledge(stop.receipts) }

    /// The first payment's own receipt was on a visible window.
    func userSawReceipt(_ hash: String, on chain: ChainID) async {
        await acknowledge([.init(chainID: chain, hash: hash, message: .sent)])
    }
}

extension RepeatedPaymentTests {
    /// What the app does when a website asks for a Solana signature.
    func solanaWebsite(_ payload: SolanaDAppPayload, address: String, walletID: WalletID, review: SolanaDAppReview, send: Bool) async throws {
        let approval = UserApproval.password("Public-Test-Password-2026")
        if send { _ = try await network.signAndSend(payload, address: address, walletID: walletID, approval: approval, review: review, validate: {}) }
        else { _ = try await network.sign(payload, address: address, walletID: walletID, approval: approval, review: review) }
    }

    var tonWebsite: any TonAccountServicing { network }
}
