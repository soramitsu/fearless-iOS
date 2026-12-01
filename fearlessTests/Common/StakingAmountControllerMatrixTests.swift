import SoraFoundation
import UIKit
import XCTest
@testable import fearless

final class StakingAmountControllerMatrixTests: XCTestCase {
    func testEachAmountFlowSetsUpPresenterExactlyOnce() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            item.controller.loadViewIfNeeded()
            XCTAssertEqual(item.presenter.actions, ["setup"], kind.rawValue)
            XCTAssertNotNil(item.field.delegate)
            XCTAssertNotNil(item.field.inputAccessoryView)
        }
    }

    func testEachAmountFlowDisablesContinueUntilValidInputArrives() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            for amount: Decimal in [0, -1, 1, 0, 2.25] {
                item.receiveInput(input(amount))
                XCTAssertEqual(item.action.isEnabled, amount > 0, "\(kind.rawValue): \(amount)")
            }
        }
    }

    func testEachAmountFlowUpdatesDisplayedInputWhenModelChanges() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            let model = concreteInput(1)
            item.receiveInput(LocalizableResource { _ in model })
            model.didUpdateAmount(to: 2.25)
            XCTAssertEqual(item.field.text, "2.25", kind.rawValue)
            XCTAssertEqual(item.presenter.amounts, [2.25], kind.rawValue)
        }
    }

    func testReplacingInputUnsubscribesOldModelInEveryFlow() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            let previous = concreteInput(1)
            let current = concreteInput(2)
            item.receiveInput(LocalizableResource { _ in previous })
            item.receiveInput(LocalizableResource { _ in current })
            previous.didUpdateAmount(to: 99)
            XCTAssertEqual(item.field.text, "2", kind.rawValue)
            XCTAssertTrue(item.presenter.amounts.isEmpty, kind.rawValue)
            current.didUpdateAmount(to: 3)
            XCTAssertEqual(item.presenter.amounts, [3], kind.rawValue)
        }
    }

    func testInputReplacementUsesModelFormattingWithoutDuplicateUIKitEdit() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            item.receiveInput(input(1))
            XCTAssertFalse(item.replace(NSRange(location: 0, length: 1), "2.5"), kind.rawValue)
            XCTAssertEqual(item.field.text, "2.5", kind.rawValue)
            XCTAssertEqual(item.presenter.amounts, [2.5], kind.rawValue)
        }
    }

    func testDeletingAmountDisablesContinueAndSendsZero() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            item.receiveInput(input(1))
            XCTAssertFalse(item.replace(NSRange(location: 0, length: 1), ""), kind.rawValue)
            XCTAssertFalse(item.action.isEnabled, kind.rawValue)
            XCTAssertEqual(item.presenter.amounts.last, 0, kind.rawValue)
        }
    }

    func testPercentageActionsPreserveFractionsForEveryFlow() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            for percentage: Float in [0.25, 0.5, 0.75, 1] {
                item.select(percentage)
            }
            XCTAssertEqual(item.presenter.percentages, [0.25, 0.5, 0.75, 1], kind.rawValue)
            item.done()
        }
    }

    func testValidContinueButtonRoutesExactlyOnce() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            item.receiveInput(input(1))
            item.action.sendActions(for: .touchUpInside)
            XCTAssertEqual(item.presenter.actions, ["setup", "continue"], kind.rawValue)
        }
    }

    func testAssetBindingRefreshesAmountsAfterLocaleChange() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            item.receiveAsset(LocalizableResource { locale in
                AssetBalanceViewModel(
                    symbol: "DOT",
                    balance: "balance-\(locale.identifier)",
                    fiatBalance: nil,
                    price: nil,
                    iconViewModel: nil,
                    selectable: false
                )
            })
            item.locale.selectedLocalization = "ja"
            item.localize()
            XCTAssertTrue(labels(item.controller.view).contains { $0.contains("balance-ja") }, kind.rawValue)
            XCTAssertFalse(labels(item.controller.view).contains { $0.contains("balance-en") }, kind.rawValue)
        }
    }

    func testFeeBindingRecoversAfterLoadingAndLocalizesValues() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            item.receiveFee(true)
            item.receiveFee(false)
            item.receiveFee(true)
            item.locale.selectedLocalization = "ja"
            item.localize()
            XCTAssertTrue(labels(item.controller.view).contains("fee-ja"), kind.rawValue)
            XCTAssertFalse(labels(item.controller.view).contains("fee-en"), kind.rawValue)
        }
    }

    func testUnboundInputRejectsEditsWithoutNotifyingPresenter() throws {
        for kind in AmountControllerKind.allCases {
            let item = try AmountControllerHarness(kind)
            XCTAssertFalse(item.replace(NSRange(location: 0, length: 0), "1"), kind.rawValue)
            XCTAssertTrue(item.presenter.amounts.isEmpty, kind.rawValue)
        }
    }

    private func input(_ amount: Decimal) -> LocalizableResource<IAmountInputViewModel> {
        let model = concreteInput(amount)
        return LocalizableResource { _ in model }
    }

    private func concreteInput(_ amount: Decimal) -> AmountInputViewModel {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en")
        formatter.maximumFractionDigits = 2
        return AmountInputViewModel(
            symbol: "DOT",
            amount: amount,
            formatter: formatter,
            inputLocale: Locale(identifier: "en"),
            precision: 2
        )
    }

    private func labels(_ view: UIView) -> [String] {
        view.subviews.flatMap { (($0 as? UILabel)?.text).map { [$0] } ?? labels($0) }
    }
}
