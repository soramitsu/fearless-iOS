@testable import fearless
import SoraFoundation
import SoraUI
import UIKit
import XCTest

/// Presentation/input continuity only; this fixture never opens the keystore or signs.
@MainActor
final class PinContinuityTests: XCTestCase {
    private final class Presenter: PinSetupPresenterProtocol {
        var pins: [String] = []
        var cancellations = 0
        var biometrics = 0
        func didLoad(view _: PinSetupViewProtocol) {}
        func cancel() { cancellations += 1 }
        func activateBiometricAuth() { biometrics += 1 }
        func submit(pin: String) { pins.append(pin) }
    }

    private struct Fixture {
        let controller: PinSetupViewController
        let presenter: Presenter
        let localization: LocalizationManager
        let window: UIWindow
        let pin: PinView
        let scroll: UIScrollView
        func close() { window.isHidden = true; window.rootViewController = nil }
    }

    func testProductionPinModesFitAllLocalesAtNormalAndMaximumType() async throws {
        for language in ["en", "ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi"] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                for mode in [PinView.Mode.create, .securedInput, .unsecuredInput] {
                    let fixture = try show(language: language, category: category, mode: mode)
                    defer { fixture.close() }
                    await Task.yield()
                    fixture.window.layoutIfNeeded()
                    try assertLayout(fixture)
                    let name = "\(language)-\(category.rawValue)-mode\(mode.rawValue)"
                    fixture.scroll.setContentOffset(.zero, animated: false)
                    fixture.window.layoutIfNeeded()
                    capture(fixture, name: name + "-top")
                    try assertControlsReachable(fixture)
                    capture(fixture, name: name + "-bottom")
                }
            }
        }
    }

    func testCreateConfirmationBackspaceAndMismatchKeepExistingInputFlow() async throws {
        let fixture = try show(language: "ja", category: .accessibilityExtraExtraExtraLarge)
        defer { fixture.close() }
        await Task.yield()
        fixture.window.layoutIfNeeded()
        try enter("12", in: fixture)
        let backspace = try XCTUnwrap(controls(fixture).first { $0.accessibilityIdentifier == "BackspaceAccessibilityId" })
        try tap(backspace, in: fixture)
        try enter("23456", in: fixture)
        XCTAssertEqual(fixture.pin.creationState, .confirm)
        XCTAssertTrue(fixture.presenter.pins.isEmpty)
        XCTAssertTrue(fixture.pin.activeFieldsView.isEmpty)
        try assertLayout(fixture)
        fixture.scroll.setContentOffset(.zero, animated: false)
        fixture.window.layoutIfNeeded()
        capture(fixture, name: "ja-AX5-confirm")
        try enter("654321", in: fixture)
        XCTAssertTrue(fixture.presenter.pins.isEmpty)
        XCTAssertTrue(fixture.pin.activeFieldsView.isEmpty)
        XCTAssertEqual(fixture.pin.creationState, .confirm)
        try enter("123456", in: fixture)
        XCTAssertEqual(fixture.presenter.pins, ["123456"])
    }

    func testBackFromConfirmationStartsFreshCreation() async throws {
        let fixture = try show(language: "en", category: .large)
        defer { fixture.close() }
        await Task.yield()
        try enter("123456", in: fixture)
        let bar = try XCTUnwrap(descendants(fixture.controller.view).compactMap { $0 as? UINavigationBar }.first)
        XCTAssertTrue(fixture.controller.navigationBar(bar, shouldPop: try XCTUnwrap(bar.topItem)))
        XCTAssertEqual(fixture.pin.creationState, .normal)
        XCTAssertTrue(fixture.pin.activeFieldsView.isEmpty)
        try enter("654321654321", in: fixture)
        XCTAssertEqual(fixture.presenter.pins, ["654321"])
    }

    func testExistingInputModesAndWrongPinResetRemainUsable() async throws {
        for mode in [PinView.Mode.securedInput, .unsecuredInput] {
            let fixture = try show(language: "vi", category: .accessibilityExtraExtraExtraLarge, mode: mode)
            defer { fixture.close() }
            await Task.yield()
            try enter("123456", in: fixture)
            XCTAssertEqual(fixture.presenter.pins, ["123456"])
            fixture.controller.didReceiveWrongPincode()
            XCTAssertTrue(fixture.pin.activeFieldsView.isEmpty)
            try enter("654321", in: fixture)
            XCTAssertEqual(fixture.presenter.pins, ["123456", "654321"])
        }
    }

    func testCancelAndBiometricActionsRemainReachableAfterScrolling() async throws {
        let fixture = try show(language: "pt-PT", category: .accessibilityExtraExtraExtraLarge, mode: .securedInput)
        defer { fixture.close() }
        await Task.yield()
        fixture.controller.didChangeAccessoryState(enabled: true, availableBiometryType: .faceId)
        fixture.window.layoutIfNeeded()
        let accessory = try XCTUnwrap(controls(fixture).first {
            ($0.imageWithTitleView?.title ?? "").isEmpty && $0.accessibilityIdentifier != "BackspaceAccessibilityId"
        })
        try tap(accessory, in: fixture)
        XCTAssertEqual(fixture.presenter.biometrics, 1)
        let cancel = try XCTUnwrap(descendants(fixture.controller.view).compactMap { $0 as? UIButton }.first)
        try tap(cancel, in: fixture)
        XCTAssertEqual(fixture.presenter.cancellations, 1)
        XCTAssertTrue(fixture.presenter.pins.isEmpty)
    }

    func testLiveLocaleAndDynamicTypeChangesPreserveEnteredPin() async throws {
        let fixture = try show(language: "en", category: .large)
        defer { fixture.close() }
        await Task.yield()
        try enter("12", in: fixture)
        let initial = try XCTUnwrap(fixture.pin.numpadView?.titleFont).pointSize
        for language in ["ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi", "en"] {
            fixture.localization.selectedLocalization = language
            if #available(iOS 17.0, *) {
                fixture.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            }
            for _ in 0 ..< 3 { await Task.yield() }
            fixture.window.layoutIfNeeded()
            XCTAssertEqual(fixture.controller.topLabel.text, R.string.localizable.pincodeSetupTopTitle(preferredLanguages: fixture.localization.selectedLocale.rLanguages))
            XCTAssertGreaterThan(try XCTUnwrap(fixture.pin.numpadView?.titleFont).pointSize, initial)
            try assertLayout(fixture)
            try assertControlsReachable(fixture)
        }
        if #available(iOS 17.0, *) { fixture.window.traitOverrides.preferredContentSizeCategory = .large }
        for _ in 0 ..< 3 { await Task.yield() }
        fixture.window.layoutIfNeeded()
        XCTAssertEqual(try XCTUnwrap(fixture.pin.numpadView?.titleFont).pointSize, initial, accuracy: 0.01)
        try enter("3456123456", in: fixture)
        XCTAssertEqual(fixture.presenter.pins, ["123456"])
    }

    private func show(language: String, category: UIContentSizeCategory, mode: PinView.Mode = .create) throws -> Fixture {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let presenter = Presenter()
        let localization = try XCTUnwrap(LocalizationManager(localization: language))
        let controller = PinSetupViewController(nib: R.nib.pinSetupViewController)
        controller.presenter = presenter
        controller.localizationManager = localization
        controller.mode = mode
        controller.cancellable = true
        controller.localizableTopTitle = LocalizableResource { locale in
            R.string.localizable.pincodeSetupTopTitle(preferredLanguages: locale.rLanguages)
        }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        window.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = category }
        window.traitCollection.performAsCurrent {
            window.rootViewController = controller
            controller.loadViewIfNeeded()
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
        }
        let pin = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? PinView }.first)
        let scroll = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UIScrollView }.first)
        return Fixture(controller: controller, presenter: presenter, localization: localization, window: window, pin: pin, scroll: scroll)
    }

    private func assertLayout(_ fixture: Fixture, file: StaticString = #filePath, line: UInt = #line) throws {
        fixture.window.layoutIfNeeded()
        let labels = try XCTUnwrap(fixture.controller.topLabel.superview).subviews.compactMap { $0 as? UILabel }
        XCTAssertEqual(labels.count, 2, file: file, line: line)
        for label in labels {
            let fitting = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fitting.height, label.bounds.height + 1, "Full localized instruction must fit", file: file, line: line)
            XCTAssertLessThanOrEqual(fitting.width, label.bounds.width + 1, file: file, line: line)
        }
        let sorted = labels.sorted { $0.frame.minY < $1.frame.minY }
        XCTAssertLessThanOrEqual(sorted[0].frame.maxY + 15, sorted[1].frame.minY, file: file, line: line)
        XCTAssertLessThanOrEqual(sorted[1].frame.maxY + 15, fixture.pin.frame.minY, file: file, line: line)
        XCTAssertGreaterThanOrEqual(fixture.pin.bounds.height + 1, fixture.pin.intrinsicContentSize.height, file: file, line: line)
        XCTAssertGreaterThanOrEqual(fixture.pin.bounds.width + 1, fixture.pin.intrinsicContentSize.width, file: file, line: line)
        XCTAssertLessThanOrEqual(fixture.scroll.contentSize.width, fixture.scroll.bounds.width + 1, file: file, line: line)
    }

    private func assertControlsReachable(_ fixture: Fixture) throws {
        XCTAssertEqual(controls(fixture).filter { Int($0.imageWithTitleView?.title ?? "") != nil }.count, 10)
        for control in controls(fixture) {
            try reveal(control, in: fixture)
            XCTAssertGreaterThanOrEqual(control.bounds.width, 48)
            XCTAssertGreaterThanOrEqual(control.bounds.height, 48)
        }
        let cancel = try XCTUnwrap(descendants(fixture.controller.view).compactMap { $0 as? UIButton }.first)
        try reveal(cancel, in: fixture)
        XCTAssertGreaterThanOrEqual(cancel.bounds.height, 48)
    }

    private func enter(_ digits: String, in fixture: Fixture) throws {
        for digit in digits {
            let control = try XCTUnwrap(controls(fixture).first { $0.imageWithTitleView?.title == String(digit) })
            try tap(control, in: fixture)
        }
    }

    private func tap(_ control: UIControl, in fixture: Fixture) throws {
        try reveal(control, in: fixture)
        control.sendActions(for: .touchUpInside)
        fixture.window.layoutIfNeeded()
    }

    private func reveal(_ control: UIView, in fixture: Fixture) throws {
        fixture.scroll.scrollRectToVisible(control.convert(control.bounds, to: fixture.scroll), animated: false)
        fixture.window.layoutIfNeeded()
        let rect = control.convert(control.bounds, to: fixture.window)
        let viewport = fixture.scroll.convert(fixture.scroll.bounds, to: fixture.window)
        XCTAssertTrue(viewport.insetBy(dx: -1, dy: -1).contains(rect), "Control must be wholly reachable: \(rect); viewport: \(viewport)")
        let hit = try XCTUnwrap(fixture.window.hitTest(CGPoint(x: rect.midX, y: rect.midY), with: nil))
        XCTAssertTrue(hit === control || hit.isDescendant(of: control))
    }

    private func controls(_ fixture: Fixture) -> [RoundedButton] {
        fixture.pin.numpadView?.subviews.compactMap { $0 as? RoundedButton } ?? []
    }

    private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    private func capture(_ fixture: Fixture, name: String) {
        let image = UIGraphicsImageRenderer(bounds: fixture.window.bounds).image { _ in
            XCTAssertTrue(fixture.window.drawHierarchy(in: fixture.window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "pin-accessibility-320x568-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
