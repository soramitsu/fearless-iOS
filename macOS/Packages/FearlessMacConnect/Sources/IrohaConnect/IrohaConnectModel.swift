import Foundation
import Observation
import WalletCore

public enum IrohaConnectPhase: Equatable {
    case idle
    case connecting
    case review(site: String, network: IrohaConnectNetwork)
    case connected(site: String, account: String, network: IrohaConnectNetwork)
}

@Observable @MainActor
public final class IrohaConnectModel {
    public private(set) var phase: IrohaConnectPhase = .idle
    public private(set) var transactionPermissionRequested = false
    public private(set) var transaction: IrohaReviewedTransaction?
    /// The website sent the transaction under review after another one had expired on screen.
    public private(set) var replacesExpired = false
    public private(set) var presentation = 0
    public private(set) var busy = false
    public var failure: String?
    public var notice: String?
    /// Why the transaction under review was not signed. It stays open: the user reads
    /// the message and signs again, or declines.
    public private(set) var earlierTransfer: EarlierTransferStop?
    public var hasPendingLink: Bool { pending != nil }

    private let signer: (any IrohaConnectSigning)?
    private let verifyNetwork: @Sendable (IrohaConnectNetwork, IrohaConnectNetworkID) async throws -> Void
    private let socketFactory: (IrohaConnectWalletURI) -> any IrohaSocket
    private var vault: VaultState?
    private var pending: IrohaConnectWalletURI?
    private var session: IrohaPairingSession?
    private var socket: (any IrohaSocket)?
    private var reader: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var transactionTimeout: Task<Void, Never>?
    private var approvingWallet: WalletID?
    private var lastExpired = false
    private let readReceipts: @Sendable ([TransferReceipt]) async -> Void

    public convenience init(services: WalletServices) {
        self.init(signer: services.irohaConnect, readReceipts: { [transfers = services.transfers] in await transfers.acknowledge($0) },
                  verifyNetwork: IrohaNetworkDiscovery.verify, socketFactory: IrohaRelaySocket.init)
    }

    init(signer: (any IrohaConnectSigning)?, readReceipts: @escaping @Sendable ([TransferReceipt]) async -> Void = { _ in },
         verifyNetwork: @escaping @Sendable (IrohaConnectNetwork, IrohaConnectNetworkID) async throws -> Void,
         socketFactory: @escaping (IrohaConnectWalletURI) -> any IrohaSocket) {
        self.signer = signer
        self.readReceipts = readReceipts
        self.verifyNetwork = verifyNetwork
        self.socketFactory = socketFactory
    }

    public func open(_ input: String) async {
        presentation += 1
        do {
            let link = try IrohaPairingInput.handoff(input.trimmingCharacters(in: .whitespacesAndNewlines))
            // A second QR or browser launch must never replace a request under review.
            if let existing = session?.handoff ?? pending {
                guard existing == link else {
                    failure = "Finish or disconnect the current Iroha Connect session before opening another link."
                    return
                }
                return
            }
            failure = nil
            if vault == .unlocked { try start(link) }
            else {
                pending = link
                notice = "Unlock your wallet to review the website connection."
            }
        } catch { failure = error.localizedDescription }
    }

    public func vaultChanged(_ state: VaultState) async {
        guard vault != state else { return }
        let previous = vault
        vault = state
        if state != .unlocked {
            if previous == .unlocked || (state == .uninitialized && previous != nil) {
                disconnect()
            }
            return
        }
        if let link = pending {
            pending = nil
            do { try start(link) }
            catch { failure = error.localizedDescription }
        }
    }

    public func walletsChanged(_ wallets: Set<WalletID>) {
        if let approvingWallet, !wallets.contains(approvingWallet) { disconnect() }
    }

    public func approve(walletID: WalletID, approval: UserApproval, allowTransactions: Bool = false) async {
        guard vault == .unlocked, !busy, case let .review(site, network) = phase, let session, let socket, let signer else { return }
        busy = true
        failure = nil
        approvingWallet = walletID
        defer { if self.session === session { busy = false } }
        do {
            let challenge = try session.challenge(allowTransactions: allowTransactions)
            let proof = try await signer.approveConnection(walletID: walletID, approval: approval, challenge: challenge)
            guard self.session === session, vault == .unlocked else { return }
            let frame = try session.approve(proof)
            do {
                try await socket.send(frame)
                guard self.session === session else { return }
                phase = .connected(site: site, account: proof.accountID, network: network)
                scheduleTimeout(seconds: 900, message: "The Iroha Connect session expired.")
            } catch {
                if self.session === session { finish(failure: Self.relayFailure) }
            }
        } catch {
            guard self.session === session else { return }
            approvingWallet = nil
            report(error)
        }
    }

    /// Signs the transaction that the user reviewed. When the website has replaced it in the meantime, nothing is signed.
    public func signTransaction(_ transaction: IrohaReviewedTransaction, approval: UserApproval) async {
        guard vault == .unlocked, !busy, self.transaction == transaction,
              let session, let signer, let wallet = approvingWallet else { return }
        busy = true
        failure = nil
        earlierTransfer = nil
        defer { if self.session === session { busy = false } }
        do {
            try transaction.checkTime()
            let signature = try await signer.signTransaction(walletID: wallet, approval: approval, transaction: transaction)
            guard self.session === session, vault == .unlocked, self.transaction == transaction else { return }
            let frame = try session.completeTransaction(transaction, signature: signature)
            await sendDecision(frame, session: session)
        } catch {
            guard self.session === session, self.transaction == transaction else { return }
            if transaction.expiry <= Date() { return await expire(session) }
            earlierTransfer = EarlierTransferStop(error)
            if earlierTransfer == nil { report(error) }
        }
    }

