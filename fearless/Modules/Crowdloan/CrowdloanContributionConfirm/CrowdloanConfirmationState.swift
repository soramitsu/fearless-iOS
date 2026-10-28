import Foundation

final class CrowdloanConfirmationState {
    private enum State: Equatable { case idle, validating(UUID), submitting(UUID), completed }
    private var state: State = .idle

    func beginValidation() -> UUID? {
        guard state == .idle else { return nil }
        let request = UUID()
        state = .validating(request)
        return request
    }

    func invalidateValidation() {
        if case .validating = state {
            state = .idle
        }
    }

    func validationFailed(_ request: UUID) {
        if state == .validating(request) {
            state = .idle
        }
    }

    func beginSubmission(_ request: UUID) -> Bool {
        guard state == .validating(request) else { return false }
        state = .submitting(request)
        return true
    }

    func completeSubmission(_ request: UUID, result: Result<String, Error>) -> Bool {
        guard state == .submitting(request) else { return false }
        if case .success = result {
            state = .completed
        } else {
            state = .idle
        }
        return true
    }

    func own(_ validator: DataValidating, request: UUID) -> DataValidating {
        CrowdloanOwnedValidation(validator: validator, isCurrent: { [weak self] in
            self?.state == .validating(request)
        }, onFailure: { [weak self] in self?.validationFailed(request) })
    }
}

private struct CrowdloanOwnedValidation: DataValidating {
    let validator: DataValidating
    let isCurrent: () -> Bool
    let onFailure: () -> Void

    func validate(notifying delegate: DataValidatingDelegate) -> DataValidationProblem? {
        guard isCurrent() else { return .error }
        let problem = validator.validate(notifying: delegate)
        if case .error? = problem {
            onFailure()
        }
        return problem
    }
}
