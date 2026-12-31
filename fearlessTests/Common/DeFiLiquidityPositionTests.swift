import SSFModels
import SSFPools
import UIKit
import XCTest
@testable import fearless

final class DeFiLiquidityPositionTests: XCTestCase {
    private let english = Locale(identifier: "en_US")
    private let fixture = DeFiPositionFactoryFixture()

    private func position(
        base: Decimal = 12.5, target: Decimal = 25, share: Decimal = 0.75, chain: ChainModel? = nil
    ) throws -> DeFiLiquidityPosition {
        let row = try DeFiPositionRowFactory.liquidityPools(
            [fixture.pool(baseBalance: base, targetBalance: target, share: share)],
            chain: chain ?? fixture.chain
        ).first
        return try XCTUnwrap(row?.liquidity)
    }

    private func viewModel(_ position: DeFiLiquidityPosition, locale: Locale? = nil) -> DeFiLiquidityPositionViewModel {
        DeFiLiquidityPositionViewModel(
            position: position, currency: .defaultCurrency(), locale: locale ?? english
        )
    }

    private func decimal(_ value: String) throws -> Decimal { try XCTUnwrap(Decimal(string: value)) }

    func testAmountsAreShortAndNeverRoundedUp() throws {
        let cases = [
            ("0", "0"), ("0.0001", "0.0001"), ("0.00009999", "<0.0001"), ("1.23459999", "1.2345"),
            ("999.99999", "999.9999"), ("1234.5678", "1,234.56"), ("98765432.1", "98,765,432.1")
        ]
        for (value, expected) in cases {
            XCTAssertEqual(try DeFiAmountFormatting.amount(decimal(value), locale: english), expected, value)
        }
        XCTAssertEqual(
            try DeFiAmountFormatting.amount(decimal("1234.5"), locale: Locale(identifier: "de_DE")), "1.234,5"
        )
    }

    func testDetailedAmountKeepsEightDecimalsAndNeverReadsAsZero() throws {
        XCTAssertEqual(try DeFiAmountFormatting.detailedAmount(decimal("0.000123456789"), locale: english), "0.00012345")
        XCTAssertEqual(
            try DeFiAmountFormatting.detailedAmount(decimal("0.00000000000012"), locale: english), "<0.00000001"
        )
    }

    func testPercentAndFiatNameTheirSmallestStep() throws {
        XCTAssertEqual(try DeFiAmountFormatting.percent(decimal("0.75"), locale: english), "0.75%")
        XCTAssertEqual(try DeFiAmountFormatting.percent(decimal("0.0000004"), locale: english), "<0.01%")
        let currency = Currency.defaultCurrency()
        XCTAssertEqual(try DeFiAmountFormatting.fiat(decimal("0.004"), currency: currency, locale: english), "<$0.01")
        XCTAssertEqual(try DeFiAmountFormatting.fiat(decimal("19.999"), currency: currency, locale: english), "$19.99")
    }

    func testOrdinaryPositionShowsPairAmountsAndShare() throws {
        let model = try viewModel(position())
        XCTAssertEqual(model.title, "XOR / USD")
        XCTAssertEqual(model.kind, "Liquidity pool")
        XCTAssertEqual(model.amounts, "12.5 XOR + 25 USD")
        XCTAssertEqual(model.share, "0.75% of pool")
        XCTAssertNil(model.identity)
        XCTAssertNil(model.value, "a pool without both prices has no value to show")
    }

    /// The reported screen: 385,400 pool units left after a withdrawal printed as three 30-digit numbers.
    func testReportedDustPositionReadsAsOneShortLine() throws {
        let dust = try position(
            base: decimal("0.0000000000001228152914"),
            target: decimal("0.000000000001209365271"),
            share: decimal("0.0000000000003958169")
        )
        let model = viewModel(dust)
        XCTAssertTrue(dust.isDust)
        XCTAssertEqual(model.amounts, "Less than 0.0001 of each token")
        XCTAssertEqual(model.share, "<0.01% of pool")
        XCTAssertFalse(model.accessibilityLabel.contains("0x"))
        XCTAssertLessThan(model.accessibilityLabel.count, 90)
    }

