import Foundation

final class CrowdloanSubmissionState {
    private enum State: Equatable { case idle, preparing(UUID), submitting(UUID) }
    private var state: State = .idle

    func begin(_ request: UUID) -> Bool {
        guard state == .idle else { return false }
        state = .preparing(request)
        return true
    }

    func beginExtrinsic(_ request: UUID) -> Bool {
        guard state == .preparing(request) else { return false }
        state = .submitting(request)
        return true
    }

    func failPreparation(_ request: UUID) -> Bool {
        guard state == .preparing(request) else { return false }
        state = .idle
        return true
    }

    func completeExtrinsic(_ request: UUID) -> Bool {
        guard state == .submitting(request) else { return false }
        state = .idle
        return true
    }
}
