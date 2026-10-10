import BigInt
import CryptoKit
import XCTest
@testable import fearless
import SSFModels

/// IOSUX-6: upgrade paths for asset visibility. The fixtures in `LegacyVisibility/` hold the rows App
/// Store 4.0.4, 3.6-3.7.4 and TestFlight 2026.9.x wrote, produced by `generate.py`, which re-implements
/// those writers over the reviewed registry snapshot. Core property: legacy data never hides a funded
/// asset, except a TON wallet's own hides, which stay Hidden and are labelled.
final class LegacyVisibilityMigrationV2Tests: XCTestCase {
    private static let registrySnapshotSha256 = "fa6f0e23cd87dfb3e5536980591dd22ae30e49bf59d04dc2a0b31fc53237ea66"
    private static let fixtureNames = [
        "404-regular-scanned",
        "374-migrator",
        "v9-asset-ids-enabled",
        "404-ton-optout",
        "404-auto-hidden-then-funded",
        "testflight-v1-applied"
    ]

    private var userDefaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "LegacyVisibilityMigrationV2Tests.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        userDefaults.removePersistentDomain(forName: suiteName)
        userDefaults = nil
        super.tearDown()
    }

    // MARK: - Every fixture

    func testFundedAssetIsNeverHiddenByLegacyData() throws {
        for name in Self.fixtureNames {
            let scenario = try Scenario(fixture: name, userDefaults: userDefaults)
            scenario.applyTestFlightState()
            scenario.migrate()

            let deliberateHides = Set(scenario.fixture.userHidden ?? []).union(
                (scenario.fixture.postUpgradeChoices ?? [:]).filter { $0.value == "hidden" }.keys
            )
            var fundedCount = 0
            for chainAsset in scenario.catalog where scenario.isFunded(chainAsset) {
                fundedCount += 1
                let expected: PortfolioPlacement = deliberateHides.contains(chainAsset.identifier) ? .hidden : .visible
                XCTAssertEqual(scenario.placement(for: chainAsset), expected, "\(name): \(chainAsset.identifier)")
            }
            XCTAssertEqual(fundedCount, scenario.fixture.balances.count, "\(name): every funded row resolves")
        }
    }

    func testNoTestnetIsVisibleAfterAnyUpgrade() throws {
        for name in Self.fixtureNames {
            let scenario = try Scenario(fixture: name, userDefaults: userDefaults)
            scenario.applyTestFlightState()
            scenario.migrate()

            let visibleTestnets = scenario.catalog.filter {
                PortfolioTestnetChainList.bundled.isTestnet($0.chain) && scenario.placement(for: $0) == .visible
            }
            XCTAssertEqual(visibleTestnets.map(\.identifier), [], name)
        }
    }

    func testMigrationIdempotent() throws {
        for name in Self.fixtureNames {
            let scenario = try Scenario(fixture: name, userDefaults: userDefaults)
            scenario.applyTestFlightState()

            XCTAssertFalse(scenario.migrate().isEmpty, name)
            let firstState = scenario.storedState()

            XCTAssertEqual(scenario.migrate(), [], name)
            XCTAssertEqual(scenario.storedState(), firstState, name)
        }
    }

    func testLegacyArrayNeverMutatedAndTheMappingCanBeRederived() throws {
        let scenario = try Scenario(fixture: "404-regular-scanned", userDefaults: userDefaults)
        let legacyRows = scenario.wallet.assetsVisibility

        scenario.migrate()
        let hints = AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults)

        XCTAssertEqual(scenario.wallet.assetsVisibility, legacyRows)
        XCTAssertEqual(legacyRows, scenario.fixture.wallet.assetsVisibility.map { AssetVisibility(assetId: $0.assetId, hidden: $0.hidden) })

        let rerun = try Scenario(fixture: "404-regular-scanned", userDefaults: userDefaults, metaId: "rederived")
        rerun.migrate()
        XCTAssertEqual(
            AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: "rederived", userDefaults: userDefaults),
            hints
        )
    }

    // MARK: - Regular wallets

    func testRegular404NoExplicitPrefsWrittenFundedVisibleZeroCollapsed() throws {
        let scenario = try Scenario(fixture: "404-regular-scanned", userDefaults: userDefaults)

        scenario.migrate()

        XCTAssertTrue(scenario.explicitPreferences().isEmpty)
        let hints = AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults)
        let hiddenRows = scenario.fixture.wallet.assetsVisibility.filter(\.hidden).compactMap { scenario.asset($0.assetId) }
        XCTAssertGreaterThan(hiddenRows.count, 300)
        // Acala, Karura and Bifrost list two rows with one runtime currency id, so
        // a few rows share an AssetKey.
        XCTAssertEqual(hints.count, Set(hiddenRows.map(\.assetKey)).count)
        XCTAssertTrue(hiddenRows.allSatisfy { hints.contains($0.assetKey) })

        // The six holdings, plus the Bitcoin account setup this wallet can add in place. Zero
        // ranked assets were hidden by the 4.0.4 scan and stay out until funded.
        let bitcoin = try XCTUnwrap(scenario.asset("bitcoin:mainnet : BTC"))
        XCTAssertEqual(
            Set(scenario.visibleIdentifiers()),
            Set(scenario.fixture.balances.keys).union([bitcoin.identifier])
        )
    }

    func testRegular404ThroughThePortfolioFactory() throws {
        let metaId = "iosux6-factory-\(UUID().uuidString)"
        let scenario = try Scenario(fixture: "404-regular-scanned", userDefaults: .standard, metaId: metaId)
        defer { scenario.removeStoredState() }

        scenario.migrate()
        let viewModel = ChainAssetListViewModelFactory(assetBalanceFormatterFactory: AssetBalanceFormatterFactory())
            .buildViewModel(
                wallet: scenario.wallet,
                chainAssets: scenario.catalog,
                locale: Locale(identifier: "en_US"),
                accountInfos: scenario.accountInfos,
                chainsWithIssue: [],
                shouldRunManageAssetAnimate: false,
                displayType: .assetChains,
                chainSettings: [],
                networkFilter: nil,
                search: nil
            )

        let rows = viewModel.networkSections.flatMap(\.rows).map(\.chainAsset.identifier)
        XCTAssertEqual(Set(rows), Set(scenario.fixture.balances.keys).union(["bitcoin:mainnet : BTC"]))
        XCTAssertFalse(viewModel.networkSections.contains { $0.networkName == "Taira Testnet" || $0.networkName == "Westend" })
    }

    func testAutoHiddenThenFundedIsVisible() throws {
        let scenario = try Scenario(fixture: "404-auto-hidden-then-funded", userDefaults: userDefaults)

        scenario.migrate()

        let pha = try XCTUnwrap(scenario.asset(byNetwork: "Phala", symbol: "pha"))
        let assetHubUsdt = try XCTUnwrap(scenario.asset(byNetwork: "Polkadot AssetHub", symbol: "usdt"))
        let kusama = try XCTUnwrap(scenario.asset(byNetwork: "Kusama", symbol: "ksm"))
        let hints = AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults)

        XCTAssertTrue(scenario.explicitPreferences().isEmpty)
        XCTAssertTrue(hints.contains(pha.assetKey))
        XCTAssertTrue(hints.contains(assetHubUsdt.assetKey))
        XCTAssertEqual(scenario.placement(for: pha), .visible)
        XCTAssertEqual(scenario.placement(for: assetHubUsdt), .visible)
        // KSM was visible at zero in 4.0.4 (empty-wallet defaults) and is a listed zero default.
        XCTAssertFalse(hints.contains(kusama.assetKey))
        XCTAssertEqual(scenario.placement(for: kusama), .visible)
    }

    func testMigratorOutputBehavesLikeAScan() throws {
        let scenario = try Scenario(fixture: "374-migrator", userDefaults: userDefaults)

        scenario.migrate()

        let kusama = try XCTUnwrap(scenario.asset(byNetwork: "Kusama", symbol: "ksm"))
        let polkadot = try XCTUnwrap(scenario.asset(byNetwork: "Polkadot", symbol: "dot"))
        XCTAssertTrue(scenario.explicitPreferences().isEmpty)
        XCTAssertEqual(scenario.placement(for: kusama), .visible)
        XCTAssertEqual(scenario.placement(for: polkadot), .zeroCollapsed, "hidden at zero by the migrator")
    }

    func testV9BareIdsOnlyProduceZeroHiddenHints() throws {
        let scenario = try Scenario(fixture: "v9-asset-ids-enabled", userDefaults: userDefaults)

        scenario.migrate()

        let hints = AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults)
        let polkadot = try XCTUnwrap(scenario.asset(byNetwork: "Polkadot", symbol: "dot"))
        let polkadotAssetHub = try XCTUnwrap(scenario.asset(byNetwork: "Polkadot AssetHub", symbol: "dot"))
        let kusama = try XCTUnwrap(scenario.asset(byNetwork: "Kusama", symbol: "ksm"))
        let kusamaAssetHub = try XCTUnwrap(scenario.asset(byNetwork: "Kusama AssetHub", symbol: "ksm"))
        let phala = try XCTUnwrap(scenario.asset(byNetwork: "Phala", symbol: "pha"))

        XCTAssertTrue(scenario.explicitPreferences().isEmpty)
        for chainAsset in [polkadot, polkadotAssetHub, kusama, kusamaAssetHub, phala] {
            XCTAssertTrue(hints.contains(chainAsset.assetKey), chainAsset.identifier)
        }
        XCTAssertEqual(scenario.placement(for: polkadot), .visible, "funded")
        XCTAssertEqual(scenario.placement(for: kusamaAssetHub), .visible, "funded")
        XCTAssertEqual(scenario.placement(for: kusama), .zeroCollapsed)
    }

    func testIncompleteCatalogDoesNotWriteMarker() throws {
        let scenario = try Scenario(fixture: "v9-asset-ids-enabled", userDefaults: userDefaults)

        let changed = AssetVisibilityPreferenceStore.migrateLegacyHides(
            wallet: scenario.wallet,
            chainAssets: scenario.catalog,
            catalogIsComplete: false,
            userDefaults: userDefaults
        )

        XCTAssertEqual(changed, [])
        XCTAssertNil(userDefaults.object(forKey: "asset.presentation.asset_key.migrated.v2:\(scenario.wallet.metaId)"))
        XCTAssertTrue(AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults).isEmpty)

        XCTAssertFalse(scenario.migrate().isEmpty)
        XCTAssertFalse(AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults).isEmpty)
    }

    func testChoiceMadeBeforeTheMigrationWins() throws {
        let scenario = try Scenario(fixture: "404-regular-scanned", userDefaults: userDefaults)
        let kusama = try XCTUnwrap(scenario.asset(byNetwork: "Kusama", symbol: "ksm"))
        let acala = try XCTUnwrap(scenario.asset(byNetwork: "Acala", symbol: "aca"))
        AssetVisibilityPreferenceStore.setPreference(.hidden, walletId: scenario.wallet.metaId, assetKey: kusama.assetKey, userDefaults: userDefaults)
        AssetVisibilityPreferenceStore.setPreference(.shown, walletId: scenario.wallet.metaId, assetKey: acala.assetKey, userDefaults: userDefaults)

        scenario.migrate()

        let hints = AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults)
        XCTAssertFalse(hints.contains(acala.assetKey))
        XCTAssertEqual(scenario.placement(for: kusama), .hidden)
        XCTAssertEqual(scenario.placement(for: acala), .visible)
    }

    func testUserChoiceReplacesTheLegacyHint() throws {
        let scenario = try Scenario(fixture: "404-regular-scanned", userDefaults: userDefaults)
        let acala = try XCTUnwrap(scenario.asset(byNetwork: "Acala", symbol: "aca"))
        let walletId = scenario.wallet.metaId
        scenario.migrate()
        XCTAssertTrue(AssetVisibilityPreferenceStore.isLegacyZeroHidden(walletId: walletId, assetKey: acala.assetKey, userDefaults: userDefaults))

        AssetVisibilityPreferenceStore.setPreference(.shown, walletId: walletId, assetKey: acala.assetKey, userDefaults: userDefaults)
        XCTAssertFalse(AssetVisibilityPreferenceStore.isLegacyZeroHidden(walletId: walletId, assetKey: acala.assetKey, userDefaults: userDefaults))
        XCTAssertEqual(scenario.placement(for: acala), .visible)

        // "Reset to automatic" leaves a plain Auto asset: Acala is not a zero default.
        AssetVisibilityPreferenceStore.setPreference(.auto, walletId: walletId, assetKey: acala.assetKey, userDefaults: userDefaults)
        XCTAssertFalse(AssetVisibilityPreferenceStore.isLegacyZeroHidden(walletId: walletId, assetKey: acala.assetKey, userDefaults: userDefaults))
        XCTAssertEqual(scenario.placement(for: acala), .zeroCollapsed)
    }

    // MARK: - TON wallets

    func testTonOptOutHidesStayHidden() throws {
        let scenario = try Scenario(fixture: "404-ton-optout", userDefaults: userDefaults)
        let walletId = scenario.wallet.metaId

        scenario.migrate()

        let byName = Dictionary(grouping: scenario.extraAssets, by: { $0.asset.name })
        let jettonA = try XCTUnwrap(byName["Jetton A"]?.first { $0.asset.id != $0.asset.currencyId })
        let jettonARelease = try XCTUnwrap(byName["Jetton A"]?.first { $0.asset.id == $0.asset.currencyId })
        let jettonB = try XCTUnwrap(byName["Jetton B"]?.first)
        let jettonC = try XCTUnwrap(byName["Jetton C"]?.first)
        let jettonD = try XCTUnwrap(byName["Jetton D"]?.first)
        let ton = try XCTUnwrap(scenario.asset(byNetwork: "TON Mainnet", symbol: "ton"))
        let keptHidden = AssetVisibilityPreferenceStore.hiddenInPreviousVersion(walletId: walletId, userDefaults: userDefaults)

        XCTAssertEqual(jettonA.assetKey, jettonARelease.assetKey, "4.0.4 and release jetton rows share the master key")
        for jetton in [jettonA, jettonARelease, jettonB] {
            XCTAssertEqual(scenario.preference(jetton), .hidden, jetton.asset.name)
            XCTAssertEqual(scenario.placement(for: jetton), .hidden, jetton.asset.name)
        }
        XCTAssertTrue(keptHidden.contains(jettonA.assetKey))
        XCTAssertTrue(keptHidden.contains(jettonB.assetKey))
        XCTAssertEqual(keptHidden.count, 2)
        for asset in [jettonC, jettonD, ton] {
            XCTAssertEqual(scenario.preference(asset), .auto, asset.asset.name)
            XCTAssertEqual(scenario.placement(for: asset), .visible, asset.asset.name)
        }
        XCTAssertEqual(scenario.explicitPreferences().count, 2, "the vanished jetton E writes nothing")
        XCTAssertTrue(AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: walletId, userDefaults: userDefaults).isEmpty)

        AssetVisibilityPreferenceStore.setPreference(.shown, walletId: walletId, assetKey: jettonA.assetKey, userDefaults: userDefaults)
        XCTAssertFalse(
            AssetVisibilityPreferenceStore.hiddenInPreviousVersion(walletId: walletId, userDefaults: userDefaults)
                .contains(jettonA.assetKey)
        )
    }

    func testTonChoiceMadeBeforeTheMigrationIsNotOverwritten() throws {
        let scenario = try Scenario(fixture: "404-ton-optout", userDefaults: userDefaults)
        let jettonB = try XCTUnwrap(scenario.extraAssets.first { $0.asset.name == "Jetton B" })
        AssetVisibilityPreferenceStore.setPreference(.shown, walletId: scenario.wallet.metaId, assetKey: jettonB.assetKey, userDefaults: userDefaults)

        scenario.migrate()

        XCTAssertEqual(scenario.preference(jettonB), .shown)
        XCTAssertFalse(
            AssetVisibilityPreferenceStore.hiddenInPreviousVersion(walletId: scenario.wallet.metaId, userDefaults: userDefaults)
                .contains(jettonB.assetKey)
        )
    }

    // MARK: - TestFlight

    func testTestFlightV1PrefsRevertedButPostUpgradeUserChoicesKept() throws {
        let scenario = try Scenario(fixture: "testflight-v1-applied", userDefaults: userDefaults)
        let fixture = scenario.fixture
        let firstMigration = try XCTUnwrap(fixture.firstMigrationPreferences)
        let postUpgrade = try XCTUnwrap(fixture.postUpgradeChoices)
        let autoShown = try XCTUnwrap(fixture.autoShown)
        scenario.applyTestFlightState()

        scenario.migrate()

        let hints = AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: scenario.wallet.metaId, userDefaults: userDefaults)
        for (identifier, choice) in postUpgrade {
            let chainAsset = try XCTUnwrap(scenario.asset(identifier), identifier)
            XCTAssertEqual(scenario.preference(chainAsset).rawValue, choice, identifier)
            XCTAssertFalse(hints.contains(chainAsset.assetKey), identifier)
        }
        for (identifier, written) in firstMigration where postUpgrade[identifier] == nil {
            guard let chainAsset = scenario.asset(identifier) else {
                continue
            }
            XCTAssertEqual(scenario.preference(chainAsset), .auto, identifier)
            XCTAssertEqual(hints.contains(chainAsset.assetKey), written == "hidden", identifier)
        }
        for identifier in autoShown where postUpgrade[identifier] == nil {
            let chainAsset = try XCTUnwrap(scenario.asset(identifier), identifier)
            let isTestnet = PortfolioTestnetChainList.bundled.isTestnet(chainAsset.chain)
            XCTAssertEqual(scenario.preference(chainAsset), isTestnet ? .auto : .shown, identifier)
        }

        let acala = try XCTUnwrap(scenario.asset(byNetwork: "Acala", symbol: "aca"))
        XCTAssertEqual(firstMigration[acala.identifier], "hidden")
        XCTAssertEqual(scenario.placement(for: acala), .visible, "the first migration had kept it hidden")
        let taira = try XCTUnwrap(scenario.asset("iroha3-taira : 6TEAJqbb8oEPmLncoNiMRbLEK6tw"))
        XCTAssertEqual(scenario.placement(for: taira), .hidden)
    }

    func testTestnetShownRepairRunsOnce() throws {
        let walletId = "testnet-repair"
        let taira = try XCTUnwrap(UniversalWalletRegistry.tairaChainModel.chainAssets.first)
        let bitcoin = try XCTUnwrap(UniversalWalletRegistry.bitcoinMainnetChainModel.chainAssets.first)
        let catalog = UniversalWalletRegistry.appOwnedProductionChains.flatMap(\.chainAssets)
        for chainAsset in [taira, bitcoin] {
            AssetVisibilityPreferenceStore.setPreference(.shown, walletId: walletId, assetKey: chainAsset.assetKey, userDefaults: userDefaults)
        }

        let repaired = AssetVisibilityPreferenceStore.repairAutoShownTestnets(
            walletId: walletId,
            chainAssets: catalog,
            userDefaults: userDefaults
        )

        XCTAssertEqual(repaired, [taira.assetKey])
        XCTAssertEqual(AssetVisibilityPreferenceStore.preference(walletId: walletId, assetKey: taira.assetKey, userDefaults: userDefaults), .auto)
        XCTAssertEqual(AssetVisibilityPreferenceStore.preference(walletId: walletId, assetKey: bitcoin.assetKey, userDefaults: userDefaults), .shown)

        // A Show the user makes afterwards is theirs.
        AssetVisibilityPreferenceStore.setPreference(.shown, walletId: walletId, assetKey: taira.assetKey, userDefaults: userDefaults)
        XCTAssertEqual(
            AssetVisibilityPreferenceStore.repairAutoShownTestnets(walletId: walletId, chainAssets: catalog, userDefaults: userDefaults),
            []
        )
        XCTAssertEqual(AssetVisibilityPreferenceStore.preference(walletId: walletId, assetKey: taira.assetKey, userDefaults: userDefaults), .shown)
    }

    func testFixturesWereGeneratedFromTheReviewedRegistry() throws {
        for name in Self.fixtureNames {
            let fixture = try Scenario.loadFixture(name)
            XCTAssertEqual(fixture.format, "fearless.ios-legacy-visibility-fixture", name)
            XCTAssertEqual(fixture.registrySha256, Self.registrySnapshotSha256, name)
            XCTAssertEqual(fixture.id, name)
        }
    }
}

