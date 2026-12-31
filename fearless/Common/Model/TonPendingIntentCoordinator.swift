import Foundation
import BigInt
import TonAPI
import TonSwift

actor TonPendingIntentCoordinator {
    enum BeginResult: Sendable {
        case fresh
        case retry(TonPendingSignedIntent)
        case recoverDifferent(TonPendingSignedIntent)

        var earlier: TonPendingSignedIntent? {
            switch self {
            case .fresh: return nil
            case let .retry(pending), let .recoverDifferent(pending): return pending
            }
        }
    }

    static let shared = TonPendingIntentCoordinator(
        journal: TonKeychainPendingIntentJournal()
    )

    private enum State {
        case preparing(TonTransferIntentIdentity)
        case pending(TonPendingSignedIntent)
        case retrying(TonPendingSignedIntent)
    }

    private let journal: TonPendingIntentJournaling
    private var statesBySender: [String: State] = [:]
    /// The messages this run found that nobody can verify. Once the user has seen that, their record goes too.
    private var unverifiedHashes: Set<String> = []

    init(journal: TonPendingIntentJournaling) {
        self.journal = journal
    }

    #if DEBUG
        init() {
            journal = TonInMemoryPendingIntentJournal()
        }
    #endif

    func pending(senderRaw: String) throws -> TonPendingSignedIntent? {
        switch statesBySender[senderRaw] {
        case let .pending(pending), let .retrying(pending): return pending
        case .preparing: return nil
        case .none: return try journal.load(senderRaw: senderRaw)
        }
    }

    func begin(_ identity: TonTransferIntentIdentity) throws -> BeginResult {
        if statesBySender[identity.coordinationKey] == nil,
           let persisted = try journal.load(senderRaw: identity.coordinationKey) {
            statesBySender[identity.coordinationKey] = .pending(persisted)
        }

        guard let state = statesBySender[identity.coordinationKey] else {
            statesBySender[identity.coordinationKey] = .preparing(identity)
            return .fresh
        }

        switch state {
        case let .preparing(existing):
            if existing == identity {
                throw TonSendServiceError.sendAlreadyInFlight(senderAddress: identity.sender)
            }
            throw TonSendServiceError.differentPendingIntent(senderAddress: identity.sender)
        case let .pending(pending):
            statesBySender[identity.coordinationKey] = .retrying(pending)
            return pending.identity == identity ? .retry(pending) : .recoverDifferent(pending)
        case let .retrying(pending):
            if pending.identity == identity {
                throw TonSendServiceError.sendAlreadyInFlight(senderAddress: identity.sender)
            }
            throw TonSendServiceError.differentPendingIntent(senderAddress: identity.sender)
        }
    }

    func reserve(_ pending: TonPendingSignedIntent) throws {
        guard case let .preparing(identity) = statesBySender[pending.identity.coordinationKey],
              identity == pending.identity
        else {
            throw TonSendServiceError.sendAlreadyInFlight(senderAddress: pending.identity.sender)
        }
        try journal.save(pending)
        statesBySender[pending.identity.coordinationKey] = .pending(pending)
    }

    func recordEmulation(
        _ emulation: TonEmulationResult,
        for identity: TonTransferIntentIdentity
    ) throws {
        let storedPending: TonPendingSignedIntent
        let isRetrying: Bool
        switch statesBySender[identity.coordinationKey] {
        case let .pending(value):
            storedPending = value
            isRetrying = false
        case let .retrying(value):
            storedPending = value
            isRetrying = true
        default:
            throw TonSendServiceError.sendAlreadyInFlight(senderAddress: identity.sender)
        }
        guard storedPending.identity == identity else {
            throw TonSendServiceError.differentPendingIntent(senderAddress: identity.sender)
        }
        var updatedPending = storedPending
        updatedPending.emulation = emulation
        try journal.save(updatedPending)
        statesBySender[identity.coordinationKey] = isRetrying ? .retrying(updatedPending) : .pending(updatedPending)
    }

    func recordConfirmed(_ pending: TonPendingSignedIntent) throws -> TonPendingSignedIntent {
        let storedPending: TonPendingSignedIntent
        switch statesBySender[pending.identity.coordinationKey] {
        case let .pending(value), let .retrying(value):
            storedPending = value
        default:
            throw TonSendServiceError.sendAlreadyInFlight(senderAddress: pending.identity.sender)
        }
        guard storedPending.identity == pending.identity,
              storedPending.message.messageHashHex == pending.message.messageHashHex
        else {
            throw TonSendServiceError.differentPendingIntent(senderAddress: pending.identity.sender)
        }
        var confirmedPending = storedPending
        confirmedPending.confirmed = true
        try journal.save(confirmedPending)
        statesBySender[pending.identity.coordinationKey] = .pending(confirmedPending)
        return confirmedPending
    }

    func retainPending(_ pending: TonPendingSignedIntent) throws {
        let storedPending: TonPendingSignedIntent
        switch statesBySender[pending.identity.coordinationKey] {
        case let .pending(value), let .retrying(value):
            storedPending = value
        default:
            throw TonSendServiceError.sendAlreadyInFlight(senderAddress: pending.identity.sender)
        }
        guard storedPending.identity == pending.identity,
              storedPending.message.messageHashHex == pending.message.messageHashHex
        else {
            throw TonSendServiceError.differentPendingIntent(senderAddress: pending.identity.sender)
        }

        // Recovery tasks may finish after another task has durably confirmed this bearer.
        // Preserve the most advanced phase and write it before changing actor state so a
        // failed durable write can never leave memory ahead of the journal.
        let retained: TonPendingSignedIntent
        if storedPending.confirmed ||
            (storedPending.emulation != nil && pending.emulation == nil) {
            retained = storedPending
        } else {
            retained = pending
        }
        try journal.save(retained)
        statesBySender[pending.identity.coordinationKey] = .pending(retained)
    }

    /// The user is about to be told that nobody can say whether `pending` went through. Its record, which this
    /// leaves as it is, stays until then.
    func retainUnverified(_ pending: TonPendingSignedIntent) {
        let key = pending.identity.coordinationKey
        guard case let .retrying(stored) = statesBySender[key], stored.message == pending.message else {
            return
        }
        statesBySender[key] = .pending(stored)
        unverifiedHashes.insert(stored.message.messageHashHex)
    }

    /// The chain has proved that `pending` was not sent and never will be. Its record goes, and `identity` is next.
    func replaceUnsent(
        _ pending: TonPendingSignedIntent,
        with identity: TonTransferIntentIdentity
    ) throws {
        let key = pending.identity.coordinationKey
        guard case let .retrying(stored) = statesBySender[key],
              !stored.confirmed,
              stored.message == pending.message,
              identity.coordinationKey == key
        else {
            throw TonSendServiceError.differentPendingIntent(senderAddress: pending.identity.sender)
        }
        try journal.delete(senderRaw: key, expectedMessageHashHex: stored.message.messageHashHex)
        unverifiedHashes.remove(stored.message.messageHashHex)
        statesBySender[key] = .preparing(identity)
    }

    func abortBeforeExposure(_ identity: TonTransferIntentIdentity) {
        guard case let .preparing(existing) = statesBySender[identity.coordinationKey],
              existing == identity
        else {
            return
        }
        statesBySender.removeValue(forKey: identity.coordinationKey)
    }

    /// The user has seen what became of a message: that it went through, or that nobody can say whether it did. Only
    /// the user settles the second one; a website's reply goes through `acknowledgeConfirmed` alone.
    func acknowledgeSeen(
        senderRaw: String,
        identity: TonTransferIntentIdentity,
        messageHashHex: String
    ) throws {
        guard unverifiedHashes.contains(messageHashHex) else {
            return try acknowledgeConfirmed(senderRaw: senderRaw, identity: identity, messageHashHex: messageHashHex)
        }
        guard case let .pending(pending) = statesBySender[senderRaw],
              pending.identity == identity,
              pending.message.messageHashHex == messageHashHex
        else {
            throw TonSendServiceError.differentPendingIntent(senderAddress: senderRaw)
        }
        try journal.delete(senderRaw: senderRaw, expectedMessageHashHex: messageHashHex)
        statesBySender.removeValue(forKey: senderRaw)
        unverifiedHashes.remove(messageHashHex)
    }

    func acknowledgeConfirmed(
        senderRaw: String,
        identity: TonTransferIntentIdentity,
        messageHashHex: String
    ) throws {
        if statesBySender[senderRaw] == nil,
           let persisted = try journal.load(senderRaw: senderRaw) {
            statesBySender[senderRaw] = .pending(persisted)
        }
        let pending: TonPendingSignedIntent
        switch statesBySender[senderRaw] {
        case let .pending(value), let .retrying(value):
            pending = value
        default:
            throw TonSendServiceError.sendAlreadyInFlight(senderAddress: senderRaw)
        }
        guard pending.confirmed,
              pending.identity == identity,
              pending.message.messageHashHex == messageHashHex
        else {
            throw TonSendServiceError.differentPendingIntent(senderAddress: senderRaw)
        }
        try journal.delete(
            senderRaw: senderRaw,
            expectedMessageHashHex: pending.message.messageHashHex
        )
        statesBySender.removeValue(forKey: senderRaw)
    }
}
