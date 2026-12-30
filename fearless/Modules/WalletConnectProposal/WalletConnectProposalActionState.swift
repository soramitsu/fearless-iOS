import Foundation

final class WalletConnectProposalActionState {
    private enum State: Equatable {
        case ready
        case validating(UUID)
        case submitting(UUID)
        case finished
    }

    private let lock = NSLock()
    private var state: State = .ready
    private var dismissed = false
    private var didHandleDisappearance = false

    var isDismissed: Bool { lock.withLock { dismissed } }

    func begin(validating: Bool) -> UUID? {
        lock.withLock {
            guard !dismissed, state == .ready else { return nil }
            let id = UUID()
            state = validating ? .validating(id) : .submitting(id)
            return id
        }
    }

    func claimValidation(_ id: UUID) -> Bool {
        lock.withLock {
            guard !dismissed, state == .validating(id) else { return false }
            state = .submitting(id)
            return true
        }
    }

    func finish(id: UUID, succeeded: Bool) -> Bool {
        lock.withLock {
            guard state == .submitting(id) else { return false }
            state = succeeded ? .finished : .ready
            return !dismissed
        }
    }

    func dismiss() -> Bool {
        lock.withLock {
            guard !dismissed else { return false }
            dismissed = true
            return true
        }
    }

    func disappear(rejectProposal: Bool) -> UUID? {
        lock.withLock {
            guard !didHandleDisappearance else { return nil }
            didHandleDisappearance = true
            dismissed = true
            guard rejectProposal else { return nil }
            switch state {
            case .ready, .validating:
                let id = UUID()
                state = .submitting(id)
                return id
            case .submitting, .finished:
                return nil
            }
        }
    }
}
