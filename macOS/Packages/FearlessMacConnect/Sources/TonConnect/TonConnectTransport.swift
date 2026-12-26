import FearlessWalletConnect
import Foundation
import WalletCore

public struct TonConnectSession: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    public let site: String
    public let walletID: WalletID
    public let address: String
    public let network: TonNetwork

    init(id: String, site: String, walletID: WalletID, address: String, network: TonNetwork) {
        self.id = id
        self.site = site
        self.walletID = walletID
        self.address = address
        self.network = network
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        site = try fields.decode(String.self, forKey: .site)
        walletID = try fields.decode(WalletID.self, forKey: .walletID)
        address = try fields.decode(String.self, forKey: .address)
        // Versions before testnet support stored only mainnet sessions.
        network = fields.contains(.network) ? try fields.decode(TonNetwork.self, forKey: .network) : .mainnet
    }
}

public struct TonTransactionRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let session: TonConnectSession
    public let rpcID: String
    public let parameters: String
}

@MainActor
public final class TonConnectTransport {
    struct Record: Codable {
        let grant: TonConnectSession
        let channel: TonChannel
        var cursor: String?
        var lastRequest: UInt64?
        var transactionReply: Data?
        var needsDelivery: Bool?
    }

    public private(set) var transaction: TonTransactionRequest? {
        didSet { onTransactionChanged?(transaction) }
    }
    public var onTransactionChanged: ((TonTransactionRequest?) -> Void)?
    public var onSessionsChanged: (([TonConnectSession]) -> Void)?
    public var sessions: [TonConnectSession] { records.map(\.grant) }

    private let bridge: any TonBridge
    private let store: any WalletConnectSecretStore
    private var records: [Record] = []
    private var listeners: [String: Task<Void, Never>] = [:]
    private var approvals: [String: (token: UUID, walletID: WalletID, post: Task<Void, Error>)] = [:]
    private var finishingTransaction: UUID?
    private var generation: UUID?

    public convenience init(profile: String? = nil) {
        let suffix = profile.map { ".profile.\($0)" } ?? ""
        #if DEBUG
        let protectedKeychain = false
        #else
        let protectedKeychain = true
        #endif
        self.init(bridge: TonHTTPBridge(),
                  store: KeychainSecretStore(service: "jp.co.soramitsu.fearless.mac.tonconnect" + suffix,
                                             accessGroup: nil, usesDataProtectionKeychain: protectedKeychain))
    }

    init(bridge: any TonBridge, store: any WalletConnectSecretStore) {
        self.bridge = bridge
        self.store = store
    }

    public func start() throws {
        guard generation == nil else { return }
        let restored = try store.loadSecrets().map { try JSONDecoder().decode([Record].self, from: $0) } ?? []
        guard Set(restored.map(\.grant.id)).count == restored.count else { throw TonConnectError.unavailableSession }
        for record in restored {
            try record.channel.validate()
            guard record.grant.id == record.channel.peer.tonHex else { throw TonConnectError.unavailableSession }
        }
        generation = UUID()
        records = restored
        for record in restored { listen(record.grant.id) }
        onSessionsChanged?(sessions)
    }

    public func stop() {
        generation = nil
        transaction = nil
        for approval in approvals.values { approval.post.cancel() }
        approvals.removeAll()
        for task in listeners.values { task.cancel() }
        listeners.removeAll()
        records.removeAll()
        onSessionsChanged?([])
    }

    public func forgetAll() throws {
        stop()
        // Never initialize an empty keychain item during first-run onboarding.
        if try store.loadSecrets() != nil { try persist([]) }
    }

    public func removeSessions(except walletIDs: Set<WalletID>) throws {
        guard generation != nil else { throw TonConnectError.locked }
        for (id, approval) in approvals where !walletIDs.contains(approval.walletID) {
            approval.post.cancel()
            approvals[id] = nil
        }
        let removed = records.filter { !walletIDs.contains($0.grant.walletID) }
        guard !removed.isEmpty else { return }
        try persist(records.filter { walletIDs.contains($0.grant.walletID) })
        if let transaction, !walletIDs.contains(transaction.session.walletID) { self.transaction = nil }
        for record in removed {
            listeners.removeValue(forKey: record.grant.id)?.cancel()
            notifyDisconnect(channel: record.channel)
        }
    }

