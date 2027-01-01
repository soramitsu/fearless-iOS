import Foundation
import SwiftUI
import Testing
import WalletCore
@testable import WalletPreviewSupport
@testable import WalletUI

/// Answers with whatever the test sets.
private final class HeldDouble: HeldTokenServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var answer: HeldTokens
    init(_ answer: HeldTokens) { self.answer = answer }
    var heldTokenChains: Set<ChainID> { [.solanaMainnet] }
    func set(_ answer: HeldTokens) { lock.withLock { self.answer = answer } }
    func heldTokens(of _: WalletID, on _: ChainID) async -> HeldTokens { lock.withLock { answer } }
}

private struct FailingNative: BalanceServicing {
    let base: any BalanceServicing
    func balances(of walletID: WalletID, assets: [AssetID]) async -> [AssetID: Result<AssetBalance, WalletError>] {
        var result = await base.balances(of: walletID, assets: assets)
        for asset in assets where asset.chainID == .solanaMainnet { result[asset] = .failure(.network("No node answered.")) }
        return result
    }
}

private struct CountingPrices: PriceServicing {
    let requests: RequestLog
    func prices(for priceIDs: Set<String>, in currency: FiatCurrency) async throws -> [String: AssetPrice] {
        requests.add(priceIDs)
        return Dictionary(uniqueKeysWithValues: priceIDs.map { ($0, AssetPrice(priceID: $0, currency: currency, value: 2, change24h: 0)) })
    }
}

private final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [Set<String>] = []
    func add(_ ids: Set<String>) { lock.withLock { log.append(ids) } }
    var all: [Set<String>] { lock.withLock { log } }
}

/// Tokens that the account itself names: their labels, last known amounts and failures.
@MainActor
@Suite("Held tokens", .serialized)
struct HeldTokensUITests {
    private let bonk = PreviewCatalog.bonk, copy = PreviewCatalog.copiedUSDC

    private func services(_ held: HeldDouble, prices: (any PriceServicing)? = nil, failsNative: Bool = false) -> WalletServices {
        let base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
        return WalletServices(vault: base.vault, wallets: base.wallets, catalog: base.catalog, nodes: base.nodes,
                              balances: failsNative ? FailingNative(base: base.balances) : base.balances, prices: prices ?? base.prices,
                              transfers: base.transfers, activity: base.activity, heldTokens: held)
    }

    private func balance(_ asset: Asset, _ text: String, isCurrent: Bool = true, at date: Date = Date()) -> AssetBalance {
        let value = amount(text, asset.decimals)
        return AssetBalance(assetID: asset.id, total: value, transferable: value, locked: .zero(decimals: asset.decimals), updatedAt: date, isCurrent: isCurrent)
    }

    private func tokens(_ balances: [AssetBalance], assets: [Asset]? = nil, problem: WalletError? = nil) -> HeldTokens {
        HeldTokens(assets: assets ?? [bonk, copy], balances: Dictionary(uniqueKeysWithValues: balances.map { ($0.assetID, $0) }), problem: problem)
    }

    private func wallet(_ services: WalletServices, _ id: WalletID = PreviewSampleData.mainWalletID) async throws -> Wallet {
        try #require(try await services.wallets.wallets().first { $0.id == id })
    }

    @Test func heldTokensAppearBesideTheCatalogAndLeaveWithTheWallet() async throws {
        let held = HeldDouble(tokens([balance(bonk, "12"), balance(copy, "3")]))
        let services = services(held), store = PortfolioStore(services: services)
        let main = try await wallet(services)
        await store.refresh(wallet: main, fiat: .usd, includeTestnets: true)
        #expect(store.asset(bonk.id) == bonk)
        #expect(store.catalogAssets == PreviewCatalog.assets)
        #expect(store.rows(for: main).filter { $0.chain.id == .solanaMainnet }.map(\.asset.symbol) == ["SOL", "BONK", "USDC"])
        #expect(store.balances[bonk.id]?.balance?.total == amount("12", 5))
        #expect(store.chainSync[.solanaMainnet] == .synced)
        // The background catalog check must not read the wallet's own tokens as a changed catalog.
        let updated = store.lastUpdated
        await store.refreshIfCatalogChanged(wallet: main, fiat: .usd, includeTestnets: true)
        #expect(store.lastUpdated == updated)
        // A token that is sold disappears.
        held.set(tokens([balance(copy, "3")], assets: [copy]))
        await store.refresh(wallet: main, fiat: .usd, includeTestnets: true)
        #expect(store.asset(bonk.id) == nil)
        #expect(store.balances[bonk.id] == nil)
        let watch = try await wallet(services, PreviewSampleData.watchWalletID)
        await store.refresh(wallet: watch, fiat: .usd, includeTestnets: true)
        #expect(store.assets == PreviewCatalog.assets, "another wallet must not inherit them")
        store.reset()
        #expect(store.heldAssets.isEmpty)
    }

