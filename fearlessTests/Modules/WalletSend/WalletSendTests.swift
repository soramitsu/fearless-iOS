import XCTest

class WalletSendTests: XCTestCase {
    override func setUp() {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDown() {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        throw XCTSkip("Placeholder test: to be implemented")
    }
}

import UIKit
import SoraFoundation
import SoraUI
@testable import fearless

@MainActor
final class SendPresentationTests: XCTestCase {
    private let languages = ["en", "ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi"]
    private let recipient = "0x2222222222222222222222222222222222222222"

    func testActualSendControlsAndMoneyLabelsAcrossLocalesAndTextSizes() async throws {
        for language in languages {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let f = try sendFixture(language: language, category: category)
                defer { close(f.window) }
                await settle(f.window)
                let root = f.controller.rootView
                let name = "send-presentation-\(language)-\(category.rawValue)"
                capture(f.controller, name: name + "-top")
                assertFont(root.navigationTitleLabel, .titleM, language)
                assertFont(root.amountView.textField, .displayL, language)
                assertFont(root.searchView.textField, .monoM, language)
                for (label, view) in [("recipient", root.searchView as UIView), ("amount", root.amountView),
                                      ("network", root.selectNetworkView), ("fee", root.feeView), ("tip", root.tipView)] {
                    await reveal(view, scroll: root.contentView.scrollView, window: f.window)
                    assertLabelsFit(view)
                    capture(f.controller, name: name + "-" + label)
                }
                XCTAssertEqual(root.searchView.textField.text, recipient)
                XCTAssertEqual(root.selectNetworkView.subtitle, "Ethereum · ERC-20")
                XCTAssertEqual(root.amountView.inputFieldText, f.input.displayAmount)
                assertHit(root.sendAllSwitch, window: f.window)
                root.sendAllSwitch.isOn = true
                root.sendAllSwitch.sendActions(for: .valueChanged)
                XCTAssertEqual(f.output.all, [true])
                for (label, button) in [("scan", root.scanButton), ("history", root.historyButton), ("continue", root.actionButton)] {
                    assertHit(button, window: f.window)
                    button.sendActions(for: .touchUpInside)
                    capture(f.controller, name: name + "-" + label)
                }
                XCTAssertEqual(f.output.scan, 1)
                XCTAssertEqual(f.output.history, 1)
                XCTAssertEqual(f.output.proceed, 1)
                assertHit(root.navigationBar.backButton, window: f.window)
                root.navigationBar.backButton.sendActions(for: .touchUpInside)
                XCTAssertEqual(f.output.back, 1)
            }
        }
    }