    public func prepare(_ request: TonConnectRequest) async throws -> TonConnectProposal {
        guard let generation else { throw TonConnectError.locked }
        guard !sessions.contains(where: { $0.id == request.clientID }) else { throw TonConnectError.duplicate }
        do {
            // Reject unusable origins over the pairing channel before fetching a manifest.
            guard TonConnectRequest.origin(of: request.manifestURL) != nil else { throw TonConnectError.unavailableManifest }
            let data = try await bridge.manifest(at: request.manifestURL)
            guard self.generation == generation else { throw TonConnectError.locked }
            return try TonConnectProposal(request: request, data: data, generation: generation)
        } catch let error as TonConnectError {
            if self.generation == generation, error == .invalidManifest || error == .unavailableManifest {
                if error == .invalidManifest {
                    try? await decline(request, code: 3, message: "App manifest content error")
                } else {
                    try? await decline(request, code: 2, message: "App manifest not found")
                }
            }
            throw error
        }
    }

    public func approve(_ proposal: TonConnectProposal, walletID: WalletID, address: String,
                        publicKey: String, stateInit: String, network: TonNetwork? = nil, proof: TonConnectProof? = nil) async throws {
        guard proposal.generation == generation else { throw TonConnectError.locked }
        let request = proposal.request
        guard !sessions.contains(where: { $0.id == request.clientID }), approvals[request.clientID] == nil else {
            throw TonConnectError.duplicate
        }
        let selectedNetwork = network ?? request.requestedNetwork ?? .mainnet
        let message = try Self.connectEvent(proposal, address: address, publicKey: publicKey, stateInit: stateInit,
                                            network: selectedNetwork, proof: proof)
        let channel = try TonChannel(clientID: request.clientID)
        let grant = TonConnectSession(id: request.clientID, site: proposal.site, walletID: walletID, address: address, network: selectedNetwork)
        let token = UUID()
        let post = Task { try await bridge.send(message, channel: channel, topic: "connect", traceID: request.traceID) }
        approvals[grant.id] = (token, walletID, post)
        defer { if approvals[grant.id]?.token == token { approvals.removeValue(forKey: grant.id) } }
        do {
            try await withTaskCancellationHandler { try await post.value } onCancel: { post.cancel() }
        } catch {
            // Cancellation can race the relay accepting the message.
            if post.isCancelled { notifyDisconnect(channel: channel) }
            throw error
        }
        do {
            try Task.checkCancellation()
            guard generation == proposal.generation, approvals[grant.id]?.token == token else { throw TonConnectError.locked }
            try persist(records + [Record(grant: grant, channel: channel)])
            listen(grant.id)
        } catch {
            // The relay accepted our connect event but the vault changed or saving failed.
            notifyDisconnect(channel: channel)
            throw error
        }
    }

    public func reject(_ proposal: TonConnectProposal) async throws {
        guard generation == proposal.generation else { throw TonConnectError.locked }
        try await decline(proposal.request, code: 300, message: "User declined the connection.")
    }

    public func disconnect(_ id: String) async throws {
        guard let record = records.first(where: { $0.grant.id == id }) else { return }
        try remove(id)
        try await bridge.send(Self.disconnectEvent(), channel: record.channel, topic: "disconnect", traceID: nil)
    }

    private func decline(_ request: TonConnectRequest, code: Int, message: String) async throws {
        let channel = try TonChannel(clientID: request.clientID)
        let data = try JSONSerialization.data(withJSONObject: [
            "event": "connect_error", "id": 0, "payload": ["code": code, "message": message]
        ])
        try await bridge.send(data, channel: channel, topic: "connect_error", traceID: request.traceID)
    }

    private func persist(_ updated: [Record]) throws {
        try store.saveSecrets(JSONEncoder().encode(updated))
        records = updated
        onSessionsChanged?(sessions)
    }

    private func remove(_ id: String) throws {
        try persist(records.filter { $0.grant.id != id })
        if transaction?.session.id == id { transaction = nil }
        listeners.removeValue(forKey: id)?.cancel()
    }

