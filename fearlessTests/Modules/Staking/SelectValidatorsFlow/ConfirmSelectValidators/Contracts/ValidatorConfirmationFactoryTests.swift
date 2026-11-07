import BigInt
@testable import fearless
import SoraFoundation
import XCTest

@MainActor
final class ValidatorConfirmationFactoryTests: XCTestCase {
    func testEveryFactoryWaitsForItsConfirmationModel() throws {
        let f = ValidatorConfirmationFixture()
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let h = try f.data.handle(mode); let factory = f.factory(mode)
            XCTAssertNil(try factory.buildViewModel(viewModelState: h.state))
        }
    }

    func testFactoriesRejectEveryOtherFlowForAllFourOutputs() throws {
        let f = ValidatorConfirmationFixture()
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let factory = f.factory(mode)
            for other in SelectConfirmStateFixture.Mode.allCases where other != mode {
                let h = try f.ready(other)
                if let relay = h.state as? SelectConfirmRelayState {
                    relay.didReceiveStakingDuration(result: .success(StakingDuration(session: 3600, era: 21600, unlocking: 2_419_200)))
                } else if let parachain = h.state as? SelectValidatorsConfirmParachainViewModelState {
                    parachain.didReceiveNetworkStakingInfo(info: f.data.network(minimum: 100))
                }
                XCTAssertNil(try factory.buildViewModel(viewModelState: h.state))
                XCTAssertNil(factory.buildHintsViewModel(viewModelState: h.state))
                XCTAssertNil(factory.buildFeeViewModel(viewModelState: h.state, priceData: nil))
                XCTAssertNil(factory.buildAssetBalanceViewModel(viewModelState: h.state, priceData: nil, balance: 100))
            }
        }
    }

    func testInitiatedRelayShowsWalletAmountAndExactValidatorCapacity() throws {
        let f = ValidatorConfirmationFixture(); let h = try f.ready(.relayInitiated); let factory = f.factory(.relayInitiated)
        let m = try XCTUnwrap(factory.buildViewModel(viewModelState: h.state)).value(for: f.locale)
        XCTAssertEqual(m.senderAddress, f.data.wallet.fetch(for: f.data.asset.chain.accountRequest())?.toAddress())
        XCTAssertEqual(m.senderName, f.data.wallet.name); XCTAssertEqual(m.amount?.amount, "12.340 TST")
        XCTAssertEqual(m.validatorsCount, 2); XCTAssertEqual(m.maxValidatorCount, 16)
        XCTAssertNil(m.poolName); XCTAssertNil(m.selectedCollatorViewModel)
        guard case .restake = m.rewardDestination else { return XCTFail("Expected restake") }
    }

    func testExistingRelayShowsControllerWithoutAnotherBondAmount() throws {
        let f = ValidatorConfirmationFixture(); let h = try f.ready(.relayExisting); let factory = f.factory(.relayExisting)
        let m = try XCTUnwrap(factory.buildViewModel(viewModelState: h.state)).value(for: f.locale)
        XCTAssertEqual(m.senderAddress, f.data.validation.account().toAddress())
        XCTAssertEqual(m.senderName, "Test"); XCTAssertNil(m.amount)
        XCTAssertEqual(m.validatorsCount, 2); XCTAssertEqual(m.maxValidatorCount, 16)
        XCTAssertNotNil(m.stakeAmountViewModel); XCTAssertNil(m.poolName)
    }

    func testInitiatedRelayPayoutShowsSeparateRecipientNameAndAddress() throws {
        let f = ValidatorConfirmationFixture(); let s = f.data.relayInitiated(payout: true); f.data.setup(s.didSetup)
        let factory = f.factory(.relayInitiated)
        let m = try XCTUnwrap(factory.buildViewModel(viewModelState: s)).value(for: f.locale)
        guard case let .payout(_, name, address) = m.rewardDestination else { return XCTFail("Expected payout") }
        XCTAssertEqual(name, "Separate recipient"); XCTAssertEqual(address, f.data.payout.toAddress())
        XCTAssertNotEqual(address, m.senderAddress)
    }

    func testExistingRelayPayoutPreservesRecipientWithoutInventingWalletName() throws {
        let f = ValidatorConfirmationFixture(); let s = f.data.relayExisting(payout: true); f.data.setup(s.didSetup)
        let factory = f.factory(.relayExisting)
        let m = try XCTUnwrap(factory.buildViewModel(viewModelState: s)).value(for: f.locale)
        guard case let .payout(_, name, address) = m.rewardDestination else { return XCTFail("Expected payout") }
        XCTAssertEqual(name, ""); XCTAssertEqual(address, f.data.payout.toAddress())
    }

    func testPoolExistingShowsPoolNameAndNoIndividualPayoutOrBond() throws {
        let f = ValidatorConfirmationFixture(); let s = f.data.poolExisting(payout: true); f.data.setup(s.didSetup); s.didReceive(poolName: "Reviewed pool")
        let factory = f.factory(.poolExisting); let m = try XCTUnwrap(factory.buildViewModel(viewModelState: s)).value(for: f.locale)
        XCTAssertEqual(m.poolName, "Reviewed pool"); XCTAssertNil(m.rewardDestination); XCTAssertNil(m.amount)
        XCTAssertEqual(m.validatorsCount, 2); XCTAssertEqual(m.maxValidatorCount, 16)
    }

    func testPoolInitiatedReplacesThenClearsPoolNameWithoutChangingWallet() throws {
        let f = ValidatorConfirmationFixture(); let s = f.data.poolInitiated(); f.data.setup(s.didSetup)
        let factory = f.factory(.poolInitiated)
        for name: String? in ["First", "Replacement", nil] {
            s.didReceive(poolName: name)
            let m = try XCTUnwrap(factory.buildViewModel(viewModelState: s)).value(for: f.locale)
            XCTAssertEqual(m.poolName, name); XCTAssertNil(m.rewardDestination); XCTAssertNil(m.amount)
            XCTAssertEqual(m.senderName, f.data.wallet.name); XCTAssertEqual(m.validatorsCount, 2)
        }
    }

    func testParachainShowsActualCollatorAndStakeWithoutRelayCounts() throws {
        let f = ValidatorConfirmationFixture(); let h = try f.ready(.parachain); let factory = f.factory(.parachain)
        let m = try XCTUnwrap(factory.buildViewModel(viewModelState: h.state)).value(for: f.locale)
        XCTAssertEqual(m.selectedCollatorViewModel?.address, "collator"); XCTAssertNil(m.selectedCollatorViewModel?.name)
        XCTAssertEqual(m.amount?.amount, "12.340 TST"); XCTAssertNil(m.validatorsCount); XCTAssertNil(m.maxValidatorCount)
        XCTAssertNil(m.rewardDestination); XCTAssertNil(m.poolName)
        XCTAssertTrue(try XCTUnwrap(m.stakeAmountViewModel).value(for: f.locale).amountTitle.string.contains("12.34"))
    }

    func testAmountsAndFeesResolveForRequestedLocale() throws {
        let f = ValidatorConfirmationFixture()
        for mode in [SelectConfirmStateFixture.Mode.relayInitiated, .parachain] {
            let h = try f.ready(mode); let factory = f.factory(mode)
            let resource = try XCTUnwrap(factory.buildViewModel(viewModelState: h.state))
            XCTAssertEqual(resource.value(for: Locale(identifier: "de_DE")).amount?.amount, "12,340 TST")
            XCTAssertEqual(resource.value(for: f.locale).amount?.amount, "12.340 TST")
        }
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let h = try f.ready(mode); let factory = f.factory(mode)
            let fee = try XCTUnwrap(factory.buildFeeViewModel(viewModelState: h.state, priceData: nil))
            XCTAssertEqual(fee.value(for: f.locale).amount, "1.25 TST")
            XCTAssertEqual(fee.value(for: Locale(identifier: "de_DE")).amount, "1,25 TST")
        }
    }

    func testNoQuoteAndUnrepresentableQuoteProduceNoFeeResource() throws {
        let f = ValidatorConfirmationFixture()
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let h = try f.data.handle(mode); let factory = f.factory(mode)
            XCTAssertNil(factory.buildFeeViewModel(viewModelState: h.state, priceData: nil))
            h.fee(RuntimeDispatchInfo(feeValue: 125)); XCTAssertNotNil(factory.buildFeeViewModel(viewModelState: h.state, priceData: nil))
            h.fee(RuntimeDispatchInfo(feeValue: BigUInt(1) << 1024))
            XCTAssertNil(factory.buildFeeViewModel(viewModelState: h.state, priceData: nil))
        }
    }

    func testEveryFactoryUsesActualAssetBalanceFormatter() throws {
        let f = ValidatorConfirmationFixture()
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let h = try f.ready(mode); let factory = f.factory(mode)
            let resource = try XCTUnwrap(factory.buildAssetBalanceViewModel(viewModelState: h.state, priceData: nil, balance: 100))
            let expected = f.balanceFactory.createAssetBalanceViewModel(f.data.amount, balance: 100, priceData: nil).value(for: f.locale)
            let value = resource.value(for: f.locale)
            XCTAssertEqual(value.symbol, expected.symbol); XCTAssertEqual(value.balance, expected.balance)
        }
    }

    func testHintsRequireReceivedDurationOrParachainNetworkInfo() throws {
        let f = ValidatorConfirmationFixture()
        for mode in SelectConfirmStateFixture.Mode.allCases {
            let h = try f.ready(mode); XCTAssertNil(f.factory(mode).buildHintsViewModel(viewModelState: h.state))
        }
    }

    func testRelayAndPoolHintsLocalizeExactRewardAndUnlockDurations() throws {
        let f = ValidatorConfirmationFixture()
        for mode in SelectConfirmStateFixture.Mode.allCases where mode != .parachain {
            let h = try f.ready(mode); let s = try XCTUnwrap(h.state as? SelectConfirmRelayState)
            s.didReceiveStakingDuration(result: .success(StakingDuration(session: 3600, era: 21600, unlocking: 2_419_200)))
            let factory = f.factory(mode); let hints = try XCTUnwrap(factory.buildHintsViewModel(viewModelState: h.state))
            let en = hints.value(for: f.locale); let ja = hints.value(for: Locale(identifier: "ja"))
            XCTAssertEqual(en.count, 4); XCTAssertTrue(en[0].title.contains("6")); XCTAssertTrue(en[1].title.contains("28"))
            XCTAssertEqual(ja.count, 4); XCTAssertTrue(ja[0].title.contains("6")); XCTAssertTrue(ja[1].title.contains("28"))
            XCTAssertNotEqual(en.map(\.title), ja.map(\.title))
        }
    }

    func testParachainHintsUseItsNetworkSchedule() throws {
        let f = ValidatorConfirmationFixture(); let s = try f.data.parachain(); s.didReceiveNetworkStakingInfo(info: f.data.network(minimum: 100))
        let factory = f.factory(.parachain); let hints = try XCTUnwrap(factory.buildHintsViewModel(viewModelState: s)).value(for: f.locale)
        XCTAssertEqual(hints.count, 4); XCTAssertTrue(hints[0].title.contains("2")); XCTAssertTrue(hints[1].title.contains("4"))
    }
}
