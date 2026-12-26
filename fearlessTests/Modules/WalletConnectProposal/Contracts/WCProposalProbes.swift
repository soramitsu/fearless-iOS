import Foundation
import SSFModels
import UIKit
import FearlessWalletConnect
@testable import fearless

final class WCProposalIO: WalletConnectProposalInteractorInput {
    weak var output: WalletConnectProposalInteractorOutput?
    var onSetup: ((WalletConnectProposalInteractorOutput) -> Void)?
    private let lock = NSLock()
    private var decisions: [WalletConnectProposalDecision] = []
    private var topics: [String] = []
    private var pending: [CheckedContinuation<Void, Error>] = []
    private var entry: (() -> Void)?
    private(set) var setups = 0

    var submitted: [WalletConnectProposalDecision] { lock.withLock { decisions } }
    var disconnected: [String] { lock.withLock { topics } }
    var onEntry: (() -> Void)? {
        get { lock.withLock { entry } }
        set { lock.withLock { entry = newValue } }
    }

    func setup(with output: WalletConnectProposalInteractorOutput) {
        setups += 1
        self.output = output
        onSetup?(output)
    }

    func submit(proposalDecision: WalletConnectProposalDecision) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let callback = lock.withLock { () -> (() -> Void)? in
                decisions.append(proposalDecision)
                pending.append(continuation)
                return entry
            }
            callback?()
        }
    }

    func submitDisconnect(topic: String) async throws {
        try await withCheckedThrowingContinuation { continuation in
            let callback = lock.withLock { () -> (() -> Void)? in
                topics.append(topic)
                pending.append(continuation)
                return entry
            }
            callback?()
        }
    }

    func finish(_ result: Result<Void, Error>) {
        let continuation = lock.withLock { pending.isEmpty ? nil : pending.removeFirst() }
        continuation?.resume(with: result)
    }

    func close() {
        let held = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            entry = nil
            let held = pending
            pending = []
            return held
        }
        held.forEach { $0.resume(throwing: CancellationError()) }
    }
}

final class WCProposalView: UIViewController, WalletConnectProposalViewInput {
    var models: [WalletConnectProposalViewModel] = []
    var starts = 0
    var stops = 0
    func didReceive(viewModel: WalletConnectProposalViewModel) { models.append(viewModel) }
    func didStartLoading() { starts += 1 }
    func didStopLoading() { stops += 1 }
}

final class WCProposalRouter: WalletConnectProposalRouterInput {
    struct Networks {
        let canSelect: Bool
        let data: [String]
        let selected: [String]?
        weak var output: MultiSelectNetworksModuleOutput?
    }

    var completions: [() -> Void] = []
    var descriptions: [String] = []
    var alerts: [SheetAlertPresentableViewModel] = []
    var warnings: [[SheetAlertPresentableAction]] = []
    var networks: [Networks] = []
    var dismissals = 0
    var onDone: (() -> Void)?
    var onAlert: (() -> Void)?

    func showAllDone(
        title _: String,
        description: String,
        view _: ControllerBackedProtocol?,
        closure: @escaping () -> Void
    ) {
        descriptions.append(description)
        completions.append(closure)
        onDone?()
    }

    func showMultiSelect(
        canSelect: Bool, dataSource: [ChainModel], selectedChains: [ChainModel.Id]?,
        moduleOutput: MultiSelectNetworksModuleOutput?, view _: ControllerBackedProtocol?
    ) {
        networks.append(Networks(
            canSelect: canSelect, data: dataSource.map(\.chainId), selected: selectedChains, output: moduleOutput
        ))
    }

    func dismiss(view _: ControllerBackedProtocol?) { dismissals += 1 }
    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        alerts.append(viewModel)
        onAlert?()
    }

    func present(
        message _: String?, title _: String, closeAction _: String?, from _: ControllerBackedProtocol?,
        actions: [SheetAlertPresentableAction]
    ) { warnings.append(actions) }
}

final class WCProposalLogger: LoggerProtocol {
    private let lock = NSLock()
    private var errors = 0
    var errorCount: Int { lock.withLock { errors } }
    func customError(error _: Error, file _: String, function _: String, line _: Int) {
        lock.withLock { errors += 1 }
    }

    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message _: String, file _: String, function _: String, line _: Int) {}
    func error(message _: String, file _: String, function _: String, line _: Int) {}
}
