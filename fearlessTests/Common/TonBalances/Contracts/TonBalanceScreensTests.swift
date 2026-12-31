import BigInt
import Foundation
import RobinHood
import SSFModels
import XCTest
@testable import fearless

/// TON on the screens around the network list. The home total, Send and its confirmation read the balance a scan
/// left in the account storage. The details page asks the network itself.
@MainActor
final class TonBalanceScreensTests: TonBalanceTestCase {
    private let balance: BigUInt = 150_000_000_000

    func testTheHomeTotalCountsAScannedTonBalance() async throws {
        let fixture = try walletWith150Ton()
        let before = try await homeTotal(fixture)
        XCTAssertEqual(before, 0)
        _ = try await fixture.all()
        let after = try await homeTotal(fixture)
        XCTAssertEqual(after, 375)
    }

    func testTheHomeTotalKeepsTheLastBalanceWhenAScanFails() async throws {
        let fixture = try walletWith150Ton()
        _ = try await fixture.all()
        fixture.http.set("account", reply: .failure(.timedOut))
        await expectFailure {
            _ = try await fixture.subject.fetchAccountInfos(for: fixture.chain, wallet: fixture.wallet)
        }
        let total = try await homeTotal(fixture)
        XCTAssertEqual(total, 375)
    }

    func testSendReadsTheStoredTonBalance() async throws {
        let fixture = try walletWith150Ton()
        _ = try await fixture.all()
        let info = try await storage(of: fixture).fetch(for: fixture.asset(), accountId: TonBalanceModels.account).1
        XCTAssertEqual(info?.data.sendAvailable, balance)
    }

    /// Rows saved by 4.2.0 to 4.2.7 have no type until the next network list download.
    func testStoredTonBalancesAreReadForARowWithoutAType() async throws {
        let fixture = try walletWith150Ton(type: nil)
        _ = try await fixture.all()
        let info = try await storage(of: fixture).fetch(for: fixture.asset(), accountId: TonBalanceModels.account).1
        XCTAssertEqual(info?.data.sendAvailable, balance)
        let total = try await homeTotal(fixture)
        XCTAssertEqual(total, 375)
    }

    func testAnOpenScreenReceivesAChangedTonBalance() async throws {
        let fixture = try walletWith150Ton()
        _ = try await fixture.all()
        _ = try await fixture.persisted()
        let row = try XCTUnwrap(fixture.repository.rows.last)
        let screen = try WalletLocalSubscriptionFixture(requestedAsset: fixture.asset())
        screen.factory.hasRuntime = false
        try screen.subscribe(self)
        screen.emit(self, [.insert(newItem: row)])
        let info = try? screen.subscriber.events.last?.result.get()
        XCTAssertEqual(info?.data.sendAvailable, balance)
    }

    func testTheDetailsPageCanReadTonBalances() throws {
        let fixture = try walletWith150Ton()
        let module = try XCTUnwrap(ChainAccountViewFactory.createView(
            chainAsset: fixture.asset(), wallet: fixture.wallet, moduleOutput: DetailsOutput(), mode: .extended
        ))
        // The factory builds its services itself, so the test looks into what it built.
        let presenter = try XCTUnwrap(module.moduleInput as? ChainAccountPresenter)
        let interactor = try property("interactor", of: presenter)
        let service = try property("accountInfoRemoteService", of: interactor)
        let reader = try property("tonRemoteBalanceFetching", of: service)
        XCTAssertEqual(Mirror(reflecting: reader).children.count, 1, "The details page has no TON balance reader")
    }

    private func walletWith150Ton(type: SubstrateAssetType? = .normal) throws -> TonBalanceFixture {
        let priceId = "ton-total-" + UUID().uuidString
        let ton = AssetModel(
            id: "TON", name: "Synthetic TON", symbol: "TON", precision: 9, isUtility: true, isNative: true,
            type: type, coingeckoPriceId: priceId
        )
        let fixture = try fixture(assets: [ton], chainId: "-239")
        ExactAssetPriceCache.shared.upsert([PriceData(
            currencyId: fixture.wallet.selectedCurrency.id, priceId: priceId, price: "2.5", fiatDayChange: 0,
            coingeckoPriceId: priceId
        )])
        try fixture.http.set("account", json: TonBalanceModels.accountJSON(balance: 150_000_000_000))
        try fixture.http.set("jettons", json: ["balances": []])
        return fixture
    }

    /// The app's own storage reader over the rows the scan saved. TON has no Substrate runtime.
    private func storage(of fixture: TonBalanceFixture) async throws -> AccountInfoFetching {
        _ = try await fixture.persisted()
        let storage = try AccountFetchingFixture()
        storage.registry.hasRuntime = false
        storage.repository.items = fixture.repository.rows
        return storage.service
    }

    private func homeTotal(_ fixture: TonBalanceFixture) async throws -> Decimal? {
        let assets = fixture.chain.chainAssets
        let infos = try await storage(of: fixture).fetchByUniqKey(for: assets, wallet: fixture.wallet)
        return WalletBalanceBuilder().buildBalance(for: infos, [fixture.wallet], assets)?[
            fixture.wallet.metaId
        ]?.enabledAssetFiatBalance
    }

    private func property(_ name: String, of object: Any) throws -> Any {
        var mirror: Mirror? = Mirror(reflecting: object)
        while let current = mirror {
            if let child = current.children.first(where: { $0.label == name }) { return child.value }
            mirror = current.superclassMirror
        }
        return try XCTUnwrap(nil as Any?, "\(type(of: object)) has no \(name)")
    }
}

private final class DetailsOutput: ChainAccountModuleOutput {
    func updateTransactionHistory(for _: ChainAsset?) {}
}