    func testOneVisibleAmountIsNotDust() throws {
        let position = try position(base: decimal("0.00000001"), target: 3)
        XCTAssertFalse(position.isDust)
        XCTAssertEqual(viewModel(position).amounts, "<0.0001 XOR + 3 USD")
    }

    func testValueNeedsBothPrices() throws {
        let base = "earn-base-\(UUID().uuidString)", target = "earn-target-\(UUID().uuidString)"
        let chain = CovDFixtures.soraChain(chainId: PolkamarktConstants.soraChainId, assets: [
            CovDFixtures.asset(id: "xor", symbol: "XOR", currencyId: fixture.baseId, priceId: base, isUtility: true),
            CovDFixtures.asset(id: "usd", symbol: "USD", currencyId: fixture.targetId, priceId: target)
        ])
        let position = try position(chain: chain)
        ExactAssetPriceCache.shared.upsert([CovDFixtures.price("4", priceId: base)])
        XCTAssertNil(viewModel(position).value)
        ExactAssetPriceCache.shared.upsert([CovDFixtures.price("1", priceId: target)])
        XCTAssertEqual(viewModel(position).value, "$75.00")
    }

    func testTokenIdAppearsOnlyWhenTheSymbolIsShared() throws {
        let fixture = DeFiPositionFactoryFixture()
        let other = "0x0200990000000000000000000000000000000000000000000000000000000000"
        fixture.chain.assets.insert(fixture.asset("copy", currency: other, symbol: "USD", precision: 3))
        let model = try viewModel(position(chain: fixture.chain))
        XCTAssertEqual(model.identity, "Token ID 0x02000400…000000")
    }

    func testDustIsListedAfterRealPositions() async throws {
        let dust = try DeFiPositionRowFactory.liquidityPools(
            [fixture.pool(baseBalance: decimal("0.000001"), targetBalance: 0, share: 0)], chain: fixture.chain
        )
        let real = DeFiSourceProbe.row("z", title: "Zeta", feature: .liquidityPools)
        let snapshot = await DeFiPositionsAggregator(
            sources: [DeFiSourceProbe(responses: [.success(dust + [real])])], explicitlyUnavailableRows: []
        ).load()
        XCTAssertEqual(snapshot.rows, [real] + dust)
    }

    func testPositionsOfOneKindStayTogether() async {
        let rows = [
            DeFiSourceProbe.row("market", title: "A market", feature: .polkamarkt),
            DeFiSourceProbe.row("pool 2", title: "XOR / VAL", feature: .liquidityPools),
            DeFiSourceProbe.row("stake", title: "Staking", feature: .staking),
            DeFiSourceProbe.row("pool 1", title: "KUSD / HMX", feature: .liquidityPools)
        ]
        let snapshot = await DeFiPositionsAggregator(
            sources: [DeFiSourceProbe(responses: [.success(rows)])], explicitlyUnavailableRows: []
        ).load()
        XCTAssertEqual(snapshot.rows.map(\.id), ["stake", "pool 1", "pool 2", "market"])
    }

    func testMarketRowShowsTheQuestionWithoutTheRulesAfterIt() {
        func title(_ question: String) -> String? {
            DeFiPositionRowFactory.polkamarkt([PolkamarktPosition(
                id: "1", marketId: "1", outcome: "Yes", shares: "1", netCollateralPaid: "1", status: "Open", question: question
            )]).first?.title
        }
        XCTAssertEqual(title("Above $80,000? YES if the candle closes above it; otherwise NO."), "Above $80,000?")
        XCTAssertEqual(title("No question mark"), "No question mark")
    }

