import Foundation
import Observation
import TonConnect
import WalletCore

@Observable @MainActor
public final class TonWebsitesModel {
    private let services: WalletServices
    private let transport: TonConnectTransport
    private(set) var pending: TonConnectRequest?
    /// Session of the website that opened the wallet for a request while it was locked.
    private var returning: String?
    private var state: VaultState?
    private var generation = 0
    private var selectionVersion = 0

    private(set) var transaction: TonTransactionRequest?
    private(set) var transferReview: TonWebsiteTransferReview?
    private var transferTask: Task<Void, Never>?

    private(set) var proposal: TonConnectProposal?
    private(set) var network: TonNetwork = .mainnet
    private(set) var sessions: [TonConnectSession] = []
    private(set) var busy = false
    private(set) var presentation = 0
    var notice: String?
    var failure: String?
    /// Why the transaction under review was stopped before anything was signed. It stays
    /// open: the user reads the message and approves again, or declines.
    private(set) var earlierTransfer: EarlierTransferStop?
    private(set) var submitted = SubmittedTransfers()

    public convenience init(services: WalletServices, profile: String? = nil) {
        self.init(services: services, transport: TonConnectTransport(profile: profile))
    }

    init(services: WalletServices, transport: TonConnectTransport) {
        self.services = services
        self.transport = transport
        transport.onTransactionChanged = { [weak self] request in self?.transactionChanged(request) }
        transport.onSessionsChanged = { [weak self] value in
            guard let self, self.state == .unlocked else { return }
            self.sessions = value
        }
    }

    func vaultChanged(_ newState: VaultState) {
        guard newState != state else { return }
        let previous = state
        state = newState
        generation += 1
        busy = false
        // The browser may deliver a malformed link before the initial vault state arrives.
        if previous != nil { failure = nil }
        if newState != .unlocked {
            proposal = nil
            sessions = []
            transport.stop()
            if previous == .unlocked || (newState == .uninitialized && previous != nil) {
                pending = nil
                returning = nil
                notice = nil
            }
            if newState == .uninitialized {
                earlierTransfer = nil
                submitted = .init()
                do { try transport.forgetAll() } catch { failure = error.localizedDescription }
            }
            return
        }
        do {
            try transport.start()
            sessions = transport.sessions
        } catch { failure = error.localizedDescription; return }
        Task { await reconcileAccounts() }
        if let request = pending {
            pending = nil
            returning = nil
            Task { await prepare(request) }
        } else if let id = returning {
            returning = nil
            showReturn(to: id)
            // A connected website's request presents itself when it arrives. This message has to.
            if failure != nil { presentation += 1 }
        }
    }

    func selectionChanged() { selectionVersion += 1 }

    func reconcileAccounts() async {
        guard state == .unlocked else { return }
        let version = generation
        do {
            let wallets = try await services.wallets.wallets()
            guard version == generation else { return }
            walletsChanged(Set(wallets.filter(\.hasRecoveryPhrase).map(\.id)))
        } catch { if version == generation { failure = error.localizedDescription } }
    }

    func walletsChanged(_ eligible: Set<WalletID>) {
        guard state == .unlocked else { return }
        do { try transport.removeSessions(except: eligible) }
        catch { failure = error.localizedDescription }
    }

    // Present after Launch Services finishes activating the main window for this URL.
    func openFromBrowser(_ url: URL) async {
        presentation += 1
        // The SDK reopens an already connected desktop wallet with only its session id.
        // Incoming requests still arrive authenticated through the encrypted bridge.
        if let id = TonConnectRequest.returningSession(url.absoluteString) {
            guard state == .unlocked else {
                returning = id
                failure = nil
                notice = "A website is waiting for you. Unlock your wallet to see its request."
                return
            }
            showReturn(to: id)
            return
        }
        await open(url.absoluteString)
    }

    /// Says what to expect when a website brings the wallet forward and no request is on screen yet.
    private func showReturn(to id: String) {
        guard !busy, proposal == nil, transaction == nil else { return }
        if let session = sessions.first(where: { $0.id == id }) {
            failure = nil
            notice = "Connected to \(session.site). Its requests appear here."
        } else {
            notice = nil
            failure = "This website isn’t connected to Fearless on this Mac anymore. Disconnect the wallet on the website, then connect it again."
        }
    }

    func open(_ input: String) async {
        do {
            let request = try TonConnectRequest.parse(input)
            guard !busy, proposal == nil, transaction == nil else {
                failure = "Finish reviewing the current website first."
                return
            }
            failure = nil
            guard state == .unlocked else {
                pending = request
                notice = "TON Connect link ready. Unlock your wallet to review the website."
                return
            }
            await prepare(request)
        } catch { failure = error.localizedDescription }
    }

    private func prepare(_ request: TonConnectRequest) async {
        guard !busy, proposal == nil, state == .unlocked else { return }
        busy = true
        notice = "Loading website details…"
        let version = generation
        defer { if generation == version { busy = false; notice = nil } }
        do {
            let details = try await transport.prepare(request)
            guard version == generation else { return }
            network = request.requestedNetwork ?? .mainnet
            proposal = details
        } catch { if version == generation { failure = error.localizedDescription } }
    }

    func selectNetwork(_ network: TonNetwork) {
        guard !busy, let proposal, proposal.request.requestedNetwork == nil else { return }
        self.network = network
    }

