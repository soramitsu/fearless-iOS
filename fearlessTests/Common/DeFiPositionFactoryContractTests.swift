import XCTest
@testable import fearless

final class DeFiPositionFactoryContractTests: XCTestCase {
    func testLiquidityBalancesUseNaturalAmountsAndCanonicalAssetKeys() throws {
        let fixture = DeFiPositionFactoryFixture()
        let row = try XCTUnwrap(
            DeFiPositionRowFactory.liquidityPools([fixture.pool()], chain: fixture.chain)
                .first
        )
        XCTAssertEqual(row.title, "XOR / USD liquidity")
        XCTAssertTrue(row.subtitle.contains("Pooled 1.25 XOR · 3.5 USD · 0.75% share"))
        XCTAssertEqual(row.assetKeys.map(\.assetId), [fixture.baseId, fixture.targetId])
        XCTAssertFalse(row.id.contains("base-row")); XCTAssertTrue(row.subtitle.contains("…"))
    }

    func testLiquidityIdentityComparisonAcceptsHexCaseVariants() throws {
        let fixture = DeFiPositionFactoryFixture()
        let rows = try DeFiPositionRowFactory.liquidityPools([
            fixture.pool(
                chainId: fixture.chain.chainId.uppercased(),
                base: fixture.baseId.uppercased(),
                target: fixture.targetId.uppercased()
            )
        ], chain: fixture.chain)
        XCTAssertEqual(rows.count, 1)
    }

    func testForeignChainPositionIsRejected() {
        let fixture = DeFiPositionFactoryFixture()
        XCTAssertThrowsError(
            try DeFiPositionRowFactory
                .liquidityPools([fixture.pool(chainId: "foreign")], chain: fixture.chain)
        ) {
            XCTAssertEqual($0 as? SoraLiquidityPoolPositionError, .identityMismatch(poolId: "pool"))
        }
    }

    func testSameAssetPairIsRejected() {
        let fixture = DeFiPositionFactoryFixture()
        XCTAssertThrowsError(
            try DeFiPositionRowFactory
                .liquidityPools([fixture.pool(target: fixture.baseId)], chain: fixture.chain)
        ) {
            XCTAssertEqual($0 as? SoraLiquidityPoolPositionError, .identityMismatch(poolId: "pool"))
        }
    }

    func testMissingAssetIsRejectedWithoutSymbolFallback() {
        let fixture = DeFiPositionFactoryFixture()
        XCTAssertThrowsError(
            try DeFiPositionRowFactory
                .liquidityPools([fixture.pool(target: "USD")], chain: fixture.chain)
        ) {
            XCTAssertEqual($0 as? SoraLiquidityPoolPositionError, .assetUnavailable(assetId: "USD"))
        }
    }

    func testAmbiguousCanonicalAssetIsRejected() {
        let fixture = DeFiPositionFactoryFixture()
        fixture.chain.assets
            .insert(fixture.asset("duplicate", currency: fixture.baseId, symbol: "OTHER", precision: 5))
        XCTAssertThrowsError(
            try DeFiPositionRowFactory
                .liquidityPools([fixture.pool()], chain: fixture.chain)
        ) {
            XCTAssertEqual($0 as? SoraLiquidityPoolPositionError, .assetUnavailable(assetId: fixture.baseId))
        }
    }

    func testEachMissingBalanceIsUnavailable() {
        let fixture = DeFiPositionFactoryFixture()
        for pool in [
            fixture.pool(baseBalance: nil),
            fixture.pool(targetBalance: nil),
            fixture.pool(share: nil)
        ] {
            XCTAssertThrowsError(try DeFiPositionRowFactory.liquidityPools([pool], chain: fixture.chain)) {
                XCTAssertEqual($0 as? SoraLiquidityPoolPositionError, .balanceUnavailable(poolId: "pool"))
            }
        }
    }

    func testEachNegativeBalanceIsUnavailable() {
        let fixture = DeFiPositionFactoryFixture()
        for pool in [fixture.pool(baseBalance: -1), fixture.pool(targetBalance: -1),
                     fixture.pool(share: -1)] {
            XCTAssertThrowsError(try DeFiPositionRowFactory.liquidityPools([pool], chain: fixture.chain)) {
                XCTAssertEqual($0 as? SoraLiquidityPoolPositionError, .balanceUnavailable(poolId: "pool"))
            }
        }
    }

    func testEachPositiveComponentKeepsThePosition() throws {
        let fixture = DeFiPositionFactoryFixture()
        for pool in [fixture.pool(baseBalance: 1, targetBalance: 0, share: 0),
                     fixture.pool(baseBalance: 0, targetBalance: 1, share: 0),
                     fixture.pool(baseBalance: 0, targetBalance: 0, share: 1)] {
            XCTAssertEqual(try DeFiPositionRowFactory.liquidityPools([pool], chain: fixture.chain).count, 1)
        }
    }

    func testZeroLiquidityIsOmitted() throws {
        let fixture = DeFiPositionFactoryFixture()
        XCTAssertTrue(try DeFiPositionRowFactory.liquidityPools([
            fixture.pool(baseBalance: 0, targetBalance: 0, share: 0)
        ], chain: fixture.chain).isEmpty)
    }