    @MainActor
    func testCellShowsEveryPartAndStacksAtAccessibilitySizes() throws {
        let cell = DeFiLiquidityPositionCell(style: .default, reuseIdentifier: nil)
        try cell.bind(viewModel: viewModel(position()))
        XCTAssertEqual(cell.titleLabel.text, "XOR / USD")
        XCTAssertEqual(cell.amountsLabel.text, "12.5 XOR + 25 USD")
        XCTAssertEqual(cell.shareLabel.text, "0.75% of pool")
        XCTAssertTrue(cell.valueLabel.isHidden)
        XCTAssertTrue(cell.identityLabel.isHidden)
        for icon in [cell.pairIconsView.firstTokenIconView, cell.pairIconsView.secondTokenIconView] {
            XCTAssertNotNil(icon.image, "a token without an icon shows its first letter")
        }
        XCTAssertEqual(cell.accessibilityLabel, "XOR / USD, Liquidity pool, 12.5 XOR + 25 USD, 0.75% of pool")

        let width = CGSize(width: 361, height: UIView.layoutFittingCompressedSize.height)
        let height = cell.systemLayoutSizeFitting(
            width, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel
        ).height
        XCTAssertLessThan(height, 130, "the reported row was over 300 points tall")
    }

    @MainActor
    func testTappingAPoolOpensThatPool() throws {
        let chain = CovDFixtures.soraChain()
        let pool = AccountPool(
            poolId: "pool", accountId: "0xaccount", chainId: chain.chainId,
            baseAssetId: CovDFixtures.xorAssetId, targetAssetId: CovDFixtures.valAssetId,
            baseAssetPooled: 1, targetAssetPooled: 2, accountPoolShare: 0.5
        )
        let rows = try DeFiPositionRowFactory.liquidityPools([pool], chain: chain)
        let controller = DeFiHubViewController(
            wallet: CovDFixtures.wallet(),
            positionsAggregator: DeFiPositionsAggregator(
                sources: [DeFiSourceProbe(responses: [.success(rows)])], explicitlyUnavailableRows: []
            )
        )
        let navigation = UINavigationController(rootViewController: controller)
        let window = try CovDFixtures.host(navigation)
        defer { CovDFixtures.tearDown(window) }
        let table = try XCTUnwrap(CovDFixtures.findTableView(in: controller.view))
        let path = IndexPath(row: 0, section: 0)
        XCTAssertTrue(CovDFixtures.spin {
            controller.tableView(table, cellForRowAt: path) is DeFiLiquidityPositionCell
        })
        controller.tableView(table, didSelectRowAt: path)
        XCTAssertTrue(CovDFixtures.spin { navigation.topViewController is LiquidityPoolDetailsViewController })
    }
}

final class LiquidityFeeRetryTests: XCTestCase {
    private let normalDelay = LiquidityFeeRetry.delay

    override func setUp() { super.setUp(); LiquidityFeeRetry.delay = 0.05 }
    override func tearDown() { LiquidityFeeRetry.delay = normalDelay; super.tearDown() }

    func testRemovingAsksForTheFeeAgainAfterAFailure() throws {
        let fixture = try LiquidityRemoveFixture(); fixture.ready()
        fixture.presenter.selectFromAmountPercentage(0.5)
        try check({ fixture.interactor.fees.count }, fail: { fixture.presenter.didReceiveFeeError(CommonError.internal) },
                  succeed: { fixture.presenter.didReceiveFee(100) })
        XCTAssertEqual(fixture.interactor.fees.last?.baseAssetAmount, 5)
    }

    func testSupplyingAsksForTheFeeAgainAfterAFailure() throws {
        let fixture = try LiquiditySupplyFixture(); fixture.readyForPreview()
        try check({ fixture.interactor.fees.count }, fail: { fixture.presenter.didReceiveFeeError(CommonError.internal) },
                  succeed: { fixture.presenter.didReceiveFee(100) })
    }

    func testConfirmingAsksForTheFeeAgainAfterAFailure() throws {
        let fixture = try SupplyConfirmFixture()
        try check({ fixture.interactor.fees.count }, fail: { fixture.presenter.didReceiveFeeError(CommonError.internal) },
                  succeed: { fixture.presenter.didReceiveFee(100) })
    }