    /// A dismissed Touch ID prompt is the user's own choice: the request stays open and there is nothing to report.
    private func report(_ error: Error) {
        if case WalletError.biometricsCancelled = error { return }
        failure = error.localizedDescription
    }

    /// Answers a transaction whose time ran out. The website can send a new one over the same connection.
    private func expire(_ session: IrohaPairingSession) async {
        do {
            try await sendDecision(session.declineTransaction(expired: true), session: session)
            guard self.session === session else { return }
            lastExpired = true
            failure = "This transaction expired. Request a new transaction from the website."
        } catch { if self.session === session { finish(failure: error.localizedDescription) } }
    }

    /// These messages were on a visible screen.
    public func acknowledge(_ receipts: [TransferReceipt]) async {
        if !receipts.isEmpty { await readReceipts(receipts) }
    }

    public func dismissEarlierTransfer() { earlierTransfer = nil }

    public func declineTransaction() async {
        guard !busy, transaction != nil, let session else { return }
        do {
            busy = true
            defer { if self.session === session { busy = false } }
            try await sendDecision(session.declineTransaction(), session: session)
        } catch { if self.session === session { finish(failure: error.localizedDescription) } }
    }

    private func sendDecision(_ frame: Data, session: IrohaPairingSession) async {
        guard let socket else { return }
        transactionTimeout?.cancel()
        transactionTimeout = nil
        transaction = nil
        replacesExpired = false
        failure = nil
        earlierTransfer = nil
        do { try await socket.send(frame) }
        catch { if self.session === session { finish(failure: Self.relayFailure) } }
    }

    public func disconnect() {
        let finalFrame = try? session?.goodbye()
        let transport = socket
        finish(failure: nil, closeSocket: finalFrame == nil)
        if let finalFrame, let transport {
            // Bound a best-effort protocol Close even if the network has disappeared.
            let abort = Task {
                try await Task.sleep(for: .seconds(1))
                transport.close()
            }
            Task {
                try? await transport.send(finalFrame)
                abort.cancel()
                transport.close()
            }
        }
    }

    private func start(_ link: IrohaConnectWalletURI) throws {
        guard signer != nil else { throw IrohaConnectError.invalidAccount }
        let session = try IrohaPairingSession(link)
        self.session = session
        notice = nil
        failure = nil
        phase = .connecting
        scheduleTimeout(seconds: 25, message: "The website did not send a pairing request. Create a fresh link and try again.")
        reader = Task { [weak self, verifyNetwork, socketFactory] in
            do {
                try await verifyNetwork(session.network, link.networkID)
                guard self?.session === session, !Task.isCancelled else { return }
                let socket = socketFactory(link)
                self?.socket = socket
                while !Task.isCancelled {
                    let data = try await socket.receive()
                    guard let self, self.session === session else { return }
                    switch try session.receive(data) {
                    case let .review(site):
                        transactionPermissionRequested = session.transactionPermissionRequested
                        phase = .review(site: site, network: session.network)
                        presentation += 1
                        scheduleTimeout(seconds: 90, message: "The website connection request expired.")
                    case let .transaction(request):
                        transaction = request
                        replacesExpired = lastExpired
                        lastExpired = false
                        transactionTimeout = Task { [weak self] in
                            do { try await Task.sleep(for: .seconds(max(0, request.expiry.timeIntervalSinceNow))) }
                            catch { return }
                            guard let self, self.session === session, transaction == request else { return }
                            transactionTimeout = nil // Its cancellation would stop the answer below.
                            // A signature under way answers the website when it ends.
                            if !busy { await expire(session) }
                        }
                        failure = nil
                        earlierTransfer = nil
                        presentation += 1
                    case let .reply(frame): try await socket.send(frame)
                    case let .refused(frame, reason):
                        try await socket.send(frame)
                        guard self.session === session else { return }
                        failure = reason
                    case .ignored: continue
                    case .closed:
                        finish(failure: nil)
                        return
                    }
                }
            } catch {
                guard let self, self.session === session else { return }
                let message = (error as? IrohaConnectError)?.localizedDescription
                    ?? (error as? IrohaNetworkDiscovery.Failure)?.localizedDescription
                    ?? Self.relayFailure
                finish(failure: message)
            }
        }
    }

    private static let relayFailure = "The Iroha Connect relay closed the connection. Create a fresh link on the website and try again."

    private func scheduleTimeout(seconds: Int, message: String) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            self?.finish(failure: message)
        }
    }

    private func finish(failure: String?, closeSocket: Bool = true) {
        session = nil
        transactionTimeout?.cancel()
        transactionTimeout = nil
        transaction = nil
        replacesExpired = false
        lastExpired = false
        transactionPermissionRequested = false
        pending = nil
        timeout?.cancel()
        timeout = nil
        if closeSocket {
            reader?.cancel()
            socket?.close()
        }
        reader = nil
        socket = nil
        approvingWallet = nil
        phase = .idle
        busy = false
        notice = nil
        self.failure = failure
    }
}

@MainActor
protocol IrohaSocket: AnyObject {
    func receive() async throws -> Data
    func send(_ frame: Data) async throws
    func close()
}

@MainActor
private final class IrohaRelaySocket: IrohaSocket {
    private let session: URLSession
    private let task: URLSessionWebSocketTask

    init(_ handoff: IrohaConnectWalletURI) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 25
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        var request = URLRequest(url: handoff.webSocketURL)
        request.setValue("Bearer \(handoff.token)", forHTTPHeaderField: "Authorization")
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = IrohaConnectWireCodec.maximumFrameSize
        task.resume()
    }

    func receive() async throws -> Data {
        guard case let .data(data) = try await task.receive() else { throw IrohaConnectError.unsupportedFrameKind }
        return data
    }

    func send(_ frame: Data) async throws { try await task.send(.data(frame)) }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
