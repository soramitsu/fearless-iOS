import CryptoKit
import Foundation
import TonSwift
import WalletCore

private let invalidRequest = WalletError.transferRejected("The website requested an invalid TON transaction.")

private struct TonWebsiteSubmission: Codable {
    let sequence: UInt32
    let expires: UInt64
}

extension EngineStore {
    func reviewTonTransaction(walletID: WalletID, address: String, network: TonNetwork,
                              requestID: String, parameters: String) async throws -> TonWebsiteTransferReview {
        struct Payload: Decodable {
            struct Message: Decodable {
                let address: String, amount: String
                let payload: String?, stateInit: String?
            }
            let valid_until: UInt64?, network: String?, from: String?, messages: [Message]
        }
        let now = UInt64(Date().timeIntervalSince1970)
        let account = try tonAccount(for: walletID)
        let data = Data(parameters.utf8)
        guard data.count <= 65_536, address == account.rawAddress,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(json.keys).isSubset(of: ["valid_until", "network", "from", "messages"]),
              !(json["valid_until"] is NSNull),
              let messages = json["messages"] as? [[String: Any]], messages.count == 1,
              Set(messages[0].keys).isSubset(of: ["address", "amount", "payload", "stateInit"]),
              let payload = try? JSONDecoder().decode(Payload.self, from: data), let message = payload.messages.first,
              !message.address.contains(":") else { throw invalidRequest }
        if let chain = payload.network, chain != network.rawValue {
            throw WalletError.transferRejected("The transaction requests a different TON network from the connection.")
        }
        if let from = payload.from {
            let sender = try TonTransferTransactionBuilder.tonConnectAddress(from)
            guard sender.raw == address, network == .testnet || !sender.testOnly else {
                throw WalletError.transferRejected("The website requested a different TON sender.")
            }
        }
        let expiry = payload.valid_until ?? now + 300
        guard expiry > now + 30 else { throw WalletError.transferRejected("The TON transaction has expired or is too close to expiry.") }
        let outgoing = try TonConnectTransferMessage(recipientAddress: message.address, amountNanotons: message.amount,
                                                    payloadBocBase64: message.payload, stateInitBocBase64: message.stateInit)
        let request = try TonConnectTransferRequest(publicKey: Data(hexStringSSF: account.publicKey), senderAddress: address,
            network: network == .mainnet ? .mainnet : .testnet, validUntil: expiry, replayIdentifier: requestID, messages: [outgoing])
        return try await quoteTonTransaction(request)
    }

    private func quoteTonTransaction(_ request: TonConnectTransferRequest) async throws -> TonWebsiteTransferReview {
        struct Sequence: Decodable { let seqno: UInt32 }
        let network: TonNetwork = request.network == .mainnet ? .mainnet : .testnet
        let node = TonNode(network: network, session: session)
        let sequence = try JSONDecoder().decode(Sequence.self, from: await node.fetch("wallet/" + request.senderAddress + "/seqno")).seqno
        let transaction = request.transaction(sequence: sequence)
        let unsigned = try TonTransferTransactionBuilder.buildForFeeEstimation(request: transaction, publicKey: request.publicKey,
                                                                                now: UInt64(Date().timeIntervalSince1970))
        async let trace = node.fetch("traces/emulate", boc: unsigned.bocBase64, simulation: true)
        async let event = node.fetch("events/emulate", boc: unsigned.bocBase64, simulation: true)
        let preview = try await node.preview(trace: trace, event: event, sender: request.senderAddress)
        let message = request.messages[0]
        let receiver = try TonSwift.Address.parse(raw: message.recipientAddress)
        return try TonWebsiteTransferReview(request: request.canonicalData(), network: network, address: request.senderAddress,
            destination: receiver.toString(testOnly: network == .testnet, bounceable: message.bounce), nanoTON: message.amountNanotons,
            bounce: message.bounce, payload: message.payloadBocBase64, stateInit: message.stateInitBocBase64,
            payloadHash: message.payloadHashHex, stateInitHash: message.stateInitHashHex,
            expires: request.validUntil, seqno: sequence, estimatedFee: preview.fee, effects: preview.effects)
    }

    func sendTonTransaction(walletID: WalletID, review: TonWebsiteTransferReview, approval: UserApproval) async throws -> String {
        let request = try TonConnectTransferRequest.decodeCanonical(review.request)
        guard request.messages.count == 1, try tonAccount(for: walletID).rawAddress == request.senderAddress else { throw invalidRequest }
        let transaction = request.transaction(sequence: review.seqno)
        let accountKey = transaction.submissionKey
        let owner = try beginTransfer(accountKey)
        defer { endTransfer(accountKey, owner: owner) }
        let epoch = generation
        guard try await quoteTonTransaction(request) == review else {
            throw WalletError.transferRejected("The TON balance, estimated effects, or fee changed. Request a fresh transaction.")
        }
        let signed = try await signTonSubmission(transaction, walletID: walletID,
                                                 approval: approval, epoch: epoch)
        do {
            _ = try await TonNode(network: review.network, session: session).fetch("blockchain/message", boc: signed.bocBase64)
        } catch {
            throw WalletError.network("TON submission could not be confirmed. Check your account before sending again.")
        }
        return signed.bocBase64
    }

