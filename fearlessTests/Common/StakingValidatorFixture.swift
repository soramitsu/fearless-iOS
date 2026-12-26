import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

struct StakingValidatorFixture {
    let presenter = StakingValidatorPresenter()
    let view = StakingValidatorView()
    let delegate = StakingValidatorDelegate()
    let factory: StakingDataValidatingFactory
    let asset = ChainModelGenerator.generateAssetWithId("dot", symbol: "DOT", assetPresicion: 2)
    let locale = Locale(identifier: "en")

    init() {
        factory = StakingDataValidatingFactory(
            presentable: presenter,
            balanceFactory: BalanceViewModelFactory(
                targetAssetInfo: asset.displayInfo,
                selectedMetaAccount: AccountGenerator.generateMetaAccount()
            )
        )
        factory.view = view
        view.onPresent = { [weak presenter] text in presenter?.messages.append(text) }
    }

    func check(
        _ validator: DataValidating,
        _ expected: String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let problem = validator.validate(notifying: delegate).map { value -> String in
            switch value {
            case .error: return "error"
            case .warning: return "warning"
            }
        }
        XCTAssertEqual(problem, expected, file: file, line: line)
    }

    func account() -> fearless.ChainAccountResponse {
        fearless.ChainAccountResponse(
            chainId: "relay-test", accountId: Data(repeating: 1, count: 32),
            publicKey: Data(repeating: 1, count: 32), name: "Test", cryptoType: .sr25519,
            addressPrefix: 42, isEthereumBased: false, isChainAccount: false, walletId: "test"
        )
    }
}

final class StakingValidatorView: UIViewController, ControllerBackedProtocol, Localizable {
    var onPresent: ((String) -> Void)?
    func applyLocalization() {}

    override func present(_ controller: UIViewController, animated _: Bool, completion: (() -> Void)? = nil) {
        controller.loadViewIfNeeded()
        func labels(in view: UIView) -> [String] {
            let own = (view as? UILabel)?.text.map { [$0] } ?? []
            return own + view.subviews.flatMap { labels(in: $0) }
        }
        onPresent?(labels(in: controller.view).joined(separator: "\n"))
        completion?()
    }
}

final class StakingValidatorDelegate: DataValidatingDelegate {
    var completions = 0
    func didCompleteWarningHandling() {
        completions += 1
    }
}

final class StakingValidatorPresenter: StakingErrorPresentable, SheetAlertPresentable {
    var messages: [String] = []
    var actions: [SheetAlertPresentableAction] = []
    var warning: WarningAlertConfig?
    var warningAction: (() -> Void)?
    var dismissals = 0

    func present(
        message: String?,
        title _: String,
        closeAction _: String?,
        from _: ControllerBackedProtocol?,
        actions: [SheetAlertPresentableAction]
    ) {
        messages.append(message ?? "")
        self.actions = actions
    }

    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        messages.append(viewModel.message ?? "")
        actions = viewModel.actions
    }

    func presentWarningAlert(
        from _: ControllerBackedProtocol?,
        config: WarningAlertConfig,
        buttonHandler: @escaping WarningAlertButtonHandler
    ) {
        warning = config
        warningAction = buttonHandler
    }

    func dismiss(view _: ControllerBackedProtocol?) {
        dismissals += 1
    }
}
