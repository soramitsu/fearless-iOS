import SoraFoundation
import UIKit
import XCTest
@testable import fearless

@MainActor
final class UnbondConfirmationFactoryTests: XCTestCase {
    let locale = Locale(identifier: "en_US")

    func testRelayFactoryUsesCurrentControllerAddressAndName() throws {
        let f = UnbondConfirmationFixture()
        let icons = ValidatorInfoIconProbe()
        let factory = StakingUnbondConfirmRelaychainViewModelFactory(asset: f.data.asset.asset, iconGenerator: icons)
        let state = try f.relay(amount: Decimal(1234) / 100)
        let model = try XCTUnwrap(factory.buildViewModel(viewModelState: state))
        XCTAssertEqual(model.senderAddress, state.controller?.toAddress())
        XCTAssertEqual(model.senderName, state.controller?.name)
        XCTAssertEqual(icons.addresses, [model.senderAddress])
        XCTAssertNil(model.senderIcon)
        XCTAssertNil(model.collatorName)
        XCTAssertNil(model.collatorIcon)
        XCTAssertTrue(model.amountString.value(for: locale).contains("12.34"))
    }

    func testRelayFactoryRejectsRemovedControllerAndWrongState() throws {
        let f = UnbondConfirmationFixture()
        let factory = StakingUnbondConfirmRelaychainViewModelFactory(asset: f.data.asset.asset, iconGenerator: ValidatorInfoIconProbe())
        let state = try f.relay()
        state.didReceiveController(result: .success(nil))
        XCTAssertNil(factory.buildViewModel(viewModelState: state))
        XCTAssertNil(try factory.buildViewModel(viewModelState: f.pool()))
    }

    func testRelayHintsExplainRewardResetOnlyWhenNeeded() throws {
        let f = UnbondConfirmationFixture()
        let factory = StakingUnbondConfirmRelaychainViewModelFactory(asset: f.data.asset.asset, iconGenerator: ValidatorInfoIconProbe())
        let state = try f.relay(amount: 99)
        let ordinary = try XCTUnwrap(factory.buildViewModel(viewModelState: state)).hints.value(for: locale)
        XCTAssertEqual(ordinary.map(\.title), [R.string.localizable.stakingHintNoRewards(preferredLanguages: ["en"]), R.string.localizable.stakingHintRedeem(preferredLanguages: ["en"])])
        state.didReceivePayee(result: .success(.staked))
        let reset = try XCTUnwrap(factory.buildViewModel(viewModelState: state)).hints.value(for: locale)
        XCTAssertEqual(reset.count, 3)
        XCTAssertEqual(reset[1].title, R.string.localizable.stakingHintUnbondKillsStash(preferredLanguages: ["en"]))
        XCTAssertTrue(reset.allSatisfy { $0.icon != nil })
    }

    func testPoolFactoryUsesWalletIdentityAndExplainsRedeeming() throws {
        let f = UnbondConfirmationFixture()
        let icons = ValidatorInfoIconProbe()
        let factory = StakingUnbondConfirmPoolViewModelFactory(asset: f.data.asset.asset, iconGenerator: icons)
        let state = try f.pool()
        let model = try XCTUnwrap(factory.buildViewModel(viewModelState: state))
        XCTAssertEqual(model.senderAddress, state.accountAddress)
        XCTAssertEqual(model.senderName, f.data.wallet.name)
        XCTAssertEqual(icons.addresses, [model.senderAddress])
        XCTAssertEqual(model.hints.value(for: locale).count, 2)
        XCTAssertNil(model.collatorName)
        XCTAssertNil(model.collatorIcon)
    }

    func testPoolFactoryRejectsRelayStateAndHasNoInventedDuration() throws {
        let f = UnbondConfirmationFixture()
        let factory = StakingUnbondConfirmPoolViewModelFactory(asset: f.data.asset.asset, iconGenerator: ValidatorInfoIconProbe())
        XCTAssertNil(try factory.buildViewModel(viewModelState: f.relay()))
        XCTAssertNil(try factory.buildBondingDurationViewModel(viewModelState: f.pool()))
    }

