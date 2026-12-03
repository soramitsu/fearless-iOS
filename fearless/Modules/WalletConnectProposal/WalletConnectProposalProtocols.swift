import SSFModels
import FearlessWalletConnect

typealias WalletConnectProposalModuleCreationResult = (
    view: WalletConnectProposalViewInput,
    input: WalletConnectProposalModuleInput
)

protocol WalletConnectProposalRouterInput: PresentDismissable, ErrorPresentable, SheetAlertPresentable {
    func showAllDone(
        title: String,
        description: String,
        view: ControllerBackedProtocol?,
        closure: @escaping () -> Void
    )
    func showMultiSelect(
        canSelect: Bool,
        dataSource: [ChainModel],
        selectedChains: [ChainModel.Id]?,
        moduleOutput: MultiSelectNetworksModuleOutput?,
        view: ControllerBackedProtocol?
    )
}

protocol WalletConnectProposalModuleInput: AnyObject {}

protocol WalletConnectProposalModuleOutput: AnyObject {}

extension WalletConnectProposalPresenter {
    enum SessionStatus {
        case proposal(Session.Proposal)
        case active(Session)

        var proposal: Session.Proposal? {
            switch self {
            case let .proposal(proposal):
                return proposal
            case .active:
                return nil
            }
        }

        var session: Session? {
            switch self {
            case .proposal:
                return nil
            case let .active(session):
                return session
            }
        }
    }
}