// MARK: - Fixture model

private struct LegacyVisibilityFixture: Decodable {
    struct Wallet: Decodable {
        struct Row: Decodable {
            let assetId: String
            let hidden: Bool
        }

        let ecosystem: String
        let legacyTon: Bool
        let accounts: [String]
        let assetsVisibility: [Row]
    }

    struct ExtraAsset: Decodable {
        let chainId: String
        let id: String
        let currencyId: String
        let symbol: String
        let name: String
        let precision: UInt16
    }

    let format: String
    let id: String
    let registrySha256: String
    let wallet: Wallet
    let balances: [String: String]
    let extraAssets: [ExtraAsset]?
    let userHidden: [String]?
    let firstMigrationMarker: Bool?
    let firstMigrationPreferences: [String: String]?
    let autoShown: [String]?
    let postUpgradeChoices: [String: String]?
    let preferences: [String: String]?
}

/// One fixture wallet on one device: the catalog the release reads (registry snapshot, app-owned
/// networks and any jettons the fixture declares), the wallet as the release decodes it, and the
/// fixture balances.
private final class Scenario {
    let fixture: LegacyVisibilityFixture
    let wallet: MetaAccountModel
    let catalog: [ChainAsset]
    let extraAssets: [ChainAsset]
    let accountInfos: [ChainAssetKey: AccountInfo?]
    private let userDefaults: UserDefaults
    private let byIdentifier: [String: ChainAsset]

