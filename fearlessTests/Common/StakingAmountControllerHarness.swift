import SoraFoundation
import UIKit
import XCTest
@testable import fearless

enum AmountControllerKind: String, CaseIterable {
    case bond, unbond, rebond
}

struct AmountControllerHarness {
    let controller: UIViewController
    let presenter: AmountControllerPresenterSpy
    let locale: LocalizationManager
    let field: UITextField
    let action: TriangularedButton
    let receiveInput: (LocalizableResource<IAmountInputViewModel>) -> Void
    let receiveAsset: (LocalizableResource<AssetBalanceViewModelProtocol>) -> Void
    let receiveFee: (Bool) -> Void
    let localize: () -> Void
    let replace: (NSRange, String) -> Bool
    let select: (Float) -> Void
    let done: () -> Void
}

extension AmountControllerHarness {
    init(_ kind: AmountControllerKind) throws {
        let manager = try XCTUnwrap(LocalizationManager(localization: "en"))
        let presenter = AmountControllerPresenterSpy()
        let fee = LocalizableResource<BalanceViewModelProtocol> { locale in
            BalanceViewModel(amount: "fee-\(locale.identifier)", price: "$0.03")
        }
        let footer = LocalizableResource<NetworkFeeFooterViewModelProtocol> { _ in
            NetworkFeeFooterViewModel(
                actionTitle: LocalizableResource { _ in "Continue" },
                feeTitle: LocalizableResource { _ in "Fee" },
                balanceViewModel: fee
            )
        }
        switch kind {
        case .bond: self = Self.makeBond(presenter: presenter, manager: manager, footer: footer)
        case .unbond: self = Self.makeUnbond(presenter: presenter, manager: manager, footer: footer)
        case .rebond: self = Self.makeRebond(presenter: presenter, manager: manager, fee: fee)
        }
    }

    private static func makeBond(
        presenter: AmountControllerPresenterSpy,
        manager: LocalizationManager,
        footer: LocalizableResource<NetworkFeeFooterViewModelProtocol>
    ) -> Self {
        let view = StakingBondMoreViewController(presenter: presenter, localizationManager: manager)
        view.loadViewIfNeeded()
        return Self(
            controller: view,
            presenter: presenter,
            locale: manager,
            field: view.rootView.amountInputView.textField,
            action: view.rootView.networkFeeFooterView.actionButton,
            receiveInput: view.didReceiveInput,
            receiveAsset: view.didReceiveAsset,
            receiveFee: { view.didReceiveFee(viewModel: $0 ? footer : nil) },
            localize: view.applyLocalization,
            replace: { view.textField(
                view.rootView.amountInputView.textField,
                shouldChangeCharactersIn: $0,
                replacementString: $1
            ) },
            select: { view.didSelect(on: AmountInputAccessoryView(), percentage: $0) },
            done: { view.didSelectDone(on: AmountInputAccessoryView()) }
        )
    }

    private static func makeUnbond(
        presenter: AmountControllerPresenterSpy,
        manager: LocalizationManager,
        footer: LocalizableResource<NetworkFeeFooterViewModelProtocol>
    ) -> Self {
        let view = StakingUnbondSetupViewController(presenter: presenter, localizationManager: manager)
        view.loadViewIfNeeded()
        return Self(
            controller: view,
            presenter: presenter,
            locale: manager,
            field: view.rootView.amountInputView.textField,
            action: view.rootView.networkFeeFooterView.actionButton,
            receiveInput: view.didReceiveInput,
            receiveAsset: view.didReceiveAsset,
            receiveFee: { view.didReceiveFee(viewModel: $0 ? footer : nil) },
            localize: view.applyLocalization,
            replace: { view.textField(
                view.rootView.amountInputView.textField,
                shouldChangeCharactersIn: $0,
                replacementString: $1
            ) },
            select: { view.didSelect(on: AmountInputAccessoryView(), percentage: $0) },
            done: { view.didSelectDone(on: AmountInputAccessoryView()) }
        )
    }

    private static func makeRebond(
        presenter: AmountControllerPresenterSpy,
        manager: LocalizationManager,
        fee: LocalizableResource<BalanceViewModelProtocol>
    ) -> Self {
        let view = StakingRebondSetupViewController(presenter: presenter, localizationManager: manager)
        view.loadViewIfNeeded()
        return Self(
            controller: view,
            presenter: presenter,
            locale: manager,
            field: view.rootView.amountInputView.textField,
            action: view.rootView.actionButton,
            receiveInput: view.didReceiveInput,
            receiveAsset: view.didReceiveAsset,
            receiveFee: { view.didReceiveFee(viewModel: $0 ? fee : nil) },
            localize: view.applyLocalization,
            replace: { view.textField(
                view.rootView.amountInputView.textField,
                shouldChangeCharactersIn: $0,
                replacementString: $1
            ) },
            select: { view.didSelect(on: AmountInputAccessoryView(), percentage: $0) },
            done: { view.didSelectDone(on: AmountInputAccessoryView()) }
        )
    }
}

final class AmountControllerPresenterSpy: StakingBondMorePresenterProtocol,
    StakingUnbondSetupPresenterProtocol, StakingRebondSetupPresenterProtocol {
    var actions: [String] = []
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    func setup() {
        actions.append("setup")
    }

    func handleContinueAction() {
        actions.append("continue")
    }

    func proceed() {
        actions.append("continue")
    }

    func close() {
        actions.append("close")
    }

    func didTapBackButton() {
        actions.append("back")
    }

    func updateAmount(_ newValue: Decimal) {
        amounts.append(newValue)
    }

    func selectAmountPercentage(_ percentage: Float) {
        percentages.append(percentage)
    }
}
