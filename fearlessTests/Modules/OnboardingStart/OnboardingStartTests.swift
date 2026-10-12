@testable import fearless
import SoraFoundation
import UIKit
import XCTest

@MainActor
final class OnboardingStartTests: XCTestCase {
    private final class Presenter: OnboardingMainPresenterProtocol {
        func setup() {}
        func activateSignup() {}
        func activateAccountRestore() {}
        func activateTerms() {}
        func activatePrivacy() {}
        func didTapGetPreinstalled() {}
    }

    func testWelcomeBaselineNormalAndMaximumType() async throws {
        for language in ["en", "ru", "ja", "zh-Hans", "id", "pt-PT", "tr", "vi"] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let controller = OnboardingMainViewController(nib: R.nib.onbordingMain)
                controller.presenter = Presenter()
                let localization = try XCTUnwrap(LocalizationManager(localization: language))
                controller.localizationManager = localization
                controller.termDecorator = CompoundAttributedStringDecorator.legal(for: localization.selectedLocale)
                let navigation = FearlessNavigationController(rootViewController: controller)
                let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
                let window = UIWindow(windowScene: scene)
                window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
                window.overrideUserInterfaceStyle = .dark
                if #available(iOS 17.0, *) { window.traitOverrides.preferredContentSizeCategory = category }
                window.traitCollection.performAsCurrent {
                    window.rootViewController = navigation
                    window.makeKeyAndVisible()
                    window.layoutIfNeeded()
                }
                defer { window.isHidden = true; window.rootViewController = nil }
                await Task.yield()
                window.layoutIfNeeded()
                let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: image)
                attachment.name = "welcome-before-\(language)-\(category.rawValue)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}
