import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class PoolCreateLayoutModelTests: XCTestCase {
    func testRealFactoryKeepsEachRoleNameAndAdvancesThePoolIdentity() {
        let names = ["depositor", "nominator", "bouncer", "root"]
        let wallets = names.enumerated()
            .map { PoolCreateContractFixture.wallet($0.element, byte: UInt8($0.offset + 1)) }
        let model = StakingPoolCreateViewModelFactory().buildViewModel(
            wallet: wallets[0], nominatorWallet: wallets[1], bouncer: wallets[2], rootWallet: wallets[3],
            lastPoolId: 17
        )
        XCTAssertEqual(model.poolId, 18)
        XCTAssertEqual([model.depositor, model.naminator, model.bouncer, model.root], names)
    }

    func testLastRepresentableNewPoolIdIsDisplayedWithoutWrapping() {
        let wallet = PoolCreateContractFixture.wallet("last", byte: 1)
        let model = StakingPoolCreateViewModelFactory().buildViewModel(
            wallet: wallet, nominatorWallet: wallet, bouncer: wallet, rootWallet: wallet,
            lastPoolId: UInt32.max - 1
        )
        XCTAssertEqual(model.poolId, Int(UInt32.max))
    }

    func testRebindingAnUnknownPoolIdentityClearsTheOldVisibleId() {
        let layout = StakingPoolCreateViewLayout()
        layout
            .bind(viewModel: StakingPoolCreateViewModel(
                poolId: 18,
                depositor: "D",
                root: "R",
                naminator: "N",
                bouncer: "B"
            ))
        XCTAssertEqual(layout.poolIdView.text, "18")
        layout
            .bind(viewModel: StakingPoolCreateViewModel(
                poolId: nil,
                depositor: "D",
                root: "R",
                naminator: "N",
                bouncer: "B"
            ))
        XCTAssertTrue(layout.poolIdView.text?.isEmpty ?? true)
    }

    func testRebindingRoleNamesReplacesEveryVisibleValueIncludingEmptyStrings() {
        let layout = StakingPoolCreateViewLayout()
        layout
            .bind(viewModel: StakingPoolCreateViewModel(
                poolId: 18,
                depositor: "D",
                root: "R",
                naminator: "N",
                bouncer: "B"
            ))
        layout
            .bind(viewModel: StakingPoolCreateViewModel(
                poolId: 19,
                depositor: "",
                root: "R2",
                naminator: "",
                bouncer: "B2"
            ))
        XCTAssertEqual(layout.poolIdView.text, "19")
        XCTAssertEqual(layout.depositorView.text, "")
        XCTAssertEqual(layout.rootAccountView.subtitle, "R2")
        XCTAssertEqual(layout.nominatorView.subtitle, "")
        XCTAssertEqual(layout.bouncerView.subtitle, "B2")
    }

    func testGeneratedIdentityAndDepositorAreReadOnlyWhileTheNameCanBeEdited() {
        let layout = StakingPoolCreateViewLayout()
        XCTAssertFalse(layout.poolIdView.isUserInteractionEnabled)
        XCTAssertFalse(layout.depositorView.isUserInteractionEnabled)
        XCTAssertTrue(layout.poolNameInputView.isUserInteractionEnabled)
        XCTAssertTrue(layout.rootAccountView.isUserInteractionEnabled)
        XCTAssertTrue(layout.nominatorView.isUserInteractionEnabled)
        XCTAssertTrue(layout.bouncerView.isUserInteractionEnabled)
    }

    func testControllerLocaleRefreshUpdatesRealCreateTitleAndRoleLabels() throws {
        let fixture = try PoolCreateControllerFixture()
        fixture.locale.selectedLocalization = "ja"
        fixture.controller.applyLocalization()
        let languages = fixture.layout.locale.rLanguages
        XCTAssertEqual(fixture.layout.locale.languageCode, "ja")
        XCTAssertEqual(
            fixture.layout.feeView.actionButton.imageWithTitleView?.title,
            R.string.localizable.commonCreate(preferredLanguages: languages)
        )
        XCTAssertEqual(
            fixture.layout.poolNameInputView.title,
            R.string.localizable.poolStakingPoolName(preferredLanguages: languages)
        )
        XCTAssertEqual(
            fixture.layout.rootAccountView.title,
            R.string.localizable.stakingPoolCreateRoot(preferredLanguages: languages)
        )
        XCTAssertEqual(
            fixture.layout.nominatorView.title,
            R.string.localizable.stakingPoolCreateNominator(preferredLanguages: languages)
        )
        XCTAssertEqual(
            fixture.layout.bouncerView.title,
            R.string.localizable.stakingPoolCreateStateToggler(preferredLanguages: languages)
        )
    }

    func testContentAndAmountFieldsStayAboveTheActionFooterAcrossPhoneWidths() throws {
        let fixture = try PoolCreateControllerFixture()
        for width: CGFloat in [320, 430] {
            fixture.layout.frame = CGRect(x: 0, y: 0, width: width, height: 844)
            fixture.layout.setNeedsLayout()
            fixture.layout.layoutIfNeeded()
            XCTAssertGreaterThan(fixture.layout.feeView.frame.height, 0)
            XCTAssertLessThanOrEqual(fixture.layout.contentView.frame.maxY, fixture.layout.feeView.frame.minY)
            XCTAssertEqual(fixture.layout.amountView.frame.height, 92, accuracy: 0.5)
            XCTAssertGreaterThan(fixture.layout.amountView.frame.width, 0)
            XCTAssertLessThanOrEqual(fixture.layout.amountView.frame.width, width)
            XCTAssertNotNil(fixture.controller.target)
        }
    }
}