    func testTemporaryFeeFailuresStayInTheFeeRowUntilRecovery() throws {
        let removal = try LiquidityRemoveFixture()
        removal.ready()
        removal.presenter.updateFromAmount(2)
        let supply = try LiquiditySupplyFixture()
        supply.readyForPreview()
        let confirmation = try SupplyConfirmFixture()
        let secret = "wss://private.invalid/?key=hidden"
        let failure = NSError(domain: "node", code: 10, userInfo: [NSLocalizedDescriptionKey: secret])
        for _ in 0 ..< 2 {
            removal.presenter.didReceiveFeeError(failure)
            supply.presenter.didReceiveFeeError(ReviewedPolkaswapPoolSubmissionError.feeUnavailable)
            confirmation.presenter.didReceiveFeeError(ReviewedPolkaswapPoolSubmissionError.feeUnavailable)
        }
        wait(0.1)
        XCTAssertEqual(removal.view.fees.last??.amount, "SORA-FEE")
        XCTAssertEqual(supply.view.fees.last??.amount, "SORA-FEE")
        XCTAssertEqual(confirmation.view.fees.last??.amount, "SORA-FEE")
        XCTAssertTrue(removal.router.alerts.isEmpty)
        XCTAssertTrue(supply.router.alerts.isEmpty)
        XCTAssertTrue(confirmation.router.alerts.isEmpty)
        removal.presenter.didTapFeeInfo()
        supply.presenter.didTapFeeInfo()
        confirmation.presenter.didTapFeeInfo()
        for alerts in [removal.router.alerts, supply.router.alerts, confirmation.router.alerts] {
            let message = try XCTUnwrap(alerts.first?.message)
            XCTAssertTrue(message.hasSuffix("SORA-FEE"))
            XCTAssertFalse(message.contains("hidden"))
        }
        supply.presenter.didReceiveFeeError(ReviewedPolkaswapPoolSubmissionError.balanceUnavailable)
        supply.presenter.didTapFeeInfo()
        XCTAssertTrue(supply.router.alerts.last?.message?.hasSuffix("SORA-BALANCE-READ") == true)
        confirmation.presenter.didReceiveFee(100)
        confirmation.presenter.didTapFeeInfo()
        XCTAssertFalse(try XCTUnwrap(confirmation.router.alerts.last?.message).contains("SORA-FEE"))
        XCTAssertTrue(supply.router.previews.isEmpty)
        XCTAssertTrue(removal.router.previews.isEmpty)
    }

    func testNothingLoadsUntilAnAmountIsEntered() throws {
        let removal = try LiquidityRemoveFixture(); removal.ready()
        let supply = try LiquiditySupplyFixture(); supply.ready()
        removal.presenter.handleViewAppeared(); supply.presenter.handleViewAppeared()
        wait(0.1)
        XCTAssertTrue(removal.interactor.fees.isEmpty)
        XCTAssertTrue(supply.interactor.fees.isEmpty)
        XCTAssertEqual(removal.view.loading.last, false)
        XCTAssertEqual(supply.view.loading.last, false)
        XCTAssertEqual(removal.view.fees.last??.amount, "—")
        XCTAssertEqual(supply.view.fees.last??.amount, "—")

        removal.presenter.updateFromAmount(2); supply.presenter.updateFromAmount(2)
        wait(0.1)
        XCTAssertEqual(removal.view.loading.last, true)
        XCTAssertEqual(supply.view.loading.last, true)
        XCTAssertEqual(removal.interactor.fees.count, 1)
        XCTAssertEqual(supply.interactor.fees.count, 1)
    }

    func testAFailureThatAskingAgainCannotFixIsExplained() throws {
        let removal = try LiquidityRemoveFixture(); removal.ready(); removal.presenter.updateFromAmount(2)
        let supply = try LiquiditySupplyFixture(); supply.readyForPreview()
        let requests = (removal.interactor.fees.count, supply.interactor.fees.count)
        removal.presenter.didReceiveFeeError(ReviewedPolkaswapPoolSubmissionError.signerUnavailable)
        supply.presenter.didReceiveFeeError(ReviewedPolkaswapPoolSubmissionError.signerUnavailable)
        wait(0.3)
        XCTAssertEqual(removal.interactor.fees.count, requests.0)
        XCTAssertEqual(supply.interactor.fees.count, requests.1)
        XCTAssertEqual(removal.view.loading.last, false)
        XCTAssertEqual(supply.view.loading.last, false)
        removal.presenter.didTapPreviewButton(); supply.presenter.didTapPreviewButton()
        let reason = ReviewedPolkaswapPoolSubmissionError.signerUnavailable.message(for: Locale(identifier: "en"))
        XCTAssertTrue(reason.hasSuffix("SORA-SIGNER"))
        XCTAssertEqual(removal.router.alerts.map(\.message), [reason])
        XCTAssertEqual(supply.router.alerts.map(\.message), [reason])
        XCTAssertTrue(removal.router.previews.isEmpty)
        XCTAssertTrue(supply.router.previews.isEmpty)
    }

