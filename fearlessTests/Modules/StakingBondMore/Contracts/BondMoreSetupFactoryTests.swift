import Foundation
import XCTest
@testable import fearless

final class BondMoreSetupFactoryTests: XCTestCase {
    func testPoolFactoryShowsTheSelectedPoolWalletAccount() throws {
        let f = BondMoreSetupFixture(); let state = f.pool()
        let model = try XCTUnwrap(f.factory(.pool).buildAccountViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        XCTAssertEqual(model.name, f.data.wallet.name)
        XCTAssertEqual(model.title, R.string.localizable.commonAccount(preferredLanguages: ["en"]))
        XCTAssertNil(f.factory(.pool).buildCollatorViewModel(viewModelState: state, locale: Locale(identifier: "en")))
    }

    func testPoolFactoryRejectsParachainAccountAndCollatorState() throws {
        let f = BondMoreSetupFixture(); let state = try f.parachain(); let factory = f.factory(.pool)
        XCTAssertNil(factory.buildAccountViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        XCTAssertNil(factory.buildCollatorViewModel(viewModelState: state, locale: Locale(identifier: "en")))
    }

    func testParachainFactoryShowsTheSelectedWalletAndUnnamedCollatorAddress() throws {
        let f = BondMoreSetupFixture(); let state = try f.parachain(); let factory = f.factory(.delegator)
        let account = try XCTUnwrap(factory.buildAccountViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        let candidate = try XCTUnwrap(factory.buildCollatorViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        XCTAssertEqual(account.name, f.data.wallet.name); XCTAssertEqual(candidate.name, state.candidate.address)
        XCTAssertEqual(candidate.title, R.string.localizable.parachainStakingCollator(preferredLanguages: ["en"]))
    }

    func testParachainFactoryRejectsPoolAndRelayState() {
        let f = BondMoreSetupFixture(); let factory = f.factory(.delegator)
        for state in [f.pool() as StakingBondMoreViewModelState, f.relay()] {
            XCTAssertNil(factory.buildAccountViewModel(viewModelState: state, locale: Locale(identifier: "en")))
            XCTAssertNil(factory.buildCollatorViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        }
    }

    func testIconFailurePreservesExactAccountAndCollatorIdentity() throws {
        let f = BondMoreSetupFixture(); let state = try f.parachain(); let icons = ValidatorInfoIconProbe()
        let factory = f.factory(.delegator, icons: icons)
        let account = try XCTUnwrap(factory.buildAccountViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        let candidate = try XCTUnwrap(factory.buildCollatorViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        XCTAssertEqual(icons.addresses, try [XCTUnwrap(state.accountAddress), state.candidate.address])
        XCTAssertNil(account.icon); XCTAssertNil(candidate.icon); XCTAssertEqual(candidate.name, "setup-collator")
    }

    func testHintResourcesUseRequestedLocaleAndTheCorrectStakingFlow() throws {
        let f = BondMoreSetupFixture()
        for mode in BondMoreSetupFixture.Mode.allCases {
            let resource = try XCTUnwrap(f.factory(mode).buildHintViewModel(viewModelState: f.handle(mode).state, locale: Locale(identifier: "en")))
            for language in ["en", "de"] {
                let expected = mode == .delegator || mode == .collator
                    ? R.string.localizable.parachainStakingHintRewardBondMore(preferredLanguages: [language])
                    : R.string.localizable.stakingHintRewardBondMore(preferredLanguages: [language])
                XCTAssertEqual(resource.value(for: Locale(identifier: language)), expected)
            }
        }
    }

    func testRelayFlowDoesNotInventAccountOrCollatorRows() {
        let f = BondMoreSetupFixture(); let factory = f.factory(.relay); let state = f.relay()
        XCTAssertNil(factory.buildAccountViewModel(viewModelState: state, locale: Locale(identifier: "en")))
        XCTAssertNil(factory.buildCollatorViewModel(viewModelState: state, locale: Locale(identifier: "en")))
    }
}
