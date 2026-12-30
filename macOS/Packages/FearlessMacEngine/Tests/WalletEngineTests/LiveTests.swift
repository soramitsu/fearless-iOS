import Foundation
import WalletCore
import XCTest
@testable import WalletEngine

final class LiveTests: XCTestCase {
    func testReadOnlyBalancesPricesAndTestnetFeeQuotes() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1",
            "Read-only public RPC smoke is opt-in."
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var config = WalletEngineConfiguration.default
        config.storageDirectory = root
        config.keychainService = UUID().uuidString
        let svc = WalletEngineFactory.makeLiveServices(configuration: config)
        // Public relay account and a public Sepolia sender observed in a finalized block.
        let wallet = try await svc.wallets.addWallet(name: "Public addresses", source: .watchOnly(
            substrateAddress: "165GUHN1DS7cSeJWA6VPQNnVcKGuyBB7F48PaEb2bcSLnYur",
            evmAddress: "0xcfced70c8f6e916fe4d063cc1a0d89cd8767de91"
        ))
        let assets = await svc.catalog.assets()
        var balances = await svc.balances.balances(of: wallet.id, assets: assets.map(\.id))
        let retry = balances.compactMap { id, value -> AssetID? in
            if case .failure(.network) = value {
                return id
            }
            return nil
        }
        print(
            "Live balances: \(balances.count - retry.count) returned on the first request; \(retry.count) transient failures retried."
        )
        if !retry.isEmpty {
            let refreshed = await svc.balances.balances(of: wallet.id, assets: retry)
            balances.merge(refreshed) { _, latest in latest }
        }
        // The SORA token registry grows independently of the bundled networks.
        let chains = await svc.catalog.chains()
        XCTAssertEqual(balances.count, assets.count)
        XCTAssertEqual(Set(balances.keys), Set(assets.map(\.id)))
        XCTAssertTrue(Set(chains.map(\.nativeAssetID)).isSubset(of: Set(balances.keys)))
        XCTAssertEqual(Set(chains.filter { $0.ecosystem == .ton }.map(\.id)),
                       [TonNetwork.mainnet.chainID, TonNetwork.testnet.chainID])
        XCTAssertEqual(wallet.ecosystems, [.substrate, .evm])
        for asset in assets {
            let chain = try XCTUnwrap(chains.first { $0.id == asset.id.chainID })
            let response = try XCTUnwrap(balances[asset.id])
            if !wallet.ecosystems.contains(chain.ecosystem) {
                guard case .failure(.unsupportedChain) = response else {
                    XCTFail("Expected an unsupported chain for \(asset.id) without a matching wallet account")
                    continue
                }
                continue
            }
            do {
                let balance = try response.get()
                XCTAssertEqual(balance.assetID, asset.id)
            } catch { XCTFail("\(asset.id): \(error.localizedDescription)") }
        }
        let testnets = chains.filter { $0.isTestnet && wallet.ecosystems.contains($0.ecosystem) }
        XCTAssertEqual(Set(testnets.map(\.name)), ["Westend", "Sepolia"])
        for chain in testnets {
            let address: String
            if let prefix = chain.ss58Prefix {
                address = try WalletKeys.address(WalletAccount(
                    ecosystem: .substrate,
                    cryptoType: .sr25519,
                    publicKey: Data(repeating: 2, count: 32),
                    derivationPath: nil
                ), prefix: prefix)
            } else {
                address = "0x0000000000000000000000000000000000000001"
            }
            let decimals = try XCTUnwrap(assets.first { $0.id == chain.nativeAssetID }?.decimals)
            let result = try await svc.transfers.prepare(TransferRequest(
                walletID: wallet.id,
                assetID: chain.nativeAssetID,
                recipient: address,
                amount: XCTUnwrap(TokenAmount(units: "1", decimals: decimals))
            ))
            XCTAssertNotNil(result.fee, "\(chain.name): \(result.issues)")
            XCTAssertTrue(result.issues.contains(.watchOnlyWallet))
        }
        let prices = try await svc.prices.prices(for: ["polkadot", "ethereum"], in: .usd)
        XCTAssertEqual(prices.count, 2)
        let relayAssets = await svc.catalog.chains().filter { ["Polkadot", "Kusama"].contains($0.name) }
            .map(\.nativeAssetID)
        let page = try await svc.activity.activity(of: wallet.id, assets: relayAssets)
        XCTAssertTrue(page.unavailable.isEmpty, "Relay history unavailable: \(page.unavailable)")
        XCTAssertTrue(page.items.contains { $0.assetID == relayAssets.first && $0.direction == .incoming })
    }

    func testReadOnlyRelayHistoryPagesMatchOneLongPage() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["FEARLESS_LIVE_TESTS"] == "1",
            "Read-only public indexer smoke is opt-in."
        )
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var config = WalletEngineConfiguration.default
        config.storageDirectory = root
        config.keychainService = UUID().uuidString
        let svc = WalletEngineFactory.makeLiveServices(configuration: config)
        // A public Kusama account with a few dozen transfers and no recent activity.
        let wallet = try await svc.wallets.addWallet(name: "Public Kusama account", source: .watchOnly(
            substrateAddress: "HNZata7iMYWmk5RvZRTiAsSDhV8366zq2YGb3tLH5Upf74F", evmAddress: nil
        ))
        let chains = await svc.catalog.chains()
        let kusama = try XCTUnwrap(chains.first { $0.name == "Kusama" }).nativeAssetID
        let whole = try await svc.activity.activity(of: wallet.id, assets: [kusama], before: nil, limit: 100)
        XCTAssertTrue(whole.unavailable.isEmpty, "\(whole.unavailable)")
        XCTAssertNil(whole.nextCursor)
        XCTAssertGreaterThan(whole.items.count, 20)
        var paged: [ActivityItem] = []
        var cursor: ActivityCursor?
        var pages = 0
        repeat {
            let page = try await svc.activity.activity(of: wallet.id, assets: [kusama], before: cursor, limit: 10)
            XCTAssertTrue(page.unavailable.isEmpty, "\(page.unavailable)")
            paged += page.items
            cursor = page.nextCursor
            pages += 1
        } while cursor != nil && pages < 20
        print("Live history: \(whole.items.count) rows in one page, \(paged.count) rows in \(pages) pages of 10.")
        XCTAssertNil(cursor)
        XCTAssertEqual(paged.count, whole.items.count)
        XCTAssertEqual(Set(paged.map(\.id)), Set(whole.items.map(\.id)))
        XCTAssertEqual(paged.map(\.timestamp), paged.map(\.timestamp).sorted(by: >))
    }
}