    init(fixture name: String, userDefaults: UserDefaults, metaId: String = UUID().uuidString) throws {
        let fixture = try Self.loadFixture(name)
        self.fixture = fixture
        self.userDefaults = userDefaults

        let chains = try Self.registryChains()
        var extraAssets: [ChainAsset] = []
        for extra in fixture.extraAssets ?? [] {
            let chain = try XCTUnwrap(chains.first { $0.chainId == extra.chainId })
            let asset = AssetModel(
                id: extra.id,
                name: extra.name,
                symbol: extra.symbol,
                precision: extra.precision,
                icon: nil,
                price: nil,
                fiatDayChange: nil,
                currencyId: extra.currencyId,
                existentialDeposit: nil,
                color: nil,
                isUtility: false,
                isNative: false,
                staking: nil,
                purchaseProviders: nil,
                type: nil,
                ethereumType: nil,
                priceProvider: nil,
                coingeckoPriceId: nil
            )
            chain.assets.insert(asset)
            extraAssets.append(ChainAsset(chain: chain, asset: asset))
        }
        self.extraAssets = extraAssets
        catalog = chains.flatMap(\.chainAssets)
        byIdentifier = Dictionary(catalog.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })

        let rows = fixture.wallet.assetsVisibility.map { AssetVisibility(assetId: $0.assetId, hidden: $0.hidden) }
        if fixture.wallet.legacyTon {
            wallet = try MetaAccountModel(
                metaId: metaId,
                name: "Released native TON",
                substrateAccountId: nil,
                substrateCryptoType: CryptoType.ed25519.rawValue,
                substratePublicKey: nil,
                ethereumAddress: nil,
                ethereumPublicKey: nil,
                chainAccounts: [],
                assetKeysOrder: nil,
                canExportEthereumMnemonic: true,
                unusedChainIds: nil,
                selectedCurrency: Currency.defaultCurrency(),
                networkManagmentFilter: "-239",
                assetsVisibility: rows,
                hasBackup: false,
                favouriteChainIds: [],
                legacyTonAccount: LegacyNativeTonFixture.account()
            )
        } else {
            XCTAssertEqual(Set(fixture.wallet.accounts), ["substrate", "evm"])
            let generated = AccountGenerator.generateMetaAccount()
            wallet = MetaAccountModel(
                metaId: metaId,
                name: generated.name,
                substrateAccountId: generated.substrateAccountId,
                substrateCryptoType: generated.substrateCryptoType,
                substratePublicKey: generated.substratePublicKey,
                ethereumAddress: generated.ethereumAddress,
                ethereumPublicKey: generated.ethereumPublicKey,
                chainAccounts: [],
                assetKeysOrder: nil,
                canExportEthereumMnemonic: true,
                unusedChainIds: nil,
                selectedCurrency: Currency.defaultCurrency(),
                networkManagmentFilter: nil,
                assetsVisibility: rows,
                hasBackup: true,
                favouriteChainIds: []
            )
        }