    @Test func aFailedLookupKeepsTheLastAmountAndNeverShowsZero() async throws {
        let held = HeldDouble(tokens([balance(bonk, "12")], assets: [bonk]))
        let services = services(held), store = PortfolioStore(services: services), main = try await wallet(services)
        await store.refresh(wallet: main, fiat: .usd, includeTestnets: true)
        // The service can name one new token but neither its amount nor the old one.
        held.set(tokens([], assets: [copy], problem: .network("No list.")))
        await store.refresh(wallet: main, fiat: .usd, includeTestnets: true)
        #expect(store.balances[bonk.id]?.balance?.total == amount("12", 5))
        #expect(store.balances[bonk.id]?.balance?.isCurrent == false)
        #expect(store.balances[copy.id] == .failed("Network problem: No list."))
        #expect(store.chainSync[.solanaMainnet] == .failed("Network problem: No list."))
        #expect(store.balances[PreviewCatalog.sol.id]?.balance?.isCurrent == true, "SOL loads without the token list")
        #expect(store.assets.contains(bonk))
    }

    @Test func aFailedCoinDoesNotHideTheTokensAndKeepsItsOwnLastAmount() async throws {
        let held = HeldDouble(tokens([balance(bonk, "12")], assets: [bonk]))
        let failing = services(held, failsNative: true), store = PortfolioStore(services: failing), main = try await wallet(failing)
        await store.refresh(wallet: main, fiat: .usd, includeTestnets: true)
        #expect(store.balances[bonk.id]?.balance?.isCurrent == true)
        #expect(store.balances[PreviewCatalog.sol.id]?.errorMessage == "Network problem: No node answered.")
        #expect(store.chainSync[.solanaMainnet] == .failed("Network problem: No node answered."))
    }

    @Test func pricesOfNewlyFoundTokensAreAskedForOnce() async throws {
        let priced = Asset(id: AssetID(chainID: .solanaMainnet, key: "spl:priced"), symbol: "JUP", name: "Jupiter", decimals: 6, kind: .spl(mint: "priced"), priceID: "jupiter-exchange-solana")
        let held = HeldDouble(tokens([balance(priced, "3"), balance(copy, "9")], assets: [priced, copy])), log = RequestLog()
        let services = services(held, prices: CountingPrices(requests: log)), store = PortfolioStore(services: services), main = try await wallet(services)
        await store.refresh(wallet: main, fiat: .usd, includeTestnets: true)
        #expect(log.all.count == 2)
        #expect(log.all.last == ["jupiter-exchange-solana"])
        #expect(store.rows(for: main).first { $0.id == priced.id }?.fiatValue == 6)
        #expect(store.rows(for: main).first { $0.id == copy.id }?.fiatValue == nil, "a copied symbol has no price")
        await store.refresh(wallet: main, fiat: .usd, includeTestnets: true)
        #expect(log.all.count == 3)
    }

