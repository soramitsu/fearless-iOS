import FearlessWalletConnect
import Foundation
import Testing
import WalletCore
@testable import SolanaConnect
@testable import WalletUI

/// A website hears fixed texts. The details of an error are for the user: they can hold
/// the address of the user's node with its key.
extension CovM2 {
    @MainActor
    @Suite("Website replies") struct WebsiteReplyTests {
        private struct Unexpected: LocalizedError {
            var errorDescription: String? { "/Users/someone/wallet.json: " + WebsiteReplyTests.node }
        }

        nonisolated private static let node = "https://node.example/v2/0123456789abcdef answered 401"
        private static let fixed = [
            "The wallet got no usable answer from the network. Check the account before you send again.",
            "The wallet or the network refused this transaction.", "Internal error"
        ]
        private static let errors: [any Error] = [WalletError.network(node), WalletError.transferRejected(node), Unexpected()]

        private func check(_ reply: String?, _ index: Int, shown: String?, _ context: String) {
            #expect(reply == Self.fixed[index], "\(context)")
            #expect(shown?.contains("0123456789abcdef") == true, "\(context): the user still sees the details")
        }

        private func message(_ answer: RPCResult?) -> String? {
            if case let .error(error)? = answer { error.message } else { nil }
        }

        @Test(arguments: ["eth_sendTransaction", "eth_signTransaction", "solana_signTransaction", "solana_signAndSendTransaction"])
        func aFailedReviewTellsTheWebsiteNothing(_ method: String) async throws {
            for (index, error) in Self.errors.enumerated() {
                let sites = try await TestWebsites(StoppingWebsites(engine: StoppingEngine(nil), reviewError: error))
                #expect(try await sites.request(method) == nil)
                #expect(await waitUntil { sites.relay.answers.count == 1 })
                check(message(sites.relay.answers.last), index, shown: sites.connections.failure, method)
            }
        }

        @Test(arguments: ["eth_sendTransaction", "solana_signAndSendTransaction"])
        func aFailedSubmissionTellsTheWebsiteNothing(_ method: String) async throws {
            for (index, error) in Self.errors.enumerated() {
                let sites = try await TestWebsites(StoppingWebsites(engine: StoppingEngine(nil), sendError: error))
                let prompt = try #require(try await sites.request(method))
                await sites.approve(prompt)
                #expect(await waitUntil { sites.relay.answers.count == 1 })
                #expect(sites.connections.prompts.isEmpty, "it may have been sent, so it cannot be approved again")
                check(message(sites.relay.answers.last), index, shown: sites.connections.failure, method)
            }
        }

        @Test(arguments: [true, false]) func aFailedTONTransactionTellsTheWebsiteNothing(_ inReview: Bool) async throws {
            for (index, error) in Self.errors.enumerated() {
                let sites = try await TestWebsites(StoppingWebsites(engine: StoppingEngine(nil), reviewError: inReview ? error : nil,
                                                                    sendError: inReview ? nil : error))
                try await sites.bridge.request(1)
                if !inReview {
                    #expect(await waitUntil { sites.ton.transferReview != nil })
                    sites.ton.sendTransaction(.password("fixture"))
                }
                var replies: [Data] = []
                for _ in 0..<2000 where replies.isEmpty {
                    try await Task.sleep(for: .milliseconds(10))
                    replies = await sites.bridge.replies
                }
                let reply = try #require(replies.first)
                let answer = try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
                check((answer["error"] as? [String: Any])?["message"] as? String, index, shown: sites.ton.failure, "TON")
            }
        }

        @Test func noWalletErrorPassesItsDetailsOn() {
            let secret = "0123456789abcdef"
            let notice = EarlierTransferNotice(chainID: ChainID(secret), entries: [.init(hash: secret, state: .mayStillLand)])
            let errors: [WalletError] = [
                .vaultNotInitialized, .vaultLocked, .wrongPassword, .passwordTooWeak, .biometricsUnavailable, .biometricsCancelled,
                .invalidMnemonic, .invalidSeed, .invalidJSON(secret), .wrongJSONPassword, .invalidAddress(secret),
                .duplicateWallet(existing: WalletID()), .walletNotFound, .watchOnly, .unsupportedChain, .unsupportedAsset, .network(secret),
                .transferRejected(secret), .earlierTransfer(notice), .storage(secret), .unknown(secret)
            ]
            for error in errors {
                #expect(!error.websiteMessage.isEmpty && !error.websiteMessage.contains(secret), "\(error)")
            }
            #expect(WalletError.earlierTransfer(notice).websiteMessage == "An earlier transaction from this account is unresolved.")
            #expect(Unexpected().websiteMessage == "Internal error")
            #expect(IrohaTransactionReviewError.expired.websiteMessage == IrohaTransactionReviewError.expired.errorDescription)
        }
    }
}
