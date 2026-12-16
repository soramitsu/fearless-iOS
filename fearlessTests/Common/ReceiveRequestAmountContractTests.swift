import SSFModels
import XCTest
@testable import fearless

@MainActor
final class ReceiveRequestAmountContractTests: XCTestCase {
    func testSoraRequestIncludesExactAccountAndAssetWithoutAmount() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        let info = try fixture.soraInfo(0)
        XCTAssertEqual(info.address, try fixture.address())
        XCTAssertEqual(
            info.rawPublicKey,
            fixture.wallet.fetch(for: fixture.asset.chain.accountRequest())?.publicKey
        )
        XCTAssertEqual(info.username, fixture.wallet.name)
        XCTAssertEqual(info.assetId, fixture.asset.asset.currencyId)
        XCTAssertNil(info.amount)
    }

    func testAbsoluteRequestPreservesEnteredAmount() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        let amount = try XCTUnwrap(Decimal(string: "12.34"))
        await fixture.request(self, index: 1) { fixture.presenter.updateAmount(amount) }
        XCTAssertEqual(try fixture.soraInfo(1).amount, "12.34")
    }

    func testPercentageRequestUsesSelectedAssetSpendableBalance() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        fixture.balance(10000)
        await fixture.request(self, index: 1) { fixture.presenter.selectAmountPercentage(0.25) }
        XCTAssertEqual(try fixture.soraInfo(1).amount, "25")
    }

    func testPercentageRequestImmediatelyReplacesThePreviousInput() async throws {
        let fixture = try ReceiveRequestFixture(sora: true)
        defer { fixture.finish() }
        await fixture.start(self)
        fixture.balance(10000)
        await fixture.request(self, index: 1) { fixture.presenter.selectAmountPercentage(0.25) }
        XCTAssertEqual((fixture.view.inputs.last ?? nil)?.decimalAmount, 25)
        await fixture.request(self, index: 2) { fixture.presenter.selectAmountPercentage(1) }
        XCTAssertEqual((fixture.view.inputs.last ?? nil)?.decimalAmount, 100)
        XCTAssertEqual(try fixture.soraInfo(2).amount, "100")
    }

    func testPercentageRequestDropsFractionsOfTheSmallestUnit() async throws {
        let fixture = try ReceiveRequestFixture(sora: true)
        defer { fixture.finish() }
        await fixture.start(self)
        fixture.balance(103)
        await fixture.request(self, index: 1) { fixture.presenter.selectAmountPercentage(0.25) }
        XCTAssertEqual(try fixture.soraInfo(1).amount, "0.25")
        XCTAssertEqual((fixture.view.inputs.last ?? nil)?.decimalAmount, Decimal(string: "0.25"))
        await fixture.request(self, index: 2) { fixture.balance(107) }
        XCTAssertEqual(try fixture.soraInfo(2).amount, "0.26")
        XCTAssertEqual((fixture.view.inputs.last ?? nil)?.decimalAmount, Decimal(string: "0.26"))
    }

    func testMaxPreservesSmallUnitsBeyondSixDecimals() async throws {
        let fixture = try ReceiveRequestFixture(sora: true)
        defer { fixture.finish() }
        await fixture.start(self)
        let asset = ChainAsset(chain: fixture.asset.chain, asset: AssetModel(
            id: "precise", name: "Precise", symbol: "PRE", precision: 10,
            currencyId: "precise", isUtility: false, isNative: false, type: .soraAsset
        ))
        await fixture.request(self, index: 1) {
            fixture.presenter.assetSelection(didCompleteWith: asset, contextTag: nil)
        }
        fixture.presenter.didReceiveAccountInfo(result: .success(AccountInfo(ethBalance: 1)), for: asset)
        await fixture.request(self, index: 2) { fixture.presenter.selectAmountPercentage(1) }
        XCTAssertEqual(try fixture.soraInfo(2).amount, "0.0000000001")
        XCTAssertEqual((fixture.view.inputs.last ?? nil)?.decimalAmount, Decimal(string: "0.0000000001"))
    }

    func testMaxKeepsAllEighteenDecimalPlacesInTheFieldAndRequest() async throws {
        let fixture = try ReceiveRequestFixture(sora: true)
        defer { fixture.finish() }
        await fixture.start(self)
        let asset = ChainAsset(chain: fixture.asset.chain, asset: AssetModel(
            id: "mixed", name: "Mixed", symbol: "MIX", precision: 18,
            currencyId: "mixed", isUtility: false, isNative: false, type: .soraAsset
        ))
        await fixture.request(self, index: 1) {
            fixture.presenter.assetSelection(didCompleteWith: asset, contextTag: nil)
        }
        let info = AccountInfo(ethBalance: 1_000_000_000_000_000_001)
        fixture.presenter.didReceiveAccountInfo(result: .success(info), for: asset)
        await fixture.request(self, index: 2) { fixture.presenter.selectAmountPercentage(1) }
        let expected = "1.000000000000000001"
        let input = try XCTUnwrap(fixture.view.inputs.last ?? nil)
        XCTAssertEqual(input.displayAmount, expected)
        XCTAssertEqual(input.decimalAmount, Decimal(string: expected))
        XCTAssertEqual(try fixture.soraInfo(2).amount, expected)
    }

    func testPercentageRequestUpdatesWhenCurrentBalanceChanges() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        fixture.balance(10000)
        await fixture.request(self, index: 1) { fixture.presenter.selectAmountPercentage(0.25) }
        await fixture.request(self, index: 2) { fixture.balance(20000) }
        XCTAssertEqual(try fixture.soraInfo(2).amount, "50")
        XCTAssertEqual((fixture.view.inputs.last ?? nil)?.decimalAmount, 50)
    }

    func testAbsoluteRequestRemainsFixedWhenBalanceChanges() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        await fixture.request(self, index: 1) { fixture.presenter.updateAmount(12) }
        fixture.balance(20000)
        XCTAssertEqual((fixture.view.inputs.last ?? nil)?.decimalAmount, 12)
        XCTAssertEqual(try fixture.soraInfo(1).amount, "12")
    }

    func testBokoloRequestUsesRoundedTwoDecimalAmount() async throws {
        let fixture = try ReceiveRequestFixture(sora: true, bokolo: true); defer { fixture.finish() }
        await fixture.start(self)
        let amount = try XCTUnwrap(Decimal(string: "12.345"))
        await fixture.request(self, index: 1) { fixture.presenter.updateAmount(amount) }
        XCTAssertEqual(try fixture.soraInfo(1).amount, "12.35")
    }

    func testBokoloRequestRoundsDownBelowHalfCent() async throws {
        let fixture = try ReceiveRequestFixture(sora: true, bokolo: true); defer { fixture.finish() }
        await fixture.start(self)
        let amount = try XCTUnwrap(Decimal(string: "12.344"))
        await fixture.request(self, index: 1) { fixture.presenter.updateAmount(amount) }
        XCTAssertEqual(try fixture.soraInfo(1).amount, "12.34")
    }

    func testNilAssetSelectionKeepsCurrentModelAndRequest() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        fixture.presenter.assetSelection(didCompleteWith: nil, contextTag: nil)
        XCTAssertEqual(fixture.view.models.count, 1)
        XCTAssertEqual(fixture.qrService.requests.count, 1)
    }

    func testNewAssetSelectionChangesRequestCurrencyAndDisplayedSymbol() async throws {
        let fixture = try ReceiveRequestFixture(sora: true); defer { fixture.finish() }
        await fixture.start(self)
        let next = AccountFetchingFixture.assets(types: [.normal, .soraAsset], sora: true)[1]
        await fixture.request(self, index: 1) {
            fixture.presenter.assetSelection(didCompleteWith: next, contextTag: nil)
        }
        XCTAssertEqual(try fixture.soraInfo(1).assetId, next.asset.currencyId)
        XCTAssertEqual(fixture.view.models.last?.asset, next.asset.symbolUppercased)
    }
}
