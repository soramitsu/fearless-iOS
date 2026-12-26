import BigInt
import SSFModels
import XCTest
@testable import fearless

final class SelectAssetFactoryContractTests: XCTestCase {
    let wallet = AccountGenerator.generateMetaAccount()
    let factory = SelectAssetViewModelFactory(assetBalanceFormatterFactory: AssetBalanceFormatterFactory())
    let locale = Locale(identifier: "en_US")

    func testEmptyCatalogHasNoPlaceholderAsset() {
        XCTAssertTrue(model([]).isEmpty)
    }

    func testTokenSymbolAndNetworkNameRemainDistinct() throws {
        let asset = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "dot", precision: 12)
        let row = try XCTUnwrap(model([asset]).first)
        XCTAssertEqual(row.name, "Network"); XCTAssertEqual(row.symbol, "DOT")
        XCTAssertNil(row.icon)
    }

    func testMissingBalanceKeepsZeroTokenValueWithoutInventedFiatPrice() throws {
        let asset = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "DOT", precision: 12)
        let row = try XCTUnwrap(model([asset]).first)
        XCTAssertEqual(row.balanceDecimal, 0); XCTAssertEqual(row.balanceString, "0")
        XCTAssertNil(row.fiatBalanceDecimal); XCTAssertNil(row.fiatBalanceString)
    }

    func testRawBalanceUsesAssetPrecisionExactlyOnce() throws {
        for precision: UInt16 in [0, 2, 12, 18] {
            let asset = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "DOT", precision: precision)
            let value = BigUInt(10).power(Int(precision)) * 12
            let row = try XCTUnwrap(model([asset], balances: try infos(asset, value: value)).first)
            XCTAssertEqual(row.balanceDecimal, 12, "precision \(precision)")
            XCTAssertEqual(row.balanceString, "12.000")
        }
    }

    func testSubUnitBalanceIsNotRoundedToZeroForSorting() throws {
        let asset = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "DOT", precision: 12)
        let row = try XCTUnwrap(model([asset], balances: try infos(asset, value: 1)).first)
        XCTAssertEqual(row.balanceDecimal, Decimal(string: "0.000000000001"))
    }

    func testBalanceForDifferentWalletCannotPopulateCurrentWalletRow() throws {
        let asset = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "DOT", precision: 2)
        let balances = [asset.uniqueKey(accountId: Data(repeating: 255, count: 32)): AccountInfo(ethBalance: 10000)]
        XCTAssertEqual(model([asset], balances: balances).first?.balanceDecimal, 0)
    }

    func testBalanceForDifferentAssetCannotPopulateSameChainRow() throws {
        let first = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "DOT", precision: 2, assetId: "one")
        let other = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "DOT", precision: 2, assetId: "two")
        XCTAssertEqual(try model([other], balances: infos(first, value: 10000)).first?.balanceDecimal, 0)
    }

    func testHigherTokenBalanceSortsBeforeZeroWithoutPriceData() throws {
        let zero = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "AAA", precision: 2, assetId: "one")
        let funded = SendPresenterFixture.chainAsset(chainId: "Network", symbol: "ZZZ", precision: 2, assetId: "two")
        XCTAssertEqual(try model([zero, funded], balances: infos(funded, value: 10000)).map(\.symbol), ["ZZZ", "AAA"])
    }

    func testEqualBalancesHaveStableAlphabeticalSymbolOrder() {
        let assets = ["ZZZ", "AAA", "MMM"].map {
            SendPresenterFixture.chainAsset(chainId: "Network", symbol: $0, precision: 2, assetId: $0)
        }
        XCTAssertEqual(model(assets).map(\.symbol), ["AAA", "MMM", "ZZZ"])
    }

    func testOnlyRequestedAssetIdIsSelected() {
        let assets = ["one", "two"].map {
            SendPresenterFixture.chainAsset(chainId: "Network", symbol: $0, precision: 2, assetId: $0)
        }
        let rows = model(assets, selected: "two")
        XCTAssertEqual(rows.filter(\.isSelected).map(\.symbol), ["TWO"])
        XCTAssertTrue(model(assets).allSatisfy { !$0.isSelected })
    }

    private func infos(_ asset: ChainAsset, value: BigUInt) throws -> [ChainAssetKey: AccountInfo?] {
        let account = try XCTUnwrap(wallet.fetch(for: asset.chain.accountRequest()))
        return [asset.uniqueKey(accountId: account.accountId): AccountInfo(ethBalance: value)]
    }

    private func model(
        _ assets: [ChainAsset], balances: [ChainAssetKey: AccountInfo?] = [:], selected: String? = nil
    ) -> [SelectAssetCellViewModel] {
        factory.buildViewModel(
            wallet: wallet, chainAssets: assets, accountInfos: balances, locale: locale, selectedAssetId: selected
        )
    }
}
