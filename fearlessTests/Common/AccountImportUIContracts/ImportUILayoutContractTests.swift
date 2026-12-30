import SoraFoundation
import SnapKit
import UIKit
import XCTest
@testable import fearless

@MainActor
final class ImportUILayoutContractTests: XCTestCase {
    func testAppearanceShowsNavigationAndReleasesTheKeyboardObserverOnDisappearance() throws {
        let fixture = try ImportUIFixture()
        let navigation = UINavigationController(rootViewController: fixture.view)
        navigation.isNavigationBarHidden = true
        let keyboardView: KeyboardViewAdoptable = fixture.view
        XCTAssertNil(keyboardView.keyboardHandler)
        fixture.view.beginAppearanceTransition(true, animated: false)
        fixture.view.endAppearanceTransition()
        XCTAssertFalse(navigation.isNavigationBarHidden)
        XCTAssertNotNil(keyboardView.keyboardHandler)
        fixture.view.beginAppearanceTransition(false, animated: false)
        fixture.view.endAppearanceTransition()
        XCTAssertNil(keyboardView.keyboardHandler)
    }

    func testKeyboardResizesTheImportViewportAndRestoresItOnDismissal() throws {
        let fixture = try ImportUIFixture()
        XCTAssertFalse(fixture.view.shouldApplyKeyboardFrame)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = fixture.view
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        fixture.layout()
        XCTAssertTrue(fixture.view.shouldApplyKeyboardFrame)
        XCTAssertNotNil(fixture.view.target)
        let target = fixture.root.adaptiveEntry ? fixture.root.contentView as UIView : fixture.root.nextButton
        let baseline = target.frame
        fixture.view.apply(keyboardFrame: CGRect(x: 0, y: 644, width: 390, height: 200), keyboardHidden: false)
        XCTAssertEqual(target.frame.maxY, baseline.maxY - 200, accuracy: 0.5)
        XCTAssertEqual(target.frame.width, baseline.width, accuracy: 0.5)
        fixture.view.apply(keyboardFrame: .zero, keyboardHidden: true)
        XCTAssertEqual(target.frame.maxY, baseline.maxY, accuracy: 0.5)
    }

    func testContinueRemainsReachableAcrossPhoneWidths() throws {
        let fixture = try ImportUIFixture()
        for width: CGFloat in [320, 390, 430] {
            fixture.layout(width: width)
            let button = fixture.root.nextButton
            XCTAssertGreaterThan(button.bounds.width, 0)
            XCTAssertGreaterThan(button.bounds.height, 0)
            if fixture.root.adaptiveEntry {
                let scroll = fixture.root.contentView.scrollView
                XCTAssertTrue(button.isDescendant(of: scroll))
                let rect = button.convert(button.bounds, to: scroll)
                scroll.scrollRectToVisible(rect, animated: false)
                XCTAssertTrue(scroll.bounds.insetBy(dx: -0.5, dy: -0.5).contains(rect))
            } else {
                XCTAssertTrue(fixture.root.bounds.contains(button.frame))
                XCTAssertLessThanOrEqual(fixture.root.contentView.frame.maxY, button.frame.minY)
                XCTAssertEqual(button.frame.minX, UIConstants.bigOffset, accuracy: 0.5)
                XCTAssertEqual(width - button.frame.maxX, UIConstants.bigOffset, accuracy: 0.5)
            }
        }
    }

    func testSubstrateDerivationFieldFitsInsideItsVisibleBorderedContainer() throws {
        let fixture = try ImportUIFixture()
        fixture.showAdvanced()
        let field = fixture.root.substrateDerivationPathField
        let container = try XCTUnwrap(field.superview)
        XCTAssertFalse(container.isHidden)
        XCTAssertFalse(fixture.root.advancedContainerView.isHidden)
        XCTAssertGreaterThan(field.frame.height, 0)
        XCTAssertGreaterThan(container.bounds.height, 0)
        XCTAssertGreaterThanOrEqual(field.frame.minY, 0)
        XCTAssertLessThanOrEqual(field.frame.maxY, container.bounds.maxY)
    }

    func testEthereumDerivationFieldFitsInsideItsVisibleBorderedContainer() throws {
        let fixture = try ImportUIFixture()
        fixture.showAdvanced()
        let field = fixture.root.ethereumDerivationPathField
        let container = try XCTUnwrap(field.superview)
        XCTAssertFalse(container.isHidden)
        XCTAssertFalse(fixture.root.advancedContainerView.isHidden)
        XCTAssertGreaterThan(field.frame.height, 0)
        XCTAssertGreaterThan(container.bounds.height, 0)
        XCTAssertGreaterThanOrEqual(field.frame.minY, 0)
        XCTAssertLessThanOrEqual(field.frame.maxY, container.bounds.maxY)
    }