    func testRemovingMoreThanThePositionHoldsStopsLoadingAndCannotContinue() throws {
        let fixture = try LiquidityRemoveFixture(); fixture.ready()
        fixture.presenter.updateFromAmount(50)
        fixture.presenter.didReceiveFeeError(ReviewedPolkaswapPoolSubmissionError.insufficientPosition)
        wait(0.1)
        XCTAssertEqual(fixture.view.loading.last, false)
        fixture.presenter.didTapPreviewButton()
        XCTAssertTrue(fixture.router.previews.isEmpty)
    }

    /// A screen that outlived its closing would keep asking the node for its fee every few seconds.
    func testClosedLiquidityScreensLeaveMemory() throws {
        let chain = CovDLiquidityFixtures.chain(chainId: PolkamarktConstants.soraChainId)
        let wallet = CovDFixtures.wallet(), pair = CovDLiquidityFixtures.pair(chain)
        let removal = try CovDPoolHarness().removal
        let input = LiquidityPoolSupplyConfirmInputData(
            baseAssetAmount: 1, targetAssetAmount: 2, slippageTolerance: 0.5, availablePools: [pair]
        )
        let modules: [(String, () -> (UIViewController, AnyObject)?)] = [
            ("add", { LiquidityPoolSupplyAssembly.configureModule(
                chain: chain, wallet: wallet, liquidityPair: pair, availablePairs: [pair], didSubmitTransactionClosure: { _ in }
            ).map { ($0.view.controller, $0.input as AnyObject) } }),
            ("confirm adding", { LiquidityPoolSupplyConfirmAssembly.configureModule(
                chain: chain, wallet: wallet, liquidityPair: pair, inputData: input, didSubmitTransactionClosure: { _ in }
            ).map { ($0.view.controller, $0.input as AnyObject) } }),
            ("remove", { LiquidityPoolRemoveLiquidityAssembly.configureModule(
                wallet: wallet, chain: chain, liquidityPair: pair, didSubmitTransactionClosure: { _ in }
            ).map { ($0.view.controller, $0.input as AnyObject) } }),
            ("confirm removing", { LiquidityPoolRemoveLiquidityConfirmAssembly.configureModule(
                wallet: wallet, chain: chain, liquidityPair: pair, removeInfo: removal, didSubmitTransactionClosure: { _ in }
            ).map { ($0.view.controller, $0.input as AnyObject) } })
        ]
        let navigation = UINavigationController(rootViewController: UIViewController())
        let window = try CovDFixtures.host(navigation)
        defer { CovDFixtures.tearDown(window) }
        for (name, make) in modules {
            weak var screen: UIViewController?
            weak var presenter: AnyObject?
            try autoreleasepool {
                let module = try XCTUnwrap(make(), name)
                (screen, presenter) = module
                navigation.pushViewController(module.0, animated: true)
                wait(1)
                XCTAssertTrue(navigation.topViewController === module.0)
                navigation.popViewController(animated: true)
                wait(1)
            }
            XCTAssertTrue(CovDFixtures.spin(timeout: 8) { screen == nil }, "the \(name) screen is still in memory")
            XCTAssertTrue(CovDFixtures.spin(timeout: 8) { presenter == nil }, "the \(name) presenter is still in memory")
        }
    }

    private func check(_ requests: () -> Int, fail: () -> Void, succeed: () -> Void) throws {
        let before = requests()
        fail()
        XCTAssertEqual(requests(), before)
        wait(0.3)
        XCTAssertEqual(requests(), before + 1)
        // A fee that arrives in the meantime ends the retries, so none can disturb a confirmation.
        fail(); succeed()
        wait(0.3)
        XCTAssertEqual(requests(), before + 1)
    }

    private func wait(_ seconds: TimeInterval) {
        let done = expectation(description: "delay")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: 10)
    }
}
