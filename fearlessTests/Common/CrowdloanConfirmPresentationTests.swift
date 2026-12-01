import BigInt
import XCTest
@testable import fearless

@MainActor
final class CrowdloanConfirmPresentationTests: XCTestCase {
    func testSetupRequestsExactFeeAmountAndPublishesUnknownFields() throws {
        let fixture = try CrowdloanConfirmFixture()
        fixture.presenter.setup()
        XCTAssertEqual(fixture.interactor.setups, 1)
        XCTAssertEqual(fixture.interactor.fees, [1234])
        XCTAssertTrue(fixture.view.assets.isEmpty)
        XCTAssertEqual(fixture.view.fees.count, 1)
        XCTAssertNil(try XCTUnwrap(fixture.view.fees.first))
        XCTAssertEqual(fixture.view.rewards.count, 1)
        XCTAssertNil(try XCTUnwrap(fixture.view.rewards.first))
        XCTAssertNil(try XCTUnwrap(fixture.view.bonuses.first))
    }

    func testBalanceRequiresMinimumBalanceThenFormatsAtomicBalance() throws {
        let fixture = try CrowdloanConfirmFixture()
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 9876)))
        XCTAssertTrue(fixture.view.assets.isEmpty)
        fixture.presenter.didReceiveMinimumBalance(result: .success(10))
        let model = try XCTUnwrap(fixture.view.assets.last)
        XCTAssertEqual(model.symbol, "DOT")
        XCTAssertTrue(model.balance?.contains("98.76") == true)
        fixture.presenter.didReceiveAccountInfo(result: .success(nil))
        XCTAssertTrue(fixture.view.assets.last?.balance?.contains("0") == true)
    }

    func testFeeUsesAssetPrecisionAndFailurePreservesLastSuccessfulDisplay() throws {
        let fixture = try CrowdloanConfirmFixture()
        fixture.presenter.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)))
        let fee = try XCTUnwrap(fixture.view.fees.last.flatMap { $0 })
        XCTAssertTrue(fee.amount.contains("1.23"), fee.amount)
        fixture.presenter.didReceiveFee(result: .failure(URLError(.timedOut)))
        XCTAssertEqual(fixture.view.fees.count, 1)
        XCTAssertEqual(fixture.view.fees.last.flatMap { $0 }?.amount, fee.amount)
    }

    func testConfirmationWaitsForAllMetadataThenShowsSenderAmountAndLease() throws {
        let fixture = try CrowdloanConfirmFixture()
        fixture.presenter.didReceiveDisplayAddress(result: .success(try fixture.address()))
        fixture.presenter.didReceiveCrowdloan(result: .success(try fixture.fund()))
        fixture.presenter.didReceiveBlockNumber(result: .success(100))
        fixture.presenter.didReceiveBlockDuration(result: .success(6000))
        fixture.presenter.didReceiveLeasingPeriod(result: .success(100))
        XCTAssertTrue(fixture.view.crowdloans.isEmpty)
        fixture.presenter.didReceiveLeasingOffset(result: .success(0))
        let model = try XCTUnwrap(fixture.view.crowdloans.last)
        XCTAssertEqual(model.senderName, "Alice")
        XCTAssertTrue(model.inputAmount.contains("12.34"), model.inputAmount)
        XCTAssertFalse(model.leasingPeriod.isEmpty)
        XCTAssertFalse(model.leasingCompletionDate.isEmpty)
    }

    func testMetadataBeforeAddressStillDeliversLatestSenderAndAnonymousFallback() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        fixture.presenter.didReceiveDisplayAddress(result: .success(try fixture.address(name: "")))
        XCTAssertEqual(fixture.view.crowdloans.last?.senderName, try fixture.address().address)
        fixture.presenter.didReceiveDisplayAddress(result: .success(try fixture.address(name: "New name")))
        XCTAssertEqual(fixture.view.crowdloans.last?.senderName, "New name")
    }

    func testRewardsAndBonusUseRateAndClearWithRemovedDisplayInfo() throws {
        let fixture = try CrowdloanConfirmFixture(amount: 10, bonus: Decimal(string: "0.1"))
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display(rate: 2)))
        let reward = try XCTUnwrap(fixture.view.rewards.last.flatMap { $0 })
        let bonus = try XCTUnwrap(fixture.view.bonuses.last.flatMap { $0 })
        XCTAssertTrue(reward.contains("20"), reward)
        XCTAssertTrue(reward.contains("PRJ"), reward)
        XCTAssertTrue(bonus.contains("2"), bonus)
        XCTAssertTrue(bonus.contains("PRJ"), bonus)
        fixture.presenter.didReceiveDisplayInfo(result: .success(nil))
        XCTAssertNil(try XCTUnwrap(fixture.view.rewards.last))
        XCTAssertNil(try XCTUnwrap(fixture.view.bonuses.last))
    }

    func testMissingRewardRateOrBonusDoesNotInventAnEstimate() throws {
        let fixture = try CrowdloanConfirmFixture()
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display(rate: nil)))
        XCTAssertNil(try XCTUnwrap(fixture.view.rewards.last))
        XCTAssertNil(try XCTUnwrap(fixture.view.bonuses.last))
        fixture.presenter.didReceiveDisplayInfo(result: .success(fixture.display(rate: 2)))
        XCTAssertNotNil(try XCTUnwrap(fixture.view.rewards.last))
        XCTAssertNil(try XCTUnwrap(fixture.view.bonuses.last))
    }

    func testAccountOptionsRequireAddressAndPreserveExactNetworkIdentity() throws {
        let fixture = try CrowdloanConfirmFixture()
        fixture.presenter.presentAccountOptions()
        XCTAssertTrue(fixture.router.accounts.isEmpty)
        fixture.presenter.didReceiveDisplayAddress(result: .success(try fixture.address()))
        fixture.presenter.presentAccountOptions()
        XCTAssertEqual(fixture.router.accounts.map(\.address), [try fixture.address().address])
        XCTAssertEqual(fixture.router.accounts.map(\.chain), [fixture.asset.chain.chainId])
    }

    func testFailedMetadataUpdatesDoNotEraseLastConfirmationOrPublishFalseValues() throws {
        let fixture = try CrowdloanConfirmFixture(); try fixture.ready()
        let crowdloanCount = fixture.view.crowdloans.count
        let assetCount = fixture.view.assets.count
        let rewardCount = fixture.view.rewards.count
        let error = URLError(.timedOut)
        fixture.presenter.didReceiveDisplayAddress(result: .failure(error))
        fixture.presenter.didReceiveCrowdloan(result: .failure(error))
        fixture.presenter.didReceiveDisplayInfo(result: .failure(error))
        fixture.presenter.didReceiveAccountInfo(result: .failure(error))
        fixture.presenter.didReceiveBlockNumber(result: .failure(error))
        fixture.presenter.didReceiveBlockDuration(result: .failure(error))
        fixture.presenter.didReceiveLeasingPeriod(result: .failure(error))
        fixture.presenter.didReceiveLeasingOffset(result: .failure(error))
        fixture.presenter.didReceiveMinimumBalance(result: .failure(error))
        fixture.presenter.didReceiveMinimumContribution(result: .failure(error))
        XCTAssertEqual(fixture.view.crowdloans.count, crowdloanCount)
        XCTAssertEqual(fixture.view.assets.count, assetCount)
        XCTAssertEqual(fixture.view.rewards.count, rewardCount)
        XCTAssertEqual(fixture.view.crowdloans.last?.senderName, "Alice")
    }
}
