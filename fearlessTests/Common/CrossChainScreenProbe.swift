import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class CrossChainScreenProbe: CrossChainViewOutput {
    var loads = 0
    var appearances = 0
    var actions: [String] = []
    var amounts: [Decimal] = []
    var percentages: [Float] = []
    var addresses: [String] = []
    var amountHandler: ((Decimal) -> Void)?
    func didLoad(view _: CrossChainViewInput) { loads += 1 }
    func didAppear() { appearances += 1 }
    func didTapSelectAsset() { actions.append("asset") }
    func didTapSelectDestNetwoek() { actions.append("network") }
    func updateAmount(_ newValue: Decimal) { amounts.append(newValue); amountHandler?(newValue) }
    func selectAmountPercentage(_ percentage: Float) { percentages.append(percentage) }
    func didTapBackButton() { actions.append("back") }
    func didTapContinueButton() { actions.append("continue") }
    func didTapScanButton() { actions.append("scan") }
    func didTapHistoryButton() { actions.append("history") }
    func didTapMyWalletsButton() { actions.append("wallet") }
    func didTapPasteButton() { actions.append("paste") }
    func searchTextDidChanged(_ text: String) { addresses.append(text) }
}

struct CrossChainScreenFixture {
    let output = CrossChainScreenProbe()
    let view: CrossChainViewController
    let locale: LocalizationManager
    init() throws {
        locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        view = CrossChainViewController(output: output, localizationManager: locale)
        view.loadViewIfNeeded()
    }

    func amount(_ value: Decimal) -> AmountInputViewModel {
        let formatter = NumberFormatter(); formatter.locale = Locale(identifier: "en_US")
        formatter.minimumFractionDigits = 0; formatter.maximumFractionDigits = 6
        return AmountInputViewModel(symbol: "DOT", amount: value, formatter: formatter, precision: 6)
    }

    func ready() {
        view.didReceive(amountInputViewModel: amount(2))
        view.didReceive(recipientViewModel: RecipientViewModel(
            address: "recipient",
            icon: nil,
            isValid: true,
            canEditing: true
        ))
        view.setButtonLoadingState(isLoading: false)
    }
}
