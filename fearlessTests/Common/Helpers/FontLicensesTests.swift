@testable import fearless
import UIKit
import XCTest

@MainActor
final class FontLicensesTests: XCTestCase {
    private final class Actions: AboutPresenterProtocol {
        var opened: [String] = []
        func didLoad(view: AboutViewProtocol) {
            guard let url = URL(string: "https://example.invalid") else { return XCTFail("Invalid fixture URL") }
            view.didReceive(state: .loaded([
                AboutViewModel(title: "Website", subtitle: nil, icon: nil, action: .website(url)),
                AboutViewModel(title: "Email", subtitle: nil, icon: nil, action: .email),
                AboutViewModel(title: "Font licences", subtitle: nil, icon: nil, action: .fontLicenses)
            ]))
        }

        func activateWriteUs() {
            opened.append("email")
        }

        func activate(url _: URL) {
            opened.append("website")
        }

        func activateFontLicenses() {
            opened.append("licences")
        }
    }

    func testAboutActionsKeepFontLicensesSeparateFromEmailAndExternalURLs() {
        let actions = Actions()
        let controller = AboutViewController(locale: Locale(identifier: "en"), presenter: actions)
        controller.loadViewIfNeeded()
        for row in 0 ..< 3 {
            controller.tableView(controller.rootView.tableView, didSelectRowAt: IndexPath(row: row, section: 0))
        }
        XCTAssertEqual(actions.opened, ["website", "email", "licences"])
    }

    func testBundledLicensesContainBothExactTextsAndMissingBundleFailsExplicitly() throws {
        let text = try FontLicensesViewController.bundledText()
        for resource in ["Sora-OFL", "JetBrainsMono-OFL"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: resource, withExtension: "txt"))
            XCTAssertTrue(try text.contains(String(contentsOf: url, encoding: .utf8)))
        }
        XCTAssertTrue(text.contains("Sora 2.000"))
        XCTAssertTrue(text.contains("JetBrains Mono 2.304"))
        XCTAssertThrowsError(try FontLicensesViewController.bundledText(bundle: Bundle(for: FontLicensesTests.self)))
    }

    func testActualAboutRowOpensOfflineLicensesThroughPresenter() throws {
        let about = try XCTUnwrap(AboutViewFactory.createView()?.controller as? AboutViewController)
        let navigation = UINavigationController(rootViewController: about)
        about.loadViewIfNeeded()
        let table = about.rootView.tableView
        let lastRow = table.numberOfRows(inSection: 0) - 1
        XCTAssertEqual(lastRow, AboutRow.allCases.count - 1)
        UIView.performWithoutAnimation {
            about.tableView(table, didSelectRowAt: IndexPath(row: lastRow, section: 0))
        }
        XCTAssertTrue(navigation.topViewController is FontLicensesViewController)
    }

    func testActualOfflineLicenseRouteIsScrollableAtNormalAndMaximumType() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for language in ["en", "ru", "ja"] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let locale = Locale(identifier: language)
                let about = try XCTUnwrap(AboutViewFactory.createView() as? AboutViewController)
                let navigation = UINavigationController(rootViewController: about)
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
                window.overrideUserInterfaceStyle = .dark
                if #available(iOS 17.0, *) {
                    window.traitOverrides.preferredContentSizeCategory = category
                }
                window.rootViewController = navigation
                window.makeKeyAndVisible()
                defer { window.isHidden = true; window.rootViewController = nil }
                UIView.performWithoutAnimation { AboutWireframe().showFontLicenses(from: about, locale: locale) }
                await Task.yield()
                window.layoutIfNeeded()
                let screen = try XCTUnwrap(navigation.topViewController as? FontLicensesViewController)
                let text = try XCTUnwrap(screen.view as? UITextView)
                XCTAssertFalse(text.isEditable)
                XCTAssertTrue(text.isScrollEnabled)
                XCTAssertTrue(text.text.contains("SIL OPEN FONT LICENSE"))
                XCTAssertEqual(screen.title, R.string.localizable.aboutFontLicenses(preferredLanguages: locale.rLanguages))
                capture(window, name: "\(language)-\(category.rawValue)-top")
                text.scrollRangeToVisible(NSRange(location: (text.text as NSString).length - 1, length: 1))
                window.layoutIfNeeded()
                let caret = text.caretRect(for: text.endOfDocument)
                XCTAssertTrue(text.bounds.insetBy(dx: -2, dy: -2).contains(caret), "The end of the licence must be reachable")
                XCTAssertTrue(window.bounds.contains(text.convert(text.bounds, to: window)))
                capture(window, name: "\(language)-\(category.rawValue)-end")
            }
        }
    }

    private func capture(_ window: UIWindow, name: String) {
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "font-licences-320x568-" + name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