    func testActualConfirmFullRecipientAmountsAndCallbacksAcrossLocalesAndTextSizes() async throws {
        for language in languages {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let f = try confirmFixture(language: language, category: category)
                defer { close(f.window) }
                await settle(f.window)
                let root = f.controller.rootView
                let name = "send-confirm-presentation-\(language)-\(category.rawValue)"
                capture(f.controller, name: name + "-top")
                assertFont(root.amountLabel, .displayL, language)
                assertFont(root.networkView.nameLabel, .titleS, language)
                XCTAssertTrue(root.infoViewsStackView.arrangedSubviews.first === root.networkView)
                XCTAssertEqual(root.receiverView.valueTop.text, recipient)
                XCTAssertEqual(root.receiverView.valueTop.numberOfLines, 0, "Full recipient must wrap for review")
                for (label, view) in [("network", root.networkView as UIView), ("sender", root.senderView),
                                      ("receiver", root.receiverView), ("amount", root.amountView),
                                      ("fee", root.feeView), ("tip", root.tipView)] {
                    await reveal(view, scroll: root.contentView.scrollView, window: f.window)
                    assertLabelsFit(view)
                    capture(f.controller, name: name + "-" + label)
                }
                XCTAssertFalse(root.networkView.testnetLabel.isHidden)
                XCTAssertTrue(root.networkView.accessibilityLabel?.contains("Ethereum Sepolia") == true)
                XCTAssertEqual(root.feeView.valueTop.text, "0.00123456789 ETH")
                assertHit(root.confirmButton, window: f.window)
                root.confirmButton.sendActions(for: .touchUpInside)
                XCTAssertEqual(f.output.confirm, 1)
                root.navigationBar.backButton.sendActions(for: .touchUpInside)
                XCTAssertEqual(f.output.back, 1)
            }
        }
    }

    func testLiveLocaleAndTextSizeRetainNativeAmountEditorAndConfirmValues() async throws {
        let send = try sendFixture(language: "en", category: .large)
        defer { close(send.window) }
        await settle(send.window)
        let root = send.controller.rootView
        let input = root.amountView.textField
        await reveal(root.amountView, scroll: root.contentView.scrollView, window: send.window)
        XCTAssertTrue(input.becomeFirstResponder())
        if let position = input.position(from: input.beginningOfDocument, offset: 4) {
            input.selectedTextRange = input.textRange(from: position, to: position)
        }
        let before = input.text
        send.localization.selectedLocalization = "ja"
        await settle(send.window)
        XCTAssertTrue(input.isFirstResponder)
        XCTAssertEqual(input.text, before)
        XCTAssertEqual(input.selectedTextRange.map { input.offset(from: input.beginningOfDocument, to: $0.start) }, 4)
        XCTAssertEqual(root.navigationTitleLabel.text, R.string.localizable.sendFundTitle(preferredLanguages: ["ja"]))
        capture(send.controller, name: "send-presentation-live-ja-editor")
        input.resignFirstResponder()
        if #available(iOS 17.0, *) { send.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge }
        await settle(send.window)
        assertFont(root.navigationTitleLabel, .titleM, "ja")
        assertFont(input, .displayL, "ja")
        capture(send.controller, name: "send-presentation-live-ja-AX5")

        let confirm = try confirmFixture(language: "en", category: .large)
        defer { close(confirm.window) }
        await settle(confirm.window)
        confirm.localization.selectedLocalization = "ja"
        if #available(iOS 17.0, *) { confirm.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge }
        await settle(confirm.window)
        XCTAssertEqual(
            confirm.controller.rootView.receiverView.titleLabel.text,
            R.string.localizable.walletSendReceiverTitle(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(confirm.controller.rootView.receiverView.valueTop.text, recipient)
        assertFont(confirm.controller.rootView.amountLabel, .displayL, "ja")
        await reveal(
            confirm.controller.rootView.receiverView,
            scroll: confirm.controller.rootView.contentView.scrollView,
            window: confirm.window
        )
        capture(confirm.controller, name: "send-confirm-presentation-live-ja-AX5")
    }

    private struct SendFixture {
        let controller: SendViewController
        let output: SendPresentationOutput
        let localization: LocalizationManager
        let window: UIWindow
        let input: AmountInputViewModel
    }

    private struct ConfirmFixture {
        let controller: WalletSendConfirmViewController
        let output: ConfirmPresentationOutput
        let localization: LocalizationManager
        let window: UIWindow
    }

    private func sendFixture(language: String, category: UIContentSizeCategory) throws -> SendFixture {
        let localization = try XCTUnwrap(LocalizationManager(localization: language))
        let output = SendPresentationOutput()
        let controller = SendViewController(initialData: .address(recipient), output: output, localizationManager: localization)
        let window = try host(controller, category: category)
        controller.didReceive(assetBalanceViewModel: AssetBalanceViewModel(
            symbol: "USDT", balance: "123,456.789012", fiatBalance: "$123,456.78", price: "$1.00", iconViewModel: nil, selectable: true
        ))
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 8
        formatter.usesGroupingSeparator = false
        let input = AmountInputViewModel(symbol: "USDT", amount: Decimal(string: "1234.5678"), formatter: formatter, inputLocale: Locale(identifier: "en"), precision: 8)
        controller.didReceive(amountInputViewModel: input)
        controller.didReceive(viewModel: RecipientViewModel(address: recipient, icon: nil, isValid: true, canEditing: true))
        controller.didReceive(selectNetworkViewModel: SelectNetworkViewModel(chainName: "Ethereum · ERC-20", iconViewModel: nil))
        controller.didReceive(feeViewModel: BalanceViewModel(amount: "0.00123456789 ETH", price: "$3.45"))
        controller.didReceive(tipViewModel: TipViewModel(balanceViewModel: BalanceViewModel(amount: "0.00012345678 ETH", price: "$0.34"), tipRequired: true))
        controller.switchEnableSendAllVisibility(isVisible: true)
        controller.setHistoryButton(isVisible: true)
        controller.didStopFeeCalculation()
        return SendFixture(controller: controller, output: output, localization: localization, window: window, input: input)
    }

    private func confirmFixture(language: String, category: UIContentSizeCategory) throws -> ConfirmFixture {
        let localization = try XCTUnwrap(LocalizationManager(localization: language))
        let output = ConfirmPresentationOutput()
        let controller = WalletSendConfirmViewController(presenter: output, localizationManager: localization)
        let window = try host(controller, category: category)
        controller.didReceive(state: .loaded(WalletSendConfirmViewModel(
            networkName: "Ethereum Sepolia · ERC-20", networkIsTestnet: true, networkIcon: nil,
            amountAttributedString: NSAttributedString(string: "1,234,567.890123 USDT"), amountString: "1,234,567.890123 USDT",
            senderNameString: "Public long wallet name", senderAddressString: "0x1111111111111111111111111111111111111111",
            receiverAddressString: recipient, priceString: "$1,234,567.89", feeAmountString: "0.00123456789 ETH", feePriceString: "$3.45",
            tipRequired: true, tipAmountString: "0.00012345678 ETH", tipPriceString: "$0.34", showWarning: false,
            symbolViewModel: SymbolViewModel(symbolViewModel: nil, shadowColor: nil)
        )))
        controller.didReceive(isLoading: false)
        return ConfirmFixture(controller: controller, output: output, localization: localization, window: window)
    }

    private func host(_ controller: UIViewController, category: UIContentSizeCategory) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        window.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = category }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        return window
    }

    private func assertFont(_ view: UIView, _ role: FWFontStyle, _ language: String) {
        let actual = (view as? UILabel)?.font ?? (view as? UITextField)?.font
        let expected = UIFont.fw(role, locale: Locale(identifier: language), compatibleWith: view.traitCollection)
        XCTAssertEqual(actual?.fontName, expected.fontName)
        XCTAssertEqual(actual?.pointSize ?? 0, expected.pointSize, accuracy: 0.5)
    }

    private func assertLabelsFit(_ parent: UIView) {
        for label in descendants(parent).compactMap({ $0 as? UILabel }) where !label.isHidden && label.text?.isEmpty == false {
            let width = label.numberOfLines == 1 ? CGFloat.greatestFiniteMagnitude : label.bounds.width
            let needed = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            if label.numberOfLines == 1 { XCTAssertGreaterThanOrEqual(label.bounds.width + 1, needed.width, label.text ?? "") }
            XCTAssertGreaterThanOrEqual(label.bounds.height + 1, needed.height, label.text ?? "")
            XCTAssertTrue(parent.bounds.insetBy(dx: -1, dy: -1).contains(label.convert(label.bounds, to: parent)), label.text ?? "")
        }
    }

    private func assertHit(_ control: UIControl, window: UIWindow) {
        XCTAssertGreaterThanOrEqual(control.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(control.bounds.width, 44)
        let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: window)
        let hit = window.hitTest(point, with: nil)
        XCTAssertTrue(hit === control || hit?.isDescendant(of: control) == true, "Control is covered or offscreen")
    }

    private func reveal(_ view: UIView, scroll: UIScrollView, window: UIWindow) async {
        for _ in 0 ..< 3 {
            scroll.scrollRectToVisible(view.convert(view.bounds, to: scroll), animated: false)
            await settle(window)
        }
    }

    private func settle(_ window: UIWindow) async {
        try? await Task.sleep(nanoseconds: 120_000_000)
        window.layoutIfNeeded()
    }

    private func close(_ window: UIWindow) {
        window.endEditing(true)
        window.isHidden = true
        window.rootViewController = nil
    }

    private func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }

    private func capture(_ controller: UIViewController, name: String) {
        let view = controller.view!
        let attachment = XCTAttachment(image: UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        })
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let rows = descendants(view).compactMap { $0 as? UILabel }.map { [
            "text": $0.text ?? "", "font": $0.font.fontName, "size": String(Double($0.font.pointSize)),
            "bounds": NSCoder.string(for: $0.bounds), "frame": NSCoder.string(for: $0.convert($0.bounds, to: view))
        ] }
        if let data = try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]) {
            let metrics = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
            metrics.name = name + "-metrics"
            metrics.lifetime = .keepAlways
            add(metrics)
        }
    }
}

private final class SendPresentationOutput: SendViewOutput {
    var scan = 0, history = 0, proceed = 0, back = 0
    var all: [Bool] = []
    func didLoad(view _: SendViewInput) {}
    func didTapBackButton() { back += 1 }
    func didTapContinueButton() { proceed += 1 }
    func didTapScanButton() { scan += 1 }
    func didTapHistoryButton() { history += 1 }
    func didTapPasteButton() {}
    func didTapSelectAsset() {}
    func didTapSelectNetwork() {}
    func searchTextDidChanged(_: String) {}
    func selectAmountPercentage(_: Float, validate _: Bool) {}
    func updateAmount(_: Decimal) {}
    func didSwitchSendAll(_ enabled: Bool) { all.append(enabled) }
}

private final class ConfirmPresentationOutput: WalletSendConfirmPresenterProtocol {
    var confirm = 0, back = 0, warning = 0
    func setup() {}
    func didTapConfirmButton() { confirm += 1 }
    func didTapBackButton() { back += 1 }
    func didTapScamWarningButton() { warning += 1 }
}