    private func notifyDisconnect(channel: TonChannel) {
        Task { [bridge] in try? await bridge.send(Self.disconnectEvent(), channel: channel, topic: "disconnect", traceID: nil) }
    }

    private static func disconnectEvent() -> Data {
        Data(#"{"event":"disconnect","id":1,"payload":{}}"#.utf8)
    }

    nonisolated static func connectEvent(_ proposal: TonConnectProposal, address: String, publicKey: String,
                             stateInit: String, network: TonNetwork, proof: TonConnectProof?) throws -> Data {
        if let requested = proposal.request.requestedNetwork, requested != network {
            throw TonConnectError.unsupportedNetwork
        }
        guard address.hasPrefix("0:"), Data(tonHex: String(address.dropFirst(2)))?.count == 32,
              Data(tonHex: publicKey)?.count == 32, let boc = Data(base64Encoded: stateInit), !boc.isEmpty else {
            throw TonConnectError.invalidAccount
        }
        var items: [[String: Any]] = [["name": "ton_addr", "network": network.rawValue, "address": address,
                                       "publicKey": publicKey, "walletStateInit": stateInit]]
        if let payload = proposal.request.proofPayload {
            guard let proof, Data(base64Encoded: proof.signature)?.count == 64 else { throw TonConnectError.invalidAccount }
            items.append(["name": "ton_proof", "proof": ["timestamp": proof.timestamp, "payload": payload,
                "domain": ["value": proposal.domain, "lengthBytes": proposal.domain.utf8.count], "signature": proof.signature]])
        }
        for name in proposal.request.unsupportedItems {
            items.append(["name": name, "error": ["code": 400, "message": "Unsupported connection item."]])
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        // Older dApps and the official Test Runner also match the literal feature name.
        let features: [Any] = [
            ["name": "SendTransaction", "maxMessages": 1, "extraCurrencySupported": false],
            "SendTransaction"
        ]
        return try JSONSerialization.data(withJSONObject: ["event": "connect", "id": 0, "payload": ["items": items,
            "device": ["platform": "mac", "appName": "fearless-macos", "appVersion": version, "maxProtocolVersion": 2, "features": features]]])
    }

    private func listen(_ id: String) {
        guard let generation, listeners[id] == nil else { return }
        listeners[id] = Task { [weak self, bridge] in
            var delay = 1
            while !Task.isCancelled, self?.generation == generation,
                  let record = self?.records.first(where: { $0.grant.id == id }) {
                do {
                    if record.needsDelivery == true, self?.transaction?.session.id != id {
                        try await self?.deliverTransactionReply(record)
                    }
                    try await bridge.listen(channel: record.channel, after: record.cursor) { [weak self] message, cursor in
                        try await self?.receive(message, cursor: cursor, for: id, generation: generation)
                    }
                    delay = 1
                } catch { if Task.isCancelled { return } }
                try? await Task.sleep(for: .seconds(delay))
                delay = min(30, delay * 2)
            }
        }
    }

    private func receive(_ data: Data, cursor: String?, for id: String, generation: UUID) async throws {
        struct RPC: Decodable { let id: String; let method: String; let params: [String] }
        guard self.generation == generation, let record = records.first(where: { $0.grant.id == id }),
              let rpc = try? JSONDecoder().decode(RPC.self, from: data),
              let number = UInt64(rpc.id), String(number) == rpc.id else { return }
        if record.lastRequest == number, rpc.method == "sendTransaction", record.transactionReply != nil,
           transaction?.session.id != id {
            try await deliverTransactionReply(record)
            return
        }
        guard record.lastRequest.map({ number > $0 }) ?? true else { return }
        // Keep legacy grants disconnectable, but a mainnet grant cannot spend for the test site.
        if rpc.method == "sendTransaction", rpc.params.count == 1,
           record.grant.site != TonSwapTestnet.host || record.grant.network == .testnet {
            if transaction != nil || onTransactionChanged == nil || record.needsDelivery == true {
                let busy = try Self.rpcError(rpc.id, code: 1, message: "Finish the current wallet request first.")
                try await bridge.send(busy, channel: record.channel, topic: rpc.method, traceID: nil)
                return
            }
            guard let index = records.firstIndex(where: { $0.channel == record.channel }) else { return }
            var updated = records
            updated[index].lastRequest = number
            updated[index].cursor = cursor ?? record.cursor
            // Reserve this id before any signing or broadcast. After a restart a replay can
            // return the recorded result, but it must never prompt or submit the transfer twice.
            updated[index].transactionReply = try Self.rpcError(rpc.id, code: 0,
                message: "Wallet interrupted. Check account activity before submitting another transaction.")
            updated[index].needsDelivery = true
            try persist(updated)
            transaction = TonTransactionRequest(id: UUID(), session: record.grant, rpcID: rpc.id, parameters: rpc.params[0])
            return
        }
        let disconnect = rpc.method == "disconnect" && rpc.params.isEmpty
        let response: [String: Any]
        if disconnect { response = ["id": rpc.id, "result": [:]] }
        else if rpc.method == "sendTransaction" { response = ["id": rpc.id, "error": ["code": 1, "message": "Invalid transaction request."]] }
        else if rpc.method == "disconnect" { response = ["id": rpc.id, "error": ["code": 1, "message": "Invalid disconnect request."]] }
        else { response = ["id": rpc.id, "error": ["code": 400, "message": "Method not supported."]] }
        let wire = try JSONSerialization.data(withJSONObject: response)
        let topic = ["disconnect", "sendTransaction", "signMessage", "signData"].contains(rpc.method) ? rpc.method : "response"
        if disconnect {
            try remove(id)
            // Removing the session cancels its listener. Post the acknowledgement independently.
            let bridge = self.bridge
            try await Task { try await bridge.send(wire, channel: record.channel, topic: topic, traceID: nil) }.value
        } else {
            try await bridge.send(wire, channel: record.channel, topic: topic, traceID: nil)
            guard self.generation == generation, let index = records.firstIndex(where: { $0.channel == record.channel }) else { return }
            // Other calls cannot overwrite the transaction's reserved id while its reply is pending.
            guard records[index].needsDelivery != true else { return }
            var updated = records
            updated[index].transactionReply = nil
            updated[index].lastRequest = number
            if let cursor { updated[index].cursor = cursor }
            try persist(updated)
        }
    }

    public enum TransactionOutcome: Sendable {
        case sent(boc: String)
        case declined
        case failed(String)
        case invalid(String)
    }

    public func finish(_ request: TonTransactionRequest, outcome: TransactionOutcome) async throws {
        guard transaction == request, finishingTransaction != request.id,
              let index = records.firstIndex(where: { $0.grant == request.session }) else {
            throw TonConnectError.unavailableSession
        }
        finishingTransaction = request.id
        defer { if finishingTransaction == request.id { finishingTransaction = nil } }
        let data: Data
        switch outcome {
        case .sent(let boc):
            data = try JSONSerialization.data(withJSONObject: ["id": request.rpcID, "result": boc])
        case .declined: data = try Self.rpcError(request.rpcID, code: 300, message: "User declined the transaction.")
        case .failed(let text): data = try Self.rpcError(request.rpcID, code: 0, message: text)
        case .invalid(let text): data = try Self.rpcError(request.rpcID, code: 1, message: text)
        }
        var updated = records
        updated[index].transactionReply = data
        updated[index].needsDelivery = true
        defer { if transaction == request { transaction = nil } }
        try persist(updated)
        do { try await deliverTransactionReply(updated[index]) }
        catch {
            // Reconnect and retry only delivery of the saved result.
            listeners.removeValue(forKey: request.session.id)?.cancel()
            if generation != nil { listen(request.session.id) }
            throw error
        }
    }

    private func deliverTransactionReply(_ record: Record) async throws {
        guard let wire = record.transactionReply else { return }
        try await bridge.send(wire, channel: record.channel, topic: "sendTransaction", traceID: nil)
        guard let index = records.firstIndex(where: { $0.channel == record.channel }),
              records[index].transactionReply == wire, records[index].needsDelivery == true else { return }
        var updated = records
        updated[index].needsDelivery = false
        try persist(updated)
    }

    private static func rpcError(_ id: String, code: Int, message: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["id": id, "error": ["code": code, "message": message]])
    }
}
