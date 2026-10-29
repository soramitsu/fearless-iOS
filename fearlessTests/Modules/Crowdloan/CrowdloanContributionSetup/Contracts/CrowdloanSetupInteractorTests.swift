import XCTest
@testable import fearless

@MainActor
final class CrowdloanSetupInteractorTests: XCTestCase {
    func testFeeBuildsContributionBeforeApplyingOnchainBonusWithExactAtomicAmount() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        let bonus = CrowdloanSetupBonus()
        fixture.interactor.estimateFee(for: 1234, bonusService: bonus)
        XCTAssertTrue(bonus.amounts.isEmpty)
        let request = try XCTUnwrap(fixture.fee.requests.first)
        let builder = SelectConfirmBuilder()
        XCTAssertTrue(try request.builder(builder) === builder)
        XCTAssertEqual(builder.calls, ["contribute", "bonus"])
        XCTAssertEqual(bonus.amounts, [1234])
    }

    func testFeeWithoutBonusBuildsOnlyContributionAndBuilderFailurePropagates() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        fixture.interactor.estimateFee(for: 500, bonusService: nil)
        let request = try XCTUnwrap(fixture.fee.requests.first)
        let builder = SelectConfirmBuilder()
        XCTAssertTrue(try request.builder(builder) === builder)
        XCTAssertEqual(builder.calls, ["contribute"])
        builder.failure = fixture.data.failure
        XCTAssertThrowsError(try request.builder(builder)) { error in
            XCTAssertEqual(error as NSError, fixture.data.failure)
        }
    }

    func testBonusConstructionFailurePropagatesAndFreshRequestCanRecover() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        let bonus = CrowdloanSetupBonus()
        bonus.failure = fixture.data.failure
        fixture.interactor.estimateFee(for: 700, bonusService: bonus)
        let request = try XCTUnwrap(fixture.fee.requests.first)
        XCTAssertThrowsError(try request.builder(SelectConfirmBuilder())) { error in
            XCTAssertEqual(error as NSError, fixture.data.failure)
        }
        bonus.failure = nil
        fixture.interactor.estimateFee(for: 700, bonusService: bonus)
        let next = try XCTUnwrap(fixture.fee.requests.last)
        let builder = SelectConfirmBuilder()
        _ = try next.builder(builder)
        XCTAssertEqual(builder.calls, ["contribute", "bonus"])
    }

    func testCurrentFeeSuccessAndFailureReachPresenter() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        fixture.interactor.estimateFee(for: 1000, bonusService: nil)
        let id = try XCTUnwrap(fixture.fee.requests.last?.id)
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 123)), for: id)
        XCTAssertEqual(try XCTUnwrap(fixture.output.fees.last).get().fee, "123")
        fixture.interactor.didReceiveFee(result: .failure(fixture.data.failure), for: id)
        XCTAssertEqual(fixture.output.fees.count, 2)
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.fees.last).get()) { error in
            XCTAssertEqual(error as NSError, fixture.data.failure)
        }
    }

    func testFundsCallbackPreservesIdentityRaisedAndFailure() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        let fund = try fixture.data.fund(raised: 789)
        fixture.interactor.handleCrowdloanFunds(
            result: .success(fund.fundInfo),
            for: 2000,
            chainId: fixture.data.asset.chain.chainId
        )
        let value = try XCTUnwrap(fixture.output.funds.last).get()
        XCTAssertEqual(value.paraId, 2000)
        XCTAssertEqual(value.fundInfo.raised, 789)
        fixture.interactor.handleCrowdloanFunds(
            result: .failure(fixture.data.failure),
            for: 2000,
            chainId: fixture.data.asset.chain.chainId
        )
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.funds.last).get()) { error in
            XCTAssertEqual(error as NSError, fixture.data.failure)
        }
    }

    func testDisplayCatalogSelectsRequestedFundAndClearsWhenMissingOrDeleted() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        let url = try XCTUnwrap(URL(string: "https://example.invalid/catalog.json"))
        for catalog: CrowdloanDisplayInfoList? in [
            [fixture.data.display(paraId: "other"), fixture.data.display()],
            [fixture.data.display(paraId: "2001")], nil
        ] {
            fixture.interactor.handleCrowdloanDisplayInfo(
                result: .success(catalog),
                url: url,
                chainId: fixture.data.asset.chain.chainId
            )
        }
        XCTAssertEqual(fixture.output.display.count, 3)
        guard fixture.output.display.count == 3 else { return }
        XCTAssertEqual(try fixture.output.display[0].get()?.paraid, "2000")
        XCTAssertNil(try fixture.output.display[1].get())
        XCTAssertNil(try fixture.output.display[2].get())
        fixture.interactor.handleCrowdloanDisplayInfo(
            result: .failure(fixture.data.failure),
            url: url,
            chainId: fixture.data.asset.chain.chainId
        )
        XCTAssertThrowsError(try XCTUnwrap(fixture.output.display.last).get())
    }

    func testBlockAndBalanceCallbacksForwardValuesDeletionAndFailure() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        let chain = fixture.data.asset.chain.chainId
        fixture.interactor.handleBlockNumber(result: .success(123), chainId: chain)
        fixture.interactor.handleBlockNumber(result: .success(nil), chainId: chain)
        fixture.interactor.handleBlockNumber(result: .failure(fixture.data.failure), chainId: chain)
        XCTAssertEqual(fixture.output.blocks.count, 3)
        guard fixture.output.blocks.count == 3 else { return }
        XCTAssertEqual(try fixture.output.blocks[0].get(), 123)
        XCTAssertNil(try fixture.output.blocks[1].get())
        XCTAssertThrowsError(try fixture.output.blocks[2].get())
        fixture.interactor.handleAccountInfo(
            result: .success(AccountInfo(ethBalance: 500)),
            accountId: Data(),
            chainAsset: fixture.data.asset
        )
        fixture.interactor.handleAccountInfo(
            result: .success(nil),
            accountId: Data(),
            chainAsset: fixture.data.asset
        )
        fixture.interactor.handleAccountInfo(
            result: .failure(fixture.data.failure),
            accountId: Data(),
            chainAsset: fixture.data.asset
        )
        XCTAssertEqual(fixture.output.balances.count, 3)
        guard fixture.output.balances.count == 3 else { return }
        XCTAssertEqual(try fixture.output.balances[0].get()?.data.free, 500)
        XCTAssertNil(try fixture.output.balances[1].get())
        XCTAssertThrowsError(try fixture.output.balances[2].get())
    }
}

