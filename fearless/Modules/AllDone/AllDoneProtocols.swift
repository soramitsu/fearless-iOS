import UIKit
import SSFModels

typealias AllDoneModuleCreationResult = (view: AllDoneViewInput, input: AllDoneModuleInput)

protocol AllDoneViewInput: ControllerBackedProtocol {
    func didReceive(viewModel: AllDoneViewModel)
    func didReceive(explorer: ChainModel.ExternalApiExplorer?)
}

protocol AllDoneViewOutput: AnyObject {
    func didLoad(view: AllDoneViewInput)
    /// The receipt was on screen with the app in front.
    func receiptWasSeen()
    func dismiss()
    func didCopyTapped()
    func presentationControllerWillDismiss()
    func explorerButtonDidTapped()
    func shareButtonDidTapped()
}

extension AllDoneViewOutput {
    func receiptWasSeen() {}
}

protocol AllDoneInteractorInput: AnyObject {
    func setup(with output: AllDoneInteractorOutput)
}

protocol AllDoneInteractorOutput: AnyObject {}

protocol AllDoneRouterInput: PresentDismissable, ApplicationStatusPresentable, SharingPresentable {
    func presentSubscan(from view: ControllerBackedProtocol?, url: URL)
}

protocol AllDoneModuleInput: AnyObject {}

protocol AllDoneModuleOutput: AnyObject {}
