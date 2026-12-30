import SoraFoundation
import SSFUtils
import XCTest
@testable import fearless

@MainActor
final class PayoutConfirmationFactoryTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    func testRelayRowsPreserveAccountThenRewardIdentity() throws {
        let f = PayoutConfirmationFixture(); let state = f.relay(); let account = f.data.validation.account()
        state.didRecieve(account: account, rewardAmount: Decimal(1250) / 100)
        let rows = f.relayFactory().createPayoutConfirmViewModel(viewModelState: state, priceData: nil).map { $0.value(for: en) }
        XCTAssertEqual(rows.count, 2)
        guard case let .accountInfo(info) = rows[0], case let .rewardAmountViewModel(reward) = rows[1] else { return XCTFail("Wrong payout row order") }
        XCTAssertEqual(info.address, try AddressFactory.address(for: account.accountId, chain: f.data.asset.chain))
        XCTAssertEqual(info.name, account.name); XCTAssertTrue(reward.tokenAmountText.contains("12.5")); XCTAssertTrue(reward.tokenAmountText.contains("TST"))
        XCTAssertNil(reward.usdAmountText)
    }

    func testRestakeDestinationIsASeparateLocalizedReviewRow() {
        let f = PayoutConfirmationFixture(); let state = f.relay()
        state.didReceiveRewardDestination(result: .success(.restake))
        let rows = f.relayFactory().createPayoutConfirmViewModel(viewModelState: state, priceData: nil)
        XCTAssertEqual(rows.count, 2)
        guard case let .restakeDestination(row) = rows[0].value(for: en) else { return XCTFail("Expected restake destination") }
        XCTAssertEqual(row.titleText, R.string.localizable.stakingRewardsDestinationTitle(preferredLanguages: en.rLanguages))
        XCTAssertEqual(row.valueText, R.string.localizable.stakingRestakeTitle(preferredLanguages: en.rLanguages))
    }

    func testNamedPayoutDestinationKeepsItsExactAddress() {
        let f = PayoutConfirmationFixture(); let state = f.relay()
        state.didReceiveRewardDestination(result: .success(.payout(account: DisplayAddress(address: "reviewed-destination", username: "Rewards wallet"))))
        let rows = f.relayFactory().createPayoutConfirmViewModel(viewModelState: state, priceData: nil)
        guard case let .accountInfo(row) = rows[0].value(for: en) else { return XCTFail("Expected payout destination") }
        XCTAssertEqual(row.address, "reviewed-destination"); XCTAssertEqual(row.name, "Rewards wallet")
    }

    func testUnnamedPayoutDestinationFallsBackToItsAddress() {
        let f = PayoutConfirmationFixture(); let state = f.relay()
        state.didReceiveRewardDestination(result: .success(.payout(account: DisplayAddress(address: "reviewed-destination", username: ""))))
        let rows = f.relayFactory().createPayoutConfirmViewModel(viewModelState: state, priceData: nil)
        guard case let .accountInfo(row) = rows[0].value(for: en) else { return XCTFail("Expected payout destination") }
        XCTAssertEqual(row.name, "reviewed-destination"); XCTAssertEqual(row.address, "reviewed-destination")
    }

    func testRemovingDestinationRemovesItsPreviouslyBuiltRow() {
        let f = PayoutConfirmationFixture(); let state = f.relay(); let factory = f.relayFactory()
        state.didReceiveRewardDestination(result: .success(.restake))
        XCTAssertEqual(factory.createPayoutConfirmViewModel(viewModelState: state, priceData: nil).count, 2)
        state.didReceiveRewardDestination(result: .success(nil))
        let rows = factory.createPayoutConfirmViewModel(viewModelState: state, priceData: nil)
        XCTAssertEqual(rows.count, 1)
        guard case .rewardAmountViewModel = rows[0].value(for: en) else { return XCTFail("Only the current reward may remain") }
    }

    func testRewardResourceUsesTheRequestedLocaleForTheSameAmount() throws {
        let f = PayoutConfirmationFixture(); let state = f.relay()
        state.didRecieve(account: f.data.validation.account(), rewardAmount: Decimal(1250) / 100)
        let row = try XCTUnwrap(f.relayFactory().createPayoutConfirmViewModel(viewModelState: state, priceData: nil).last)
        for (locale, amount) in [(en, "12.5"), (Locale(identifier: "de_DE"), "12,5")] {
            guard case let .rewardAmountViewModel(value) = row.value(for: locale) else { return XCTFail("Expected reward amount") }
            XCTAssertTrue(value.tokenAmountText.contains(amount)); XCTAssertTrue(value.tokenAmountText.contains("TST"))
        }
    }

    func testBothFactoriesRejectTheOtherFlowState() {
        let f = PayoutConfirmationFixture(); let relay = f.relayFactory(); let pool = f.poolFactory()
        XCTAssertTrue(relay.createPayoutConfirmViewModel(viewModelState: f.pool(), priceData: nil).isEmpty)
        XCTAssertNil(relay.createSinglePayoutConfirmationViewModel(viewModelState: f.pool(), priceData: nil))
        XCTAssertTrue(pool.createPayoutConfirmViewModel(viewModelState: f.relay(), priceData: nil).isEmpty)
        XCTAssertNil(pool.createSinglePayoutConfirmationViewModel(viewModelState: f.relay(), priceData: nil))
    }

    func testPoolSingleReviewPreservesSenderAndExactClaimedAmount() throws {
        let f = PayoutConfirmationFixture(); let state = f.pool(); let account = f.data.validation.account()
        state.didRecieve(account: account, rewardAmount: Decimal(375) / 100)
        let model = try XCTUnwrap(f.poolFactory().createSinglePayoutConfirmationViewModel(viewModelState: state, priceData: nil))
        XCTAssertEqual(model.senderAddress, account.toAddress()); XCTAssertEqual(model.senderName, account.name)
        XCTAssertTrue(model.amountString.value(for: en).contains("3.75"))
        XCTAssertTrue(try XCTUnwrap(model.amount).value(for: en).amountTitle.string.contains("3.75"))
    }

    func testPoolAmountResourcesLocalizeWithoutChangingTheReward() throws {
        let f = PayoutConfirmationFixture(); let state = f.pool()
        state.didRecieve(account: f.data.validation.account(), rewardAmount: Decimal(375) / 100)
        let model = try XCTUnwrap(f.poolFactory().createSinglePayoutConfirmationViewModel(viewModelState: state, priceData: nil))
        let de = Locale(identifier: "de_DE")
        XCTAssertTrue(model.amountString.value(for: de).contains("3,75"))
        XCTAssertTrue(try XCTUnwrap(model.amount).value(for: de).amountTitle.string.contains("3,75"))
    }
}