@MainActor
final class CrowdloanSetupInteractorOwnershipTests: XCTestCase {
    func testOlderAmountFeeCannotReplaceCurrentEstimate() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        fixture.interactor.estimateFee(for: 1000, bonusService: nil)
        let old = try XCTUnwrap(fixture.fee.requests.last?.id)
        fixture.interactor.estimateFee(for: 2000, bonusService: nil)
        let current = try XCTUnwrap(fixture.fee.requests.last?.id)
        XCTAssertNotEqual(old, current)
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)), for: current)
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)), for: old)
        XCTAssertEqual(fixture.output.fees.count, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.output.fees.last).get().fee, "200")
    }

    func testSameAmountWithDifferentBonusHasDistinctFeeOwnership() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        fixture.interactor.estimateFee(for: 1000, bonusService: nil)
        let old = try XCTUnwrap(fixture.fee.requests.last?.id)
        fixture.interactor.estimateFee(for: 1000, bonusService: CrowdloanSetupBonus())
        let current = try XCTUnwrap(fixture.fee.requests.last?.id)
        XCTAssertNotEqual(old, current, "Amount alone cannot identify a different extrinsic builder")
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 200)), for: current)
        fixture.interactor.didReceiveFee(result: .success(RuntimeDispatchInfo(feeValue: 100)), for: old)
        XCTAssertEqual(fixture.output.fees.count, 1)
        XCTAssertEqual(try XCTUnwrap(fixture.output.fees.last).get().fee, "200")
    }

    func testDeletedFundInvalidatesThePreviouslyPublishedFund() throws {
        let fixture = try CrowdloanSetupInteractorFixture()
        fixture.interactor.handleCrowdloanFunds(
            result: .success(try fixture.data.fund().fundInfo),
            for: 2000,
            chainId: fixture.data.asset.chain.chainId
        )
        XCTAssertEqual(fixture.output.funds.count, 1)
        fixture.interactor.handleCrowdloanFunds(
            result: .success(nil),
            for: 2000,
            chainId: fixture.data.asset.chain.chainId
        )
        XCTAssertEqual(fixture.output.funds.count, 2)
        XCTAssertThrowsError(
            try XCTUnwrap(fixture.output.funds.last).get(),
            "Deleted funds must not remain eligible"
        )
    }
}
