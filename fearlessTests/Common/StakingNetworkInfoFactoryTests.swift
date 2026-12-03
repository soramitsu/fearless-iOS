import BigInt
import SSFModels
import XCTest
@testable import fearless

final class StakingNetworkInfoFactoryTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private let asset = SendPresenterFixture.chainAsset(chainId: "network", symbol: "TOK", precision: 2)
    private let wallet = AccountGenerator.generateMetaAccount()

    func testHeaderKeepsAddressNetworkAndFormattedBalance() {
        let model = NetworkInfoViewModelFactory().createMainViewModel(
            from: "Alice", chainAsset: asset, balance: 12.34, selectedMetaAccount: wallet
        )
        XCTAssertEqual(model.address, "Alice")
        XCTAssertEqual(model.chainName, "network")
        XCTAssertEqual(model.balanceViewModel?.value(for: locale), "12.340 TOK")
    }

    func testHeaderResourceUsesTheRequestedLocale() throws {
        let model = NetworkInfoViewModelFactory().createMainViewModel(
            from: "Alice", chainAsset: asset, balance: 12.34, selectedMetaAccount: wallet
        )
        let balance = try XCTUnwrap(model.balanceViewModel)
        XCTAssertTrue(balance.value(for: Locale(identifier: "de_DE")).contains("12,34"))
        XCTAssertTrue(balance.value(for: locale).contains("12.34"))
    }

    func testRelayNetworkFormatsAllIndependentFields() {
        let model = make()
        XCTAssertEqual(model.totalStake?.amount, "100.000 TOK")
        XCTAssertEqual(model.minimalStake?.amount, "2.300 TOK")
        XCTAssertEqual(model.activeNominators, "30")
        XCTAssertEqual(model.lockUpPeriod, "28 days")
    }

    func testAbsentPriceRemainsAbsentForTotalAndMinimum() {
        let model = make()
        XCTAssertNil(model.totalStake?.price)
        XCTAssertNil(model.minimalStake?.price)
    }

    func testMinimumBondWinsWhenHigherThanNetworkMinimum() {
        let model = make(minimum: 500)
        XCTAssertEqual(model.minimalStake?.amount, "5.000 TOK")
    }

    func testLowerMinimumBondDoesNotReduceSafeNetworkThreshold() {
        let model = make(minimum: 1)
        XCTAssertEqual(model.minimalStake?.amount, "2.300 TOK")
    }

    func testNetworkPricesUseSelectedWalletCurrency() {
        let model = make(price: price())
        XCTAssertEqual(model.totalStake?.price, "$200")
        XCTAssertEqual(model.minimalStake?.price, "$4.6")
    }

    func testSameAssetCacheCannotKeepPreviousWalletCurrency() {
        let factory = NetworkInfoViewModelFactory()
        _ = make(factory: factory, price: price())
        let next = wallet.replacingCurrency(.euro())
        let model = make(factory: factory, selectedWallet: next, price: price(currency: "eur"))
        XCTAssertEqual(model.totalStake?.price, "€200")
        XCTAssertEqual(model.minimalStake?.price, "€4.6")
    }

    @MainActor
    func testWalletCurrencyStillFollowsRequestedModelAfterAccountEvent() async {
        let factory = NetworkInfoViewModelFactory()
        _ = make(factory: factory, price: price())
        let delivered = expectation(description: "Currency change reached the main queue")
        let next = wallet.replacingCurrency(.euro())
        let observer = WalletCurrencyObserver(accountId: wallet.metaId, delivered: delivered)
        EventCenter.shared.add(observer: observer, dispatchIn: .main)
        defer { EventCenter.shared.remove(observer: observer) }
        EventCenter.shared.notify(with: MetaAccountModelChangedEvent(account: next))
        await fulfillment(of: [delivered], timeout: 3)

        XCTAssertEqual(make(factory: factory, price: price()).totalStake?.price, "$200")
    }

    func testAssetReplacementRefreshesPrecisionAndSymbol() {
        let factory = NetworkInfoViewModelFactory()
        _ = make(factory: factory)
        let next = SendPresenterFixture.chainAsset(chainId: "second", symbol: "NEW", precision: 4)
        let model = make(factory: factory, selectedAsset: next)
        XCTAssertEqual(model.totalStake?.amount, "1.000 NEW")
        XCTAssertEqual(model.minimalStake?.amount, "0.023 NEW")
    }

    func testTwoErasPerDayConvertsLockupToDays() {
        XCTAssertEqual(make(duration: 43200).lockUpPeriod, "14 days")
    }

    func testMissingAndNonfiniteEraDurationCannotInventLockup() {
        for duration in [0, -1, Double.nan, Double.infinity] {
            XCTAssertEqual(make(duration: duration).lockUpPeriod, "0 days")
        }
    }

    func testTinyEraDurationCannotOverflowNetworkFrequencyWidth() {
        for duration in [1e-6, 1e-12] {
            XCTAssertEqual(make(duration: duration).lockUpPeriod, "0 days")
        }
    }

    private func price(currency: String = "usd") -> PriceData {
        PriceData(currencyId: currency, priceId: "tok", price: "2", fiatDayChange: nil, coingeckoPriceId: nil)
    }

    private func make(
        factory: NetworkInfoViewModelFactory = NetworkInfoViewModelFactory(),
        selectedAsset: ChainAsset? = nil, selectedWallet: MetaAccountModel? = nil,
        minimum: BigUInt? = nil, price: PriceData? = nil, duration: TimeInterval = 86400
    ) -> NetworkStakingInfoViewModelProtocol {
        let network = NetworkStakingInfo.relaychain(
            baseInfo: BaseStakingInfo(lockUpPeriod: 28, minimalBalance: 100, minStakeAmongActiveNominators: 200),
            relaychainInfo: RelaychainStakingInfo(
                stakingDuration: StakingDuration(session: 14400, era: duration, unlocking: 2_419_200),
                totalStake: 10000, activeNominatorsCount: 30
            )
        )
        return factory.createNetworkStakingInfoViewModel(
            with: network, chainAsset: selectedAsset ?? asset, minNominatorBond: minimum,
            priceData: price, selectedMetaAccount: selectedWallet ?? wallet
        ).value(for: locale)
    }
}

private final class WalletCurrencyObserver: EventVisitorProtocol {
    let accountId: String
    let delivered: XCTestExpectation

    init(accountId: String, delivered: XCTestExpectation) {
        self.accountId = accountId
        self.delivered = delivered
    }

    func processMetaAccountChanged(event: MetaAccountModelChangedEvent) {
        if event.account.metaId == accountId { delivered.fulfill() }
    }
}
