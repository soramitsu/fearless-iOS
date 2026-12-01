import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class RedeemConfirmationFactoryTests: XCTestCase {
    let locale = Locale(identifier: "en_US")

    func factory(_ mode: RedeemConfirmationFixture.Mode, _ f: RedeemConfirmationFixture, icons: ValidatorInfoIconProbe = ValidatorInfoIconProbe()) -> StakingRedeemConfirmationViewModelFactoryProtocol {
        let balance = BalanceViewModelFactory(targetAssetInfo: f.data.asset.asset.displayInfo, selectedMetaAccount: f.data.wallet)
        switch mode {
        case .relay: return StakingRedeemConfirmationRelaychainViewModelFactory(asset: f.data.asset.asset, balanceViewModelFactory: balance, iconGenerator: icons)
        case .pool: return StakingRedeemConfirmationPoolViewModelFactory(asset: f.data.asset.asset, balanceViewModelFactory: balance, iconGenerator: icons)
        case .parachain: return StakingRedeemConfirmationParachainViewModelFactory(asset: f.data.asset.asset, balanceViewModelFactory: balance, iconGenerator: icons)
        }
    }

    func testRelayDisplaysOnlyMaturedAmountAndExactControllerIdentity() throws {
        let f = RedeemConfirmationFixture(); let state = try f.relay(); let icons = ValidatorInfoIconProbe()
        let model = try XCTUnwrap(factory(.relay, f, icons: icons).buildViewModel(viewModelState: state))
        XCTAssertEqual(model.amountString.value(for: locale), "5")
        XCTAssertEqual(model.senderAddress, state.controller?.toAddress())
        XCTAssertEqual(model.senderName, state.controller?.name)
        XCTAssertEqual(icons.addresses, [model.senderAddress]); XCTAssertNil(model.senderIcon)
        XCTAssertNil(model.collatorName); XCTAssertNil(model.collatorIcon)
    }

    func testRelayFactoryRequiresCurrentEraAndLedger() throws {
        let f = RedeemConfirmationFixture(); let state = try f.relay(ready: false); let make = factory(.relay, f)
        XCTAssertNil(make.buildViewModel(viewModelState: state))
        XCTAssertNil(make.buildAssetViewModel(viewModelState: state, priceData: nil))
        try state.didReceiveStakingLedger(result: .success(f.data.ledger(10000)))
        XCTAssertNil(make.buildViewModel(viewModelState: state))
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 7)))
        XCTAssertNotNil(make.buildViewModel(viewModelState: state))
        state.didReceiveActiveEra(result: .success(nil))
        XCTAssertNil(make.buildViewModel(viewModelState: state))
    }

    func testPoolFactoryUsesMaturityBoundaryAndCurrentWalletIdentity() throws {
        let f = RedeemConfirmationFixture(); let state = try f.pool(); let make = factory(.pool, f)
        let model = try XCTUnwrap(make.buildViewModel(viewModelState: state))
        XCTAssertEqual(model.senderAddress, state.address); XCTAssertEqual(model.senderName, f.data.wallet.name)
        XCTAssertEqual(model.amountString.value(for: locale), "5")
        state.didReceiveActiveEra(result: .success(ActiveEraInfo(index: 6)))
        XCTAssertEqual(try XCTUnwrap(make.buildViewModel(viewModelState: state)).amountString.value(for: locale), "0")
        XCTAssertEqual(model.title.value(for: locale), R.string.localizable.stakingRedeem(preferredLanguages: ["en"]))
    }

    func testRemovedPoolMembershipClearsBothFactoryResources() throws {
        let f = RedeemConfirmationFixture(); let state = try f.pool(); let make = factory(.pool, f)
        state.didReceiveStakeInfo(result: .success(nil))
        XCTAssertNil(make.buildViewModel(viewModelState: state)); XCTAssertNil(make.buildAssetViewModel(viewModelState: state, priceData: nil))
    }

    func testParachainSeparatesSenderAndCollatorAndFormatsExactRevocation() throws {
        let f = RedeemConfirmationFixture(); let state = try f.parachain(); let icons = ValidatorInfoIconProbe()
        let model = try XCTUnwrap(factory(.parachain, f, icons: icons).buildViewModel(viewModelState: state))
        XCTAssertEqual(model.senderAddress, state.address); XCTAssertEqual(model.senderName, f.data.wallet.name)
        XCTAssertEqual(icons.addresses, [model.senderAddress, "synthetic-collator"])
        XCTAssertEqual(model.amountString.value(for: locale), "12.34")
        XCTAssertEqual(model.title.value(for: locale), R.string.localizable.stakingRevokeTokens(preferredLanguages: ["en"]))
        XCTAssertNil(model.collatorIcon)
    }

    func testFactoriesRejectOtherFlowStatesForBothResources() throws {
        let f = RedeemConfirmationFixture()
        for (mode, other) in [(RedeemConfirmationFixture.Mode.relay, RedeemConfirmationFixture.Mode.pool), (.pool, .parachain), (.parachain, .relay)] {
            let make = factory(mode, f); let h = try f.handle(other)
            XCTAssertNil(make.buildViewModel(viewModelState: h.state))
            XCTAssertNil(make.buildAssetViewModel(viewModelState: h.state, priceData: nil))
        }
    }

    func testEveryFlowBuildsRealAssetBalanceForExactRedeemableAmount() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            let value = try XCTUnwrap(factory(mode, f).buildAssetViewModel(viewModelState: h.state, priceData: nil)).value(for: locale)
            XCTAssertEqual(value.symbol, "TST")
            XCTAssertTrue(try XCTUnwrap(value.balance).contains(mode == .parachain ? "12.34" : "5"))
        }
    }

    func testEveryFlowHighlightsItsReviewedStakeAmount() throws {
        for mode in RedeemConfirmationFixture.Mode.allCases {
            let f = RedeemConfirmationFixture(); let h = try f.handle(mode)
            let model = try XCTUnwrap(factory(mode, f).buildViewModel(viewModelState: h.state))
            let amount = try XCTUnwrap(model.stakeAmountViewModel).value(for: locale).amountTitle
            let range = (amount.string as NSString).range(of: mode == .parachain ? "12.34" : "5")
            XCTAssertNotEqual(range.location, NSNotFound)
            if range.location != NSNotFound {
                XCTAssertNotNil(amount.attribute(.foregroundColor, at: range.location, effectiveRange: nil))
            }
        }
    }

    func testOnlyParachainIncludesItsLocalizedStakeLessHint() {
        let f = RedeemConfirmationFixture()
        XCTAssertTrue(factory(.relay, f).buildHints().value(for: locale).isEmpty)
        XCTAssertTrue(factory(.pool, f).buildHints().value(for: locale).isEmpty)
        let hints = factory(.parachain, f).buildHints().value(for: locale)
        XCTAssertEqual(hints.map(\.title), [R.string.localizable.stakingStakeLessHint(preferredLanguages: ["en"])])
        XCTAssertNotNil(hints.first?.icon)
    }
}
