@testable import fearless
import SSFModels
import XCTest

final class DemeterFormattingTests: XCTestCase {
    override func tearDown() {
        ExactAssetPriceCache.shared.clear()
        super.tearDown()
    }

    func testKnownAssetKeepsSymbolAndPrecision() {
        let fixture = DemeterDisplayFixture()
        XCTAssertEqual(DemeterFormatting.symbol(for: DemeterDisplayFixture.poolId, in: fixture.chain), "POOL")
        XCTAssertEqual(DemeterFormatting.precision(for: DemeterDisplayFixture.poolId, in: fixture.chain), 2)
    }

    func testRuntimeCurrencyIdentityResolvesWhenCatalogIdDiffers() {
        let fixture = DemeterDisplayFixture(catalogIds: true)
        XCTAssertEqual(
            DemeterFormatting.asset(for: DemeterDisplayFixture.poolId, in: fixture.chain),
            fixture.poolAsset
        )
    }

    func testRuntimeCurrencyIdentityUsesItsAssetPrecision() {
        let fixture = DemeterDisplayFixture(catalogIds: true)
        XCTAssertEqual(
            DemeterFormatting.natural("12345", assetId: DemeterDisplayFixture.poolId, chain: fixture.chain),
            Decimal(string: "123.45")
        )
    }

    func testCanonicalCurrencyWinsOverUnrelatedCatalogIdCollision() {
        let fixture = DemeterDisplayFixture(catalogIds: true)
        fixture.chain.assets.insert(DemeterDisplayFixture.asset(
            id: DemeterDisplayFixture.poolId, currency: "0xunrelated", symbol: "WRONG", precision: 18
        ))
        XCTAssertEqual(DemeterFormatting.symbol(for: DemeterDisplayFixture.poolId, in: fixture.chain), "POOL")
    }

    func testLegacyAssetWithoutCurrencyIdStillUsesCatalogIdentity() {
        let fixture = DemeterDisplayFixture()
        fixture.chain
            .assets = [DemeterDisplayFixture.asset(id: "legacy", currency: nil, symbol: "OLD", precision: 6)]
        XCTAssertEqual(DemeterFormatting.symbol(for: "legacy", in: fixture.chain), "OLD")
        XCTAssertEqual(DemeterFormatting.precision(for: "legacy", in: fixture.chain), 6)
    }

    func testHexIdentityMatchingIsCaseInsensitive() {
        let fixture = DemeterDisplayFixture(catalogIds: true)
        XCTAssertEqual(
            DemeterFormatting.symbol(for: DemeterDisplayFixture.poolId.uppercased(), in: fixture.chain),
            "POOL"
        )
    }

    func testUnknownLongIdentityIsAbbreviatedAndUsesFallbackPrecision() {
        let fixture = DemeterDisplayFixture()
        let unknown = "0x1234567890abcdef"
        XCTAssertEqual(DemeterFormatting.symbol(for: unknown, in: fixture.chain), "0x1234…cdef")
        XCTAssertEqual(DemeterFormatting.precision(for: unknown, in: fixture.chain), 18)
    }

    func testUnknownShortIdentityIsNotTruncated() {
        let fixture = DemeterDisplayFixture()
        XCTAssertEqual(DemeterFormatting.symbol(for: "short", in: fixture.chain), "short")
    }

    func testLargeIntegerAmountDoesNotRoundThroughDouble() {
        let fixture = DemeterDisplayFixture()
        XCTAssertEqual(
            DemeterFormatting.naturalString(
                "123456789012345678901235",
                assetId: DemeterDisplayFixture.poolId,
                chain: fixture.chain
            ),
            "1234567890123456789012.35"
        )
    }

    func testMalformedAndNegativePlanksAreUnavailable() {
        let fixture = DemeterDisplayFixture()
        for raw in ["", "-1", "NaN", "1.2", "bad"] {
            XCTAssertNil(
                DemeterFormatting
                    .natural(raw, assetId: DemeterDisplayFixture.poolId, chain: fixture.chain)
            )
            XCTAssertEqual(
                DemeterFormatting
                    .naturalString(raw, assetId: DemeterDisplayFixture.poolId, chain: fixture.chain),
                raw
            )
        }
    }

    func testTVLUsesExactRuntimeAssetAmountAndPrice() {
        let fixture = DemeterDisplayFixture(catalogIds: true)
        XCTAssertEqual(
            DemeterFormatting.tvl(pool: fixture.pool(), wallet: fixture.wallet, chain: fixture.chain),
            200
        )
    }

    func testFarmAPRUsesFarmAllocationAndMultiplier() {
        let fixture = DemeterDisplayFixture()
        XCTAssertEqual(
            DemeterFormatting
                .apr(
                    pool: fixture.pool(),
                    token: fixture.reward(),
                    wallet: fixture.wallet,
                    chain: fixture.chain
                ),
            7884
        )
    }

    func testStakingAPRUsesStakingAllocationAndMultiplier() {
        let fixture = DemeterDisplayFixture()
        XCTAssertEqual(
            DemeterFormatting
                .apr(
                    pool: fixture.pool(farm: false),
                    token: fixture.reward(),
                    wallet: fixture.wallet,
                    chain: fixture.chain
                ),
            39420
        )
    }

    func testMissingRewardConfigurationDoesNotInventAPR() {
        let fixture = DemeterDisplayFixture()
        XCTAssertNil(
            DemeterFormatting
                .apr(pool: fixture.pool(), token: nil, wallet: fixture.wallet, chain: fixture.chain)
        )
    }

    func testZeroMultiplierOrLiquidityCannotDivideByZero() {
        let fixture = DemeterDisplayFixture()
        XCTAssertNil(DemeterFormatting.apr(
            pool: fixture.pool(),
            token: fixture.reward(farmsMultiplier: "0"),
            wallet: fixture.wallet,
            chain: fixture.chain
        ))
        XCTAssertNil(DemeterFormatting.apr(
            pool: fixture.pool(total: "0"),
            token: fixture.reward(),
            wallet: fixture.wallet,
            chain: fixture.chain
        ))
    }

    func testMalformedPoolMultiplierDoesNotInventAPR() {
        let fixture = DemeterDisplayFixture()
        XCTAssertNil(DemeterFormatting.apr(
            pool: fixture.pool(multiplier: "bad"),
            token: fixture.reward(),
            wallet: fixture.wallet,
            chain: fixture.chain
        ))
    }

    func testMissingCurrencyPriceDoesNotReuseAnotherCurrency() {
        let fixture = DemeterDisplayFixture()
        let euroWallet = fixture.wallet.replacingCurrency(.euro())
        XCTAssertNil(DemeterFormatting.tvl(pool: fixture.pool(), wallet: euroWallet, chain: fixture.chain))
        XCTAssertNil(DemeterFormatting.apr(
            pool: fixture.pool(),
            token: fixture.reward(),
            wallet: euroWallet,
            chain: fixture.chain
        ))
    }

    func testWalletCurrencyChangesBothPoolAndRewardValuation() {
        let fixture = DemeterDisplayFixture()
        fixture.prices(currency: "eur", pool: "4", reward: "5")
        let euroWallet = fixture.wallet.replacingCurrency(.euro())
        XCTAssertEqual(
            DemeterFormatting.tvl(pool: fixture.pool(), wallet: euroWallet, chain: fixture.chain),
            400
        )
        XCTAssertEqual(
            DemeterFormatting
                .apr(pool: fixture.pool(), token: fixture.reward(), wallet: euroWallet, chain: fixture.chain),
            6570
        )
    }
}
