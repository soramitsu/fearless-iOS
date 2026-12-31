import UIKit
import XCTest
@testable import fearless

final class ScreenActionLayoutTests: XCTestCase {
    func testPoolCreationConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPoolCreateConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testPoolRoleConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = PoolRolesConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.confirmButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testChoosePoolActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPoolJoinChoosePoolViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.poolStakingChoosepoolButtonTitle(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testPoolJoinConfigurationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPoolJoinConfigViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.feeView.actionButton,
                title: { R.string.localizable.poolStakingJoinButtonTitle(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testPoolJoinConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPoolJoinConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testPoolStartActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPoolStartViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.joinButton,
                title: { R.string.localizable.poolStakingJoinTitle(preferredLanguages: $0.rLanguages) }
            ),
            Action(
                button: view.createButton,
                title: { R.string.localizable.stakingPoolStartCreateButtonTitle(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testPoolManagementActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPoolManagementViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.stakeMoreButton,
                title: { R.string.localizable.stakingBondMore_v190(preferredLanguages: $0.rLanguages) }
            ),
            Action(
                button: view.unstakeButton,
                title: { R.string.localizable.stakingUnbond_v190(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testPoolCreationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = StakingPoolCreateViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.feeView.actionButton,
                title: { R.string.localizable.commonCreate(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testLiquiditySupplyActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = LiquidityPoolSupplyViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.previewButton,
                title: { R.string.localizable.commonPreview(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testLiquidityRemovalActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = LiquidityPoolRemoveLiquidityViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.previewButton,
                title: { R.string.localizable.commonPreview(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testLiquiditySupplyConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = LiquidityPoolSupplyConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.confirmButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testLiquidityRemovalConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = LiquidityPoolRemoveLiquidityConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.confirmButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testLiquidityDetailsActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = LiquidityPoolDetailsViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.supplyButton,
                title: { R.string.localizable.lpSupplyButtonTitle(preferredLanguages: $0.rLanguages) }
            ),
            Action(
                button: view.removeButton,
                title: { R.string.localizable.lpRemoveButtonTitle(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testNftRecipientActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = NftSendViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.actionButton,
                title: { R.string.localizable.commonContinue(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testNftConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = NftSendConfirmViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.confirmButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testWalletConnectConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = WalletConnectConfirmationViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.confirmButton,
                title: { R.string.localizable.commonSign(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testWalletConnectConnectionsActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = WalletConnectActiveSessionsViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.createNewConnectionButton,
                title: { R.string.localizable.createNewConnection(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testWalletConnectSessionActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = WalletConnectSessionViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.actionButton,
                title: { R.string.localizable.commonPreview(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testCrossChainConfirmationActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = CrossChainConfirmationViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.confirmButton,
                title: { R.string.localizable.commonConfirm(preferredLanguages: $0.rLanguages) }
            )
        ])
    }

    func testPolkaswapDisclaimerActionsRemainLocalizedAndTouchableOnCompactScreens() {
        let view = PolkaswapDisclaimerViewLayout()
        assertActionLayout(view: view, localize: { view.locale = $0 }, actions: [
            Action(
                button: view.continueButton,
                title: { R.string.localizable.commonContinue(preferredLanguages: $0.rLanguages) }
            )
        ])
    }
}

extension ScreenActionLayoutTests {
    struct Action {
        let button: TriangularedButton
        let title: (Locale) -> String
    }

    func assertActionLayout(
        view: UIView,
        localize: (Locale) -> Void,
        actions: [Action],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Exercise layout both before and after the locale/width change. This
        // catches fixed widths, missing localized actions, and undersized tap
        // targets while permitting content that is intentionally scrollable.
        for locale in [Locale(identifier: "en"), Locale(identifier: "ja")] {
            localize(locale)
            for size in [CGSize(width: 320, height: 568), CGSize(width: 390, height: 844)] {
                view.frame = CGRect(origin: .zero, size: size)
                view.setNeedsLayout()
                view.layoutIfNeeded()
                for action in actions {
                    XCTAssertEqual(
                        action.button.imageWithTitleView?.title,
                        action.title(locale),
                        file: file,
                        line: line
                    )
                    XCTAssertFalse(action.title(locale).isEmpty, file: file, line: line)
                    XCTAssertTrue(action.button.isDescendant(of: view), file: file, line: line)
                    guard !action.button.isHidden else { continue }
                    let frame = action.button.convert(action.button.bounds, to: view)
                    XCTAssertTrue(frame.origin.x.isFinite && frame.origin.y.isFinite, file: file, line: line)
                    XCTAssertGreaterThanOrEqual(frame.height, 44, file: file, line: line)
                    XCTAssertGreaterThan(frame.width, 0, file: file, line: line)
                    XCTAssertGreaterThanOrEqual(frame.minX, -0.5, file: file, line: line)
                    XCTAssertLessThanOrEqual(frame.maxX, size.width + 0.5, file: file, line: line)
                }
            }
        }
    }
}