    func testPoolAndOwnerSeparatorsCannotCollideInRowIdentity() throws {
        let fixture = DeFiPositionFactoryFixture()
        let rows = try DeFiPositionRowFactory.liquidityPools([
            fixture.pool(id: "a|b", owner: "c"), fixture.pool(id: "a", owner: "b|c")
        ], chain: fixture.chain)
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
    }

    func testDemeterUsesSeparateTokenPrecisionsForDepositAndReward() {
        let fixture = DeFiPositionFactoryFixture()
        let rows = DeFiPositionRowFactory.demeter([fixture.demeter()], chain: fixture.chain)
        XCTAssertEqual(rows.first?.title, "Farm XOR")
        XCTAssertEqual(rows.first?.subtitle, "Deposited 1.25 · Rewards 3.5 USD")
    }

    func testDemeterStakingHasDifferentIdentityAndAction() {
        let fixture = DeFiPositionFactoryFixture()
        let rows = DeFiPositionRowFactory.demeter(
            [fixture.demeter(), fixture.demeter(farm: false)],
            chain: fixture.chain
        )
        XCTAssertEqual(rows.map(\.title), ["Farm XOR", "Stake XOR"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 2)
    }

    func testDemeterRewardOnlyPositionRemainsVisible() {
        let fixture = DeFiPositionFactoryFixture()
        let rows = DeFiPositionRowFactory.demeter(
            [fixture.demeter(pooled: "0", rewards: "1")],
            chain: fixture.chain
        )
        XCTAssertEqual(rows.count, 1)
    }

    func testDemeterInactiveAndMalformedValuesAreOmitted() {
        let fixture = DeFiPositionFactoryFixture()
        XCTAssertTrue(DeFiPositionRowFactory.demeter([
            fixture.demeter(pooled: "0", rewards: "0"), fixture.demeter(pooled: "bad", rewards: "-1")
        ], chain: fixture.chain).isEmpty)
    }

    func testMarketPositionPreservesOutcomeAndNaturalShares() throws {
        let fixture = DeFiPositionFactoryFixture()
        let row = try XCTUnwrap(DeFiPositionRowFactory.polkamarkt([fixture.market()]).first)
        XCTAssertEqual(row.id, "polkamarkt:position"); XCTAssertEqual(row.title, "Market #42 · YES")
        XCTAssertEqual(row.subtitle, "1 shares · open"); XCTAssertEqual(row.feature, .polkamarkt)
    }

    func testPaidCollateralKeepsZeroShareMarketPositionVisible() throws {
        let fixture = DeFiPositionFactoryFixture()
        XCTAssertEqual(
            try DeFiPositionRowFactory.polkamarkt([fixture.market(shares: "0", paid: "1")]).count,
            1
        )
    }

    func testZeroOrMalformedMarketValuesDoNotCreatePositivePosition() throws {
        let fixture = DeFiPositionFactoryFixture()
        for value in ["0", "bad", "-1"] {
            XCTAssertTrue(
                try DeFiPositionRowFactory.polkamarkt([fixture.market(shares: value, paid: value)])
                    .isEmpty
            )
        }
    }

    func testStakingSummaryIncludesAllPositiveStatesAndExactDecimals() {
        let fixture = DeFiPositionFactoryFixture()
        let rows = DeFiPositionRowFactory.staking(
            StakingLocks(staked: 1.25, unstaking: 2, redeemable: 3, claimable: 0.5),
            chainAsset: fixture.chainAsset,
            feature: .staking
        )
        XCTAssertEqual(rows.first?.title, "SORA staking")
        XCTAssertEqual(
            rows.first?.subtitle,
            "1.25 XOR staked · 2 XOR unstaking · 3 XOR redeemable · 0.5 XOR claimable"
        )
    }

    func testNominationPoolSummaryAndIdentityDifferFromNativeStaking() {
        let fixture = DeFiPositionFactoryFixture(); let locks = StakingLocks(
            staked: 1,
            unstaking: 0,
            redeemable: 0,
            claimable: nil
        )
        let pools = DeFiPositionRowFactory.staking(
            locks,
            chainAsset: fixture.chainAsset,
            feature: .nominationPools
        )
        let native = DeFiPositionRowFactory.staking(locks, chainAsset: fixture.chainAsset, feature: .staking)
        XCTAssertEqual(pools.first?.title, "SORA nomination pool")
        XCTAssertNotEqual(pools.first?.id, native.first?.id)
        XCTAssertEqual(pools.first?.subtitle, "1 XOR staked")
    }

    func testClaimOnlyStakingPositionRemainsVisible() {
        let fixture = DeFiPositionFactoryFixture()
        let rows = DeFiPositionRowFactory.staking(
            StakingLocks(staked: 0, unstaking: 0, redeemable: 0, claimable: 1),
            chainAsset: fixture.chainAsset,
            feature: .staking
        )
        XCTAssertEqual(rows.first?.subtitle, "1 XOR claimable")
    }

    func testZeroStakingLocksAreOmitted() {
        let fixture = DeFiPositionFactoryFixture()
        XCTAssertTrue(
            DeFiPositionRowFactory
                .staking(
                    StakingLocks(staked: 0, unstaking: 0, redeemable: 0, claimable: nil),
                    chainAsset: fixture.chainAsset,
                    feature: .staking
                ).isEmpty
        )
    }
}