    @Test func theTableAndInspectorSayWhatIsNotVerifiedOrNotUpdated() async throws {
        var scenario = PreviewScenario.standard
        scenario.heldTokens = true
        scenario.failingChains = [.solanaMainnet]
        let (app, _) = try await CovM1Make.unlockedApp(scenario)
        app.section = .assets
        let table = CovM1Window(AssetsView(app: app), size: CGSize(width: 1400, height: 1400))
        defer { table.close() }
        await table.pump(0.2)
        let shown = table.snapshot()
        #expect(shown.has("USDC, USD Coin, Unverified"))
        #expect(shown.has("GIFT, Claim at gift.example, Reported scam"))
        #expect(shown.has("Not updated"))
        try await CovM2.WebsiteGalleryTests.capture(AssetsView(app: app), state: "held-tokens", height: 900)
        let row = try #require(app.portfolio.rows(for: app.selectedWallet).first { $0.id == copy.id })
        let inspector = CovM1Window(AssetInspector(app: app, row: row), size: CGSize(width: 340, height: 1400))
        defer { inspector.close() }
        await inspector.pump(0.1)
        #expect(inspector.contains("Fearless has not verified this token"))
        #expect(inspector.contains("Not updated. Last known balance from"))
        let scam = try #require(app.portfolio.rows(for: app.selectedWallet).first { $0.id == PreviewCatalog.airdrop.id })
        let warning = CovM1Window(AssetInspector(app: app, row: scam), size: CGSize(width: 340, height: 1400))
        defer { warning.close() }
        await warning.pump(0.1)
        #expect(warning.contains("reported as a scam"))
    }

    @Test func receivingSaysThatAnyTokenOfTheNetworkArrives() async throws {
        let services = services(HeldDouble(tokens([], assets: [])))
        let model = ReceiveModel(wallet: try await wallet(services), chains: [PreviewCatalog.solana, PreviewCatalog.polkadot], assets: PreviewCatalog.assets,
                                 initialChainID: .solanaMainnet, services: services)
        #expect(model.warning == "Send only SOL and SPL tokens on the Solana network to this address. Anything sent from another network may be lost.")
        #expect(!model.showsAssetList)
        await model.select(PreviewCatalog.polkadot.id)
        #expect(model.warning.hasPrefix("Send only DOT on the Polkadot network"))
    }

    @Test func theReviewShowsWhatTheIssuerKeepsAndThatTheTokenIsUnverified() async throws {
        let kept = amount("0.5", 6), base = PreviewWalletServices.make(scenario: PreviewScenario.standard.instant())
        let (services, _, _) = Fix101UIServices.make(preparing: { preparation in
            var result = preparation
            result.issues = []
            result.fee = FeeEstimate(assetID: PreviewCatalog.sol.id, amount: amount("0.000005", 9))
            result.fee?.tokenFee = kept
            return result
        })
        let held = balance(copy, "40")
        let row = AssetRow(asset: copy, chain: PreviewCatalog.solana, balance: .loaded(held))
        let model = SendModel(wallet: try await wallet(base), rows: [row], initialAssetID: copy.id, fiat: .usd, services: services,
                              locale: Locale(identifier: "en_US"), debounce: .zero)
        model.recipientText = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
        model.amountText = "20"
        await model.review()
        #expect(model.stage == .review)
        #expect(model.tokenFeeText == "0.5 USDC")
        #expect(model.recipientGetsText == "19.5 USDC")
        let sheet = CovM2Host(SendSheet(model: model) {}, size: CGSize(width: 540, height: 760))
        defer { sheet.close() }
        #expect(await sheet.waitFor { $0.hasFragment("Token fee") && $0.hasFragment("The recipient gets 19.5 USDC") })
        #expect(sheet.tree.hasFragment("Unverified token: USD Coin"))
        try await CovM2.WebsiteGalleryTests.capture(SendSheet(model: model) {}, state: "solana-token-fee-review", height: 900)
    }

    @Test func theAgeOfABalanceNamesTheDayWhenItIsNotToday() throws {
        let now = Date(timeIntervalSince1970: 1_798_700_000)
        let today = balance(bonk, "1", at: now.addingTimeInterval(-60)), old = balance(bonk, "1", isCurrent: false, at: now.addingTimeInterval(-200_000))
        #expect(BalanceAge.note(today, now: now).hasPrefix("Updated "))
        #expect(BalanceAge.note(old, now: now).hasPrefix("Not updated. Last known balance from "))
        #expect(BalanceAge.note(old, now: now).count > BalanceAge.note(balance(bonk, "1", isCurrent: false, at: now), now: now).count)
    }
}