    // The native Send sheet and TON Connect share a single V4R2 sequence and submission journal.
    func signTonSubmission(_ request: TonTransferTransactionRequest, walletID: WalletID,
                           approval: UserApproval, epoch: UInt64) async throws -> TonSignedExternalMessage {
        guard let sequence = UInt32(exactly: request.sequenceNumber) else { throw invalidRequest }
        let secret = try await approvedSecret(walletID, approval)
        try Task.checkCancellation()
        guard epoch == generation, state() == .unlocked else { throw WalletError.vaultLocked }
        let now = UInt64(Date().timeIntervalSince1970)
        let journal = "ton-submissions.json"
        let identifier = Data(SHA256.hash(data: Data(request.submissionKey.utf8))).base64EncodedString()
        var pending = try files.read([String: TonWebsiteSubmission].self, journal) ?? [:]
        pending = pending.filter { $0.value.expires > now }
        if let prior = pending[identifier], prior.sequence >= sequence {
            throw WalletError.transferRejected("A previous TON transaction is awaiting confirmation. Check the account before trying again.")
        }
        let key = try secret.universalWalletKey(children: [44, 607, 0, 0, 0])
        let signed = try TonTransferTransactionBuilder.buildAndSign(request: request,
                                                                    privateKeySeed: key.rawRepresentation, now: now)
        // Persist before the first submission. A timeout or process exit cannot authorize a second
        // distinct transfer against the same sequence number while this signed message is valid.
        pending[identifier] = TonWebsiteSubmission(sequence: sequence, expires: request.validUntil)
        try files.write(pending, journal)
        return signed
    }
}

extension TonTransferTransactionRequest {
    static func submissionKey(network: TonTransferNetwork, sender: String) -> String {
        "ton-" + network.rawValue + "-" + String(sender.dropFirst(2))
    }

    var submissionKey: String { Self.submissionKey(network: network, sender: senderAddress) }
}

private extension TonConnectTransferRequest {
    func transaction(sequence: UInt32) -> TonTransferTransactionRequest {
        TonTransferTransactionRequest(asset: .tonConnect, network: network, senderAddress: senderAddress,
            recipientAddress: messages[0].recipientAddress, amountNanotons: amountNanotons, sequenceNumber: UInt64(sequence),
            validUntil: validUntil, bounce: messages[0].bounce, comment: nil, tonConnect: self)
    }
}

struct TonNode: Sendable {
    let network: TonNetwork
    let session: URLSession

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    func fetch(_ path: String, boc: String? = nil, simulation: Bool = false, query: [URLQueryItem] = []) async throws -> Data {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = network == .mainnet ? "tonapi.io" : "testnet.tonapi.io"
        parts.path = "/v2/" + path
        if !query.isEmpty { parts.queryItems = query }
        if simulation { parts.queryItems = [.init(name: "ignore_signature_check", value: "true")] }
        guard let url = parts.url else { throw invalidRequest }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        if let boc {
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(["boc": boc])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), response.url == url else {
            throw WalletError.network("TonAPI could not process the TON transaction.")
        }
        let limit = 2 * 1024 * 1024
        guard response.expectedContentLength <= limit else { throw invalidRequest }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw invalidRequest }
            data.append(byte)
        }
        return data
    }

    func preview(trace: Data, event: Data, sender: String) throws -> (fee: UInt64, effects: [String]) {
        struct Trace: Decodable {
            struct Transfer: Decodable {
                struct Account: Decodable { let address: String }
                let account: Account, success: Bool, aborted: Bool, total_fees: UInt64
            }
            let transaction: Transfer
        }
        struct Event: Decodable {
            struct Action: Decodable {
                struct Preview: Decodable { let description: String, value: String? }
                let status: String, simple_preview: Preview
            }
            let is_scam: Bool, in_progress: Bool, actions: [Action]
        }
        let tx = try JSONDecoder().decode(Trace.self, from: trace).transaction
        let event = try JSONDecoder().decode(Event.self, from: event)
        guard tx.account.address == sender, tx.success, !tx.aborted, !event.is_scam, !event.in_progress,
              (1...32).contains(event.actions.count), event.actions.allSatisfy({ $0.status == "ok" }) else {
            throw WalletError.transferRejected("TON simulation failed or flagged this transaction.")
        }
        let effects = event.actions.map { [$0.simple_preview.value, $0.simple_preview.description].compactMap { $0 }.joined(separator: " · ") }
        guard effects.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 &&
            !$0.unicodeScalars.contains(where: { $0.properties.generalCategory == .format || CharacterSet.controlCharacters.contains($0) }) }) else {
            throw WalletError.transferRejected("The TON transaction effects could not be displayed.")
        }
        return (tx.total_fees, effects)
    }
}