        var accountInfos: [ChainAssetKey: AccountInfo?] = [:]
        for (identifier, planks) in fixture.balances {
            guard let chainAsset = byIdentifier[identifier],
                  let account = wallet.fetch(for: chainAsset.chain.accountRequest()),
                  let amount = BigUInt(planks) else {
                continue
            }
            accountInfos[chainAsset.uniqueKey(accountId: account.accountId)] = AccountInfo(
                nonce: 0,
                consumers: 0,
                providers: 0,
                data: AccountData(free: amount, reserved: 0, frozen: 0, flags: 0)
            )
        }
        self.accountInfos = accountInfos
    }

    func asset(_ identifier: String) -> ChainAsset? {
        byIdentifier[identifier]
    }

    func asset(byNetwork network: String, symbol: String) -> ChainAsset? {
        catalog.first { $0.chain.name == network && $0.asset.symbol == symbol }
    }

    func isFunded(_ chainAsset: ChainAsset) -> Bool {
        guard let account = wallet.fetch(for: chainAsset.chain.accountRequest()) else {
            return false
        }
        return (accountInfos[chainAsset.uniqueKey(accountId: account.accountId)] ?? nil)?.nonZero() == true
    }

    /// Writes what a TestFlight device holds before the upgrade: the first migration's marker and
    /// every stored preference.
    func applyTestFlightState() {
        guard fixture.firstMigrationMarker == true else {
            return
        }
        userDefaults.set(true, forKey: "asset.presentation.asset_key.migrated:\(wallet.metaId)")
        for (identifier, rawValue) in fixture.preferences ?? [:] {
            guard let chainAsset = byIdentifier[identifier], let preference = AssetPreference(rawValue: rawValue) else {
                continue
            }
            AssetVisibilityPreferenceStore.setPreference(
                preference,
                walletId: wallet.metaId,
                assetKey: chainAsset.assetKey,
                userDefaults: userDefaults
            )
        }
    }

    /// What `WalletAssetsObserverImpl.loadCompleteCatalog` runs after a complete catalog read.
    @discardableResult
    func migrate() -> [AssetKey] {
        AssetVisibilityPreferenceStore.migrateLegacyHides(
            wallet: wallet,
            chainAssets: catalog,
            catalogIsComplete: true,
            userDefaults: userDefaults
        ) + AssetVisibilityPreferenceStore.repairAutoShownTestnets(
            walletId: wallet.metaId,
            chainAssets: catalog,
            userDefaults: userDefaults
        )
    }

    func preference(_ chainAsset: ChainAsset) -> AssetPreference {
        AssetVisibilityPreferenceStore.preference(
            walletId: wallet.metaId,
            assetKey: chainAsset.assetKey,
            userDefaults: userDefaults
        )
    }

    func placement(for chainAsset: ChainAsset) -> PortfolioPlacement {
        PortfolioVisibilityContext(
            wallet: wallet,
            accountInfos: accountInfos,
            networkFilter: nil,
            userDefaults: userDefaults
        ).placement(for: chainAsset)
    }

    func visibleIdentifiers() -> [String] {
        let context = PortfolioVisibilityContext(
            wallet: wallet,
            accountInfos: accountInfos,
            networkFilter: nil,
            userDefaults: userDefaults
        )
        return catalog.filter { context.placement(for: $0) == .visible }.map(\.identifier)
    }

    func explicitPreferences() -> [AssetKey: AssetPreference] {
        var result: [AssetKey: AssetPreference] = [:]
        for chainAsset in catalog where preference(chainAsset) != .auto {
            result[chainAsset.assetKey] = preference(chainAsset)
        }
        return result
    }

    struct StoredState: Equatable {
        let preferences: [AssetKey: AssetPreference]
        let legacyZeroHidden: AssetKeySet
        let hiddenInPreviousVersion: AssetKeySet
    }

    func storedState() -> StoredState {
        StoredState(
            preferences: explicitPreferences(),
            legacyZeroHidden: AssetVisibilityPreferenceStore.legacyZeroHidden(walletId: wallet.metaId, userDefaults: userDefaults),
            hiddenInPreviousVersion: AssetVisibilityPreferenceStore.hiddenInPreviousVersion(
                walletId: wallet.metaId,
                userDefaults: userDefaults
            )
        )
    }

    /// Clears everything this scenario stored, for scenarios run against `.standard`.
    func removeStoredState() {
        for chainAsset in catalog {
            AssetVisibilityPreferenceStore.setPreference(
                .auto,
                walletId: wallet.metaId,
                assetKey: chainAsset.assetKey,
                userDefaults: userDefaults
            )
        }
        for prefix in [
            "asset.presentation.asset_key.migrated",
            "asset.presentation.asset_key.migrated.v2",
            "asset.presentation.testnet_shown_repair.v1",
            "asset.presentation.legacy_zero_hidden",
            "asset.presentation.hidden_in_previous_version"
        ] {
            userDefaults.removeObject(forKey: "\(prefix):\(wallet.metaId)")
        }
    }

    static func loadFixture(_ name: String) throws -> LegacyVisibilityFixture {
        let url = try XCTUnwrap(
            Bundle(for: LegacyVisibilityMigrationV2Tests.self).url(
                forResource: name,
                withExtension: "json",
                subdirectory: "LegacyVisibility"
            ),
            name
        )
        return try JSONDecoder().decode(LegacyVisibilityFixture.self, from: Data(contentsOf: url))
    }

    /// The reviewed registry snapshot decoded with the app's own parser, plus the app-owned networks.
    /// Decoded per scenario, because fixtures add jettons to the TON network.
    static func registryChains() throws -> [ChainModel] {
        let url = try XCTUnwrap(Bundle(for: LegacyVisibilityMigrationV2Tests.self).url(
            forResource: "chains_v13_20261009", withExtension: "json", subdirectory: "Registry"
        ))
        let data = try Data(contentsOf: url)
        let chains: [ChainModel]
        do {
            chains = try JSONDecoder().decode([ChainModel].self, from: data)
        } catch {
            chains = try JSONDecoder().decode(
                [ChainModel].self,
                from: ChainSyncService.coerceChainsPayloadForCompatibility(data)
            )
        }
        return chains + UniversalWalletRegistry.appOwnedProductionChains
    }
}
