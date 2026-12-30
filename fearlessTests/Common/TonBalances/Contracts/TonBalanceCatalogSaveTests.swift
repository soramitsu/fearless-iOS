import BigInt
import Foundation
import RobinHood
import SSFModels
import TonAPI
import TonSwift
import XCTest
@testable import fearless

/// Every save of the TON row starts a new balance scan, so a scan may save only what it changed.
@MainActor
final class TonBalanceCatalogSaveTests: XCTestCase {
    func testTheSameJettonsAreSavedOnce() async throws {
        let subject = try CatalogSaveFixture()
        for _ in 0 ..< 3 {
            await subject.injector.inject(jettonItems: [try jetton()], chainId: subject.chain.chainId)
        }
        let saves = await subject.repository.saves
        XCTAssertEqual(saves.count, 1)
        XCTAssertEqual(Set(saves.last?.assets.map(\.id) ?? []), ["TON", TonBalanceModels.tokenRoot])
    }

    func testAnEmptyWalletSavesNothing() async throws {
        let subject = try CatalogSaveFixture()
        await subject.injector.inject(jettonItems: [], chainId: subject.chain.chainId)
        let saves = await subject.repository.saves
        XCTAssertEqual(saves.count, 0)
    }

    func testAChangedJettonNameIsSavedAgain() async throws {
        let subject = try CatalogSaveFixture()
        await subject.injector.inject(jettonItems: [try jetton()], chainId: subject.chain.chainId)
        await subject.injector.inject(jettonItems: [try jetton(name: "Renamed")], chainId: subject.chain.chainId)
        let saves = await subject.repository.saves
        XCTAssertEqual(saves.count, 2)
        XCTAssertEqual(
            saves.last?.assets.first { $0.id == TonBalanceModels.tokenRoot }?.name, "Renamed"
        )
    }

    func testATonPriceIsPublishedWithoutSavingTheNetworkRow() async throws {
        let subject = try CatalogSaveFixture()
        let rate = PriceData(currencyId: "usd", priceId: "", price: "2.5", fiatDayChange: 1, coingeckoPriceId: nil)
        await subject.injector.inject(tonPriceData: [rate], chainId: subject.chain.chainId)
        let saves = await subject.repository.saves
        XCTAssertEqual(saves.count, 0)
        XCTAssertEqual(
            ExactAssetPriceCache.shared.price(priceId: subject.priceId, currencyId: "usd")?.price, "2.5"
        )
        XCTAssertEqual(subject.events.events.filter { $0 is PricesUpdated }.count, 1)
    }

    private func jetton(name: String = "Token") throws -> TonJettonBalance {
        let preview = try JSONDecoder().decode(
            Components.Schemas.JettonPreview.self,
            from: JSONSerialization.data(withJSONObject: [
                "address": TonBalanceModels.tokenRoot, "name": name, "symbol": "JET", "decimals": 6,
                "image": "https://image.invalid/token.png", "verification": "whitelist"
            ])
        )
        return TonJettonBalance(
            item: TonJettonItem(
                jettonInfo: try TonJettonInfo(jettonPreview: preview),
                walletAddress: try TonSwift.Address.parse(TonBalanceModels.ownerWallet)
            ),
            quantity: BigUInt(42),
            priceData: []
        )
    }
}

@MainActor
private struct CatalogSaveFixture {
    let priceId = "ton-save-" + UUID().uuidString
    let chain: ChainModel
    let repository: CatalogSaveRepository
    let events = AccountInfoEventProbe()
    let injector: TonJettonInjectorImpl

    init() throws {
        let ton = AssetModel(
            id: "TON", name: "Synthetic TON", symbol: "TON", precision: 9, isUtility: true, isNative: true,
            type: .normal, coingeckoPriceId: priceId
        )
        chain = try TonBalanceModels.chain(assets: [ton], id: "-239")
        repository = CatalogSaveRepository(chain: chain)
        injector = TonJettonInjectorImpl(
            chainModelRepository: AsyncAnyRepository(repository), eventCenter: events, logger: EraPagingLogger()
        )
    }
}

/// Like the real store, returns a new object from every read.
private actor CatalogSaveRepository: AsyncCoreDataRepository {
    typealias Model = ChainModel
    private let chain: ChainModel
    private var stored: Set<AssetModel>
    private(set) var saves: [ChainModel] = []

    init(chain: ChainModel) {
        self.chain = chain
        stored = chain.assets
    }

    private func copy() -> ChainModel {
        let copy = chain.replacingDisabled(chain.disabled)
        copy.assets = stored
        return copy
    }

    func fetch(by modelIds: [String], options _: RepositoryFetchOptions) async throws -> [ChainModel] {
        modelIds.contains(chain.chainId) ? [copy()] : []
    }

    func fetch(by modelId: String, options _: RepositoryFetchOptions) async throws -> ChainModel? {
        modelId == chain.chainId ? copy() : nil
    }

    func fetchAll(with _: RepositoryFetchOptions) async throws -> [ChainModel] { [copy()] }

    func save(models: [ChainModel], deleteIds _: [String]) async {
        models.forEach { stored = $0.assets }
        saves.append(contentsOf: models)
    }
}
