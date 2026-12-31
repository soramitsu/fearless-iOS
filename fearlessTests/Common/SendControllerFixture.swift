import SoraFoundation
import UIKit
import XCTest
@testable import fearless

struct SendControllerFixture {
    let output = SendControllerOutputSpy()
    let locale: LocalizationManagerProtocol
    let view: SendViewController

    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        view = SendViewController(
            initialData: .chainAsset(SendPresenterFixture.chainAsset(
                chainId: "relay",
                symbol: "AAA",
                precision: 2
            )),
            output: output,
            localizationManager: locale
        )
        view.loadViewIfNeeded()
    }

    func present() throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.rootViewController = view
        window.isHidden = false
        return window
    }

    func input(_ amount: Decimal?) -> AmountInputViewModel {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return AmountInputViewModel(symbol: "AAA", amount: amount, formatter: formatter)
    }

    func bindValidTransfer() {
        view.didReceive(amountInputViewModel: input(2))
        view.didReceive(viewModel: RecipientViewModel(
            address: "recipient",
            icon: nil,
            isValid: true,
            canEditing: true
        ))
        view.didStopFeeCalculation()
    }
}

final class SendControllerOutputSpy: SendViewOutput {
    func didEditAmount(_ newValue: Decimal) -> () -> Void {
        { [weak self] in self?.updateAmount(newValue) }
    }

    var actions: [String] = []
    var addresses: [String] = []
    var amounts: [Decimal] = []
    var percentages: [(Float, Bool)] = []
    var sendAllStates: [Bool] = []
    func didLoad(view _: SendViewInput) {
        actions.append("load")
    }

    func didTapBackButton() {
        actions.append("back")
    }

    func didTapContinueButton() {
        actions.append("continue")
    }

    func didTapScanButton() {
        actions.append("scan")
    }

    func didTapHistoryButton() {
        actions.append("history")
    }

    func didTapPasteButton() {
        actions.append("paste")
    }

    func didTapSelectAsset() {
        actions.append("asset")
    }

    func didTapSelectNetwork() {
        actions.append("network")
    }

    func searchTextDidChanged(_ text: String) {
        addresses.append(text)
    }

    func selectAmountPercentage(_ percentage: Float, validate: Bool) {
        percentages.append((
            percentage,
            validate
        ))
    }

    func didEditMemo(_ text: String) {
        actions.append("memo \(text)")
    }

    func updateMemo() {
        actions.append("memo fee")
    }

    func updateAmount(_ newValue: Decimal) {
        amounts.append(newValue)
    }

    func didSwitchSendAll(_ enabled: Bool) {
        sendAllStates.append(enabled)
    }
}
