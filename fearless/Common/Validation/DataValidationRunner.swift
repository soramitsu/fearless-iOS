import Foundation

final class DataValidationRunner {
    let validators: [DataValidating]

    private var activeRun: UUID?
    private var pendingWarning: UUID?
    private weak var pendingContinuation: WarningContinuation?
    private var savedClosure: DataValidationRunnerCompletion?

    init(validators: [DataValidating]) {
        self.validators = validators
    }

    private func runValidation(from startIndex: Int, run: UUID) {
        for index in startIndex ..< validators.count {
            let continuation = WarningContinuation()
            let problem = validators[index].validate(notifying: continuation)

            // A validator can start a replacement run while presenting a problem.
            guard activeRun == run else {
                continuation.invalidate()
                return
            }

            switch problem {
            case .warning:
                let warning = UUID()
                pendingWarning = warning
                pendingContinuation = continuation
                if continuation.waitForAcknowledgement({
                    self.resumeWarning(run: run, warning: warning, nextIndex: index + 1)
                }) {
                    return
                }
                // A synchronous acknowledgement is consumed only after validate returns.
                pendingWarning = nil
                pendingContinuation = nil
            case .error:
                continuation.invalidate()
                finishRun()
                return
            case nil:
                continuation.invalidate()
            }
        }

        guard activeRun == run else { return }
        let completion = savedClosure
        finishRun()
        completion?()
    }

    private func resumeWarning(run: UUID, warning: UUID, nextIndex: Int) {
        guard activeRun == run, pendingWarning == warning else { return }
        pendingWarning = nil
        pendingContinuation = nil
        runValidation(from: nextIndex, run: run)
    }

    private func finishRun() {
        pendingContinuation?.invalidate()
        pendingContinuation = nil
        pendingWarning = nil
        activeRun = nil
        savedClosure = nil
    }
}

extension DataValidationRunner: DataValidationRunnerProtocol {
    func runValidation(notifyingOnSuccess closure: @escaping DataValidationRunnerCompletion) {
        finishRun()
        let run = UUID()
        activeRun = run
        savedClosure = closure
        runValidation(from: 0, run: run)
    }
}

extension DataValidationRunner: DataValidatingDelegate {
    func didCompleteWarningHandling() {
        pendingContinuation?.didCompleteWarningHandling()
    }
}

private final class WarningContinuation: DataValidatingDelegate {
    private var acknowledged = false
    private var resume: (() -> Void)?

    func waitForAcknowledgement(_ resume: @escaping () -> Void) -> Bool {
        guard !acknowledged else { return false }
        self.resume = resume
        return true
    }

    func didCompleteWarningHandling() {
        guard !acknowledged else { return }
        acknowledged = true
        let action = resume
        resume = nil
        action?()
    }

    func invalidate() {
        acknowledged = true
        resume = nil
    }
}