    func testLocalizationAssignedBeforeLoadingIsUsedWhenTheScreenLoads() throws {
        let fixture = try ImportUIFixture(load: false)
        fixture.locale.selectedLocalization = "ja"
        XCTAssertFalse(fixture.view.isViewLoaded)
        fixture.view.loadViewIfNeeded()
        XCTAssertEqual(fixture.view.title, R.string.localizable.importWallet(preferredLanguages: ["ja"]))
        XCTAssertEqual(fixture.root.locale.identifier, "ja")
        XCTAssertEqual(fixture.output.actions, ["setup"])
    }

    func testLanguageChangeAfterLoadingUpdatesTitleAndVisibleContinueText() throws {
        let fixture = try ImportUIFixture()
        let expectedTitle = R.string.localizable.importWallet(preferredLanguages: ["ja"])
        XCTAssertNotEqual(expectedTitle, R.string.localizable.importWallet(preferredLanguages: ["en"]))
        fixture.locale.selectedLocalization = "ja"
        XCTAssertEqual(fixture.root.locale.identifier, "ja")
        XCTAssertEqual(fixture.view.title, expectedTitle)
        XCTAssertEqual(
            fixture.root.nextButton.imageWithTitleView?.title,
            R.string.localizable.commonContinue(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(fixture.output.actions, ["setup"])
    }

    func testLanguageChangeRefreshesTheEmptyUploadHintAndFutureSourceTitle() throws {
        let fixture = try ImportUIFixture()
        fixture.view.setSource(type: .keystore, chainType: .substrate, selectable: true)
        fixture.view.setSource(viewModel: fixture.model())
        let expectedHint = R.string.localizable.recoverJsonHint(preferredLanguages: ["ja"])
        XCTAssertNotEqual(expectedHint, R.string.localizable.recoverJsonHint(preferredLanguages: ["en"]))
        fixture.locale.selectedLocalization = "ja"
        XCTAssertEqual(fixture.root.uploadView.subtitle, expectedHint)
        fixture.view.setSource(type: .seed, chainType: .substrate, selectable: true)
        XCTAssertEqual(
            fixture.root.sourceTypeView.actionControl.contentView.subtitleLabelView.text,
            R.string.localizable.importRawSeed(preferredLanguages: ["ja"])
        )
    }

    func testLayoutLocaleChangeRefreshesItsOwnLabelsWithoutAController() {
        let layout = AccountImportViewLayout()
        layout.locale = Locale(identifier: "en")
        layout.locale = Locale(identifier: "ja")
        XCTAssertEqual(
            layout.sourceTypeView.actionControl.contentView.titleLabel.text,
            R.string.localizable.importSourcePickerTitle(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(
            layout.usernameTextField.title,
            R.string.localizable.usernameSetupChooseTitle(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(
            layout.passwordTextField.title,
            R.string.localizable.accountImportPasswordPlaceholder(preferredLanguages: ["ja"])
        )
        XCTAssertEqual(
            layout.nextButton.imageWithTitleView?.title,
            R.string.localizable.commonContinue(preferredLanguages: ["ja"])
        )
    }

    // The design's darkest colour is navy. A view with a pure black background shows as a box, or as a page of another colour.
    func testNoViewPaintsBlackOverThePageColour() throws {
        let fixture = try ImportUIFixture()
        fixture.bindTextSource()
        fixture.showAdvanced()
        XCTAssertEqual(blackViews(in: fixture.root), [])
        XCTAssertEqual(blackViews(in: AddCustomNodeViewLayout()), [])
        XCTAssertEqual(blackViews(in: NodeSelectionViewLayout()), [])
        XCTAssertEqual(blackViews(in: WarningAlertViewLayout()), [])
    }

    private func blackViews(in view: UIView) -> [String] {
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        var red: CGFloat = 1, green: CGFloat = 1, blue: CGFloat = 1, alpha: CGFloat = 0
        view.backgroundColor?.resolvedColor(with: dark).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let isBlack = alpha == 1 && max(red, green, blue) == 0
        return (isBlack ? [String(describing: type(of: view))] : []) + view.subviews.flatMap(blackViews)
    }

    func testKeyboardFrameWithoutAResponderPreservesExistingScrollInsets() throws {
        let fixture = try ImportUIFixture()
        fixture.layout()
        let inset = UIEdgeInsets(top: 3, left: 4, bottom: 5, right: 6)
        fixture.root.contentView.scrollView.contentInset = inset
        XCTAssertNil(fixture.root.firstResponder)
        fixture.view.updateWhileKeyboardFrameChanging(CGRect(x: 0, y: 500, width: 390, height: 344))
        XCTAssertEqual(fixture.root.contentView.scrollView.contentInset, inset)
        fixture.view.updateWhileKeyboardFrameChanging(.zero)
        XCTAssertEqual(fixture.root.contentView.scrollView.contentInset, inset)
    }
}