    func testParachainFactoryKeepsSenderAndCollatorIdentitiesSeparate() throws {
        let f = UnbondConfirmationFixture()
        let icons = ValidatorInfoIconProbe()
        let factory = StakingUnbondConfirmParachainViewModelFactory(asset: f.data.asset.asset, bondingDuration: 8, iconGenerator: icons)
        let state = try f.parachain(amount: Decimal(1234) / 100)
        let model = try XCTUnwrap(factory.buildViewModel(viewModelState: state))
        XCTAssertEqual(model.senderAddress, state.accountAddress)
        XCTAssertEqual(icons.addresses, [model.senderAddress, "synthetic-collator"])
        XCTAssertEqual(model.senderName, f.data.wallet.name)
        XCTAssertNil(model.senderIcon)
        XCTAssertNil(model.collatorIcon)
        XCTAssertEqual(model.hints.value(for: locale).map(\.title), [R.string.localizable.stakingStakeLessHint(preferredLanguages: ["en"])])
        XCTAssertTrue(model.amountString.value(for: locale).contains("12.34"))
    }

    func testParachainFactoryRejectsOtherFlowForModelAndDuration() throws {
        let f = UnbondConfirmationFixture()
        let factory = StakingUnbondConfirmParachainViewModelFactory(asset: f.data.asset.asset, bondingDuration: 8, iconGenerator: ValidatorInfoIconProbe())
        XCTAssertNil(try factory.buildViewModel(viewModelState: f.pool()))
        XCTAssertNil(try factory.buildBondingDurationViewModel(viewModelState: f.relay()))
    }

    func testParachainDurationUsesChainEraLength() throws {
        let f = UnbondConfirmationFixture()
        let state = try f.parachain()
        let eras = state.chainAsset.chain.erasPerDay * 3
        let factory = StakingUnbondConfirmParachainViewModelFactory(asset: f.data.asset.asset, bondingDuration: eras, iconGenerator: ValidatorInfoIconProbe())
        let duration = try XCTUnwrap(factory.buildBondingDurationViewModel(viewModelState: state)).value(for: locale)
        XCTAssertEqual(duration.title, R.string.localizable.stakingUnstakingPeriod(preferredLanguages: ["en"]))
        XCTAssertEqual(duration.subtitle, R.string.localizable.commonDaysFormat(format: 3, preferredLanguages: ["en"]))
    }

    func testUnknownParachainDurationDoesNotInventADayCount() throws {
        let f = UnbondConfirmationFixture()
        let factory = StakingUnbondConfirmParachainViewModelFactory(asset: f.data.asset.asset, bondingDuration: nil, iconGenerator: ValidatorInfoIconProbe())
        let duration = try XCTUnwrap(factory.buildBondingDurationViewModel(viewModelState: f.parachain())).value(for: locale)
        XCTAssertEqual(duration.title, "")
        XCTAssertEqual(duration.subtitle, "")
    }

    func testAllFactoriesPresentReviewedUnstakeAmountAndHighlightIt() throws {
        let f = UnbondConfirmationFixture()
        let icons = ValidatorInfoIconProbe()
        let resources = [
            StakingUnbondConfirmRelaychainViewModelFactory(asset: f.data.asset.asset, iconGenerator: icons).createStakedAmountViewModel(Decimal(1234) / 100),
            StakingUnbondConfirmPoolViewModelFactory(asset: f.data.asset.asset, iconGenerator: icons).createStakedAmountViewModel(Decimal(1234) / 100),
            StakingUnbondConfirmParachainViewModelFactory(asset: f.data.asset.asset, bondingDuration: nil, iconGenerator: icons).createStakedAmountViewModel(Decimal(1234) / 100)
        ]
        for resource in resources {
            let model = try XCTUnwrap(resource).value(for: locale)
            let range = (model.amountTitle.string as NSString).range(of: "12.34")
            XCTAssertNotEqual(range.location, NSNotFound)
            if range.location != NSNotFound {
                XCTAssertNotNil(model.amountTitle.attribute(.foregroundColor, at: range.location, effectiveRange: nil))
            }
        }
    }
}