    func approve(walletID: WalletID, account: TonWebsiteAccount, approval: UserApproval?) async {
        guard !busy, state == .unlocked, let proposal, let signer = services.tonAccounts else { return }
        let version = generation
        let selection = selectionVersion
        busy = true
        failure = nil
        defer { if generation == version { busy = false } }
        do {
            let current = try await signer.tonAccount(for: walletID)
            // Equivalent StateInit bags can serialize their cells in a different order.
            guard account.rawAddress == current.rawAddress, account.publicKey == current.publicKey,
                  selection == selectionVersion, version == generation else { return }
            var proof: TonConnectProof?
            if let payload = proposal.request.proofPayload {
                guard let approval else { return }
                let timestamp = UInt64(Date().timeIntervalSince1970)
                let bytes = try await signer.signTonProof(walletID: walletID, address: account.rawAddress, domain: proposal.domain,
                                                          payload: payload, timestamp: timestamp, approval: approval)
                proof = TonConnectProof(timestamp: timestamp, signature: bytes.base64EncodedString())
            }
            guard await services.vault.state() == .unlocked, selection == selectionVersion, version == generation else { return }
            try await transport.approve(proposal, walletID: walletID, address: account.rawAddress, publicKey: account.publicKey,
                                        stateInit: current.stateInit, network: network, proof: proof)
            guard version == generation else { return }
            self.proposal = nil
            notice = "Connected to \(proposal.site). You can return to the website."
        } catch WalletError.biometricsCancelled {
            // The user dismissed Touch ID; the request stays open.
        } catch { if version == generation { failure = error.localizedDescription } }
    }

    func decline() async {
        guard !busy, let proposal else { return }
        let version = generation
        busy = true
        defer { if generation == version { busy = false } }
        self.proposal = nil
        failure = nil
        notice = "Connection declined."
        do { try await transport.reject(proposal) }
        catch { if version == generation { failure = error.localizedDescription } }
    }

    func disconnect(_ id: String) async {
        guard !busy, state == .unlocked else { return }
        let version = generation
        busy = true
        defer { if generation == version { busy = false } }
        do {
            try await transport.disconnect(id)
            if generation == version { failure = nil; notice = "Website disconnected." }
        } catch { if version == generation { failure = error.localizedDescription } }
    }

    private func transactionChanged(_ request: TonTransactionRequest?) {
        transferTask?.cancel()
        transferTask = nil
        transferReview = nil
        transaction = request
        guard let request else { return }
        guard state == .unlocked, !busy, proposal == nil, let signer = services.tonAccounts else {
            transferTask = Task { try? await transport.finish(request, outcome: .invalid("Wallet is busy.")) }
            return
        }
        failure = nil
        notice = nil
        earlierTransfer = nil
        presentation += 1
        transferTask = Task {
            do {
                let review = try await signer.reviewTonTransaction(walletID: request.session.walletID,
                    address: request.session.address, network: request.session.network,
                    requestID: request.session.id + "/" + request.rpcID, parameters: request.parameters)
                guard !Task.isCancelled, transaction == request else { return }
                transferReview = review
            } catch {
                guard !Task.isCancelled, transaction == request else { return }
                failure = error.localizedDescription
                try? await transport.finish(request, outcome: .invalid(error.websiteMessage))
            }
        }
    }

    func sendTransaction(_ approval: UserApproval) {
        guard state == .unlocked, !busy, let request = transaction, let review = transferReview,
              let signer = services.tonAccounts else { return }
        let version = generation
        busy = true
        failure = nil
        earlierTransfer = nil
        transferTask = Task {
            defer { if generation == version { busy = false } }
            do {
                guard review.expires > UInt64(Date().timeIntervalSince1970) else {
                    let message = "The TON transaction expired before confirmation."
                    failure = message
                    try await transport.finish(request, outcome: .invalid(message))
                    return
                }
                let sent = try await signer.sendTonTransaction(walletID: request.session.walletID, review: review, approval: approval)
                // The message is on its way, also when the website's session ended meanwhile.
                submitted.add(sent.hash, on: request.session.network.chainID)
                guard !Task.isCancelled, transaction == request, generation == version else { return }
                try await transport.finish(request, outcome: .sent(boc: sent.boc))
            } catch WalletError.biometricsCancelled {
                // The user dismissed Touch ID; nothing was signed and the request stays open.
            } catch {
                guard !Task.isCancelled, generation == version else { return }
                if let stop = EarlierTransferStop(error) {
                    earlierTransfer = stop
                    return
                }
                failure = error.localizedDescription
                if transaction == request, ![.wrongPassword, .biometricsUnavailable].contains(error as? WalletError) {
                    try? await transport.finish(request, outcome: .failed(error.websiteMessage))
                }
            }
        }
    }

    /// These messages were on a visible screen.
    func acknowledge(_ receipts: [TransferReceipt]) async {
        guard !receipts.isEmpty else { return }
        submitted.markRead(receipts)
        await services.transfers.acknowledge(receipts)
    }

    func dismissEarlierTransfer() { earlierTransfer = nil }
    func dismissSubmitted() { submitted = .init() }

    func declineTransaction() async {
        guard !busy, let request = transaction else { return }
        let version = generation
        busy = true
        earlierTransfer = nil
        defer { if generation == version { busy = false } }
        do {
            try await transport.finish(request, outcome: .declined)
            if generation == version { notice = "Transaction declined." }
        } catch { if generation == version { failure = error.localizedDescription } }
    }

    nonisolated static func selectQR(_ values: [String]) throws -> String {
        let links = Set(values.filter { (try? TonConnectRequest.parse($0)) != nil })
        guard let link = links.first else { throw TonWebsiteQRError.missing }
        guard links.count == 1 else { throw TonWebsiteQRError.multiple }
        return link
    }
}

private enum TonWebsiteQRError: LocalizedError {
    case missing, multiple
    var errorDescription: String? {
        switch self {
        case .missing: "No TON Connect QR code was found. Show the website’s full wallet connection code."
        case .multiple: "Several TON Connect codes were found. Choose an image containing just the website you want."
        }
    }
}
