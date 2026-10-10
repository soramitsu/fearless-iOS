import BigInt
import CryptoKit
import XCTest
@testable import fearless
import SSFModels

/// IOSUX-6: the one zero rule (root docs/portfolio-contract.md §4) with the iOS hide-while-zero
/// hint, testnets hidden by default and the account setup row for app-owned Bitcoin.
final class PortfolioVisibilityPolicyTests: XCTestCase {
    private static let registrySnapshotSha256 = "fa6f0e23cd87dfb3e5536980591dd22ae30e49bf59d04dc2a0b31fc53237ea66"
    private static let parityCasesSha256 = "aab5746a3bf2aa75d661266c75ebea37138cde8aacd426e08508c06d2e5daa81"

    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var cachedRegistryChains: [ChainModel]?

    override func setUp() {
        super.setUp()
        suiteName = "PortfolioVisibilityPolicyTests.\(UUID().uuidString)"
        userDefaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        userDefaults.removePersistentDomain(forName: suiteName)
        userDefaults = nil
        cachedRegistryChains = nil
        super.tearDown()
    }

    // MARK: - Truth table

    func testExplicitHiddenIsNeverDisplayed() {
        for balanceIsPositive in [false, true] {
            let input = PortfolioVisibilityInput(
                preference: .hidden,
                balanceIsPositive: balanceIsPositive,
                isListedZeroDefault: true,
                isPrimaryUtility: true,
                isFavouriteNetwork: true,
                offersAccountSetup: true
            )
            XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .hidden)
        }
    }

    func testExplicitShownVisibleAtZero() {
        let inputs = [
            PortfolioVisibilityInput(preference: .shown),
            PortfolioVisibilityInput(preference: .shown, isVerified: false),
            PortfolioVisibilityInput(preference: .shown, isTestnet: true),
            PortfolioVisibilityInput(preference: .shown, isSendVetoed: true, isLegacyZeroHidden: true)
        ]

        for input in inputs {
            XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .visible, "\(input)")
        }
    }

    func testExplicitShownWithoutAnAccountHasNoRow() {
        XCTAssertEqual(
            PortfolioVisibilityPolicy.placement(PortfolioVisibilityInput(preference: .shown, hasAccount: false)),
            .zeroCollapsed
        )
        XCTAssertEqual(
            PortfolioVisibilityPolicy.placement(
                PortfolioVisibilityInput(preference: .shown, hasAccount: false, offersAccountSetup: true)
            ),
            .visible
        )
    }

    func testFundedAutoAssetIsVisibleWhateverTheHints() {
        let input = PortfolioVisibilityInput(
            balanceIsPositive: true,
            hasAccount: true,
            isListedZeroDefault: false,
            isSendVetoed: true,
            isLegacyZeroHidden: true
        )

        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .visible)
    }

    func testTestnetAutoHiddenEvenIfRankedOrFunded() {
        for balanceIsPositive in [false, true] {
            let input = PortfolioVisibilityInput(
                balanceIsPositive: balanceIsPositive,
                isTestnet: true,
                isListedZeroDefault: true,
                isPrimaryUtility: true,
                isFavouriteNetwork: true
            )
            XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .hidden)
        }
    }

    func testOnlySelectedTestnetShowsHoldingsButIsNeverAZeroDefault() {
        var input = PortfolioVisibilityInput(
            balanceIsPositive: true,
            isTestnet: true,
            isOnlySelectedNetwork: true,
            isPrimaryUtility: true
        )
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .visible)

        input.balanceIsPositive = false
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .zeroCollapsed)
    }

    func testUnverifiedAutoHoldingIsDetectedAndNeverAZeroRow() {
        XCTAssertEqual(
            PortfolioVisibilityPolicy.placement(PortfolioVisibilityInput(balanceIsPositive: true, isVerified: false)),
            .detected
        )
        XCTAssertEqual(
            PortfolioVisibilityPolicy.placement(
                PortfolioVisibilityInput(isVerified: false, isListedZeroDefault: true, isPrimaryUtility: true)
            ),
            .zeroCollapsed
        )
    }

    func testListedZeroDefaultNeedsAnAccountAndNoVeto() {
        let listed = PortfolioVisibilityInput(isListedZeroDefault: true, isPrimaryUtility: true)
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(listed), .visible)

        var withoutAccount = listed
        withoutAccount.hasAccount = false
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(withoutAccount), .zeroCollapsed)

        var vetoed = listed
        vetoed.isSendVetoed = true
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(vetoed), .zeroCollapsed)
    }

    func testOtherZeroAssetsCollapse() {
        let input = PortfolioVisibilityInput(isListedZeroDefault: false, isPrimaryUtility: false, isFavouriteNetwork: true)

        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .zeroCollapsed)
    }

    func testPrimaryUtilityOfFavouriteOrOnlySelectedNetworkVisibleAtZero() {
        XCTAssertEqual(
            PortfolioVisibilityPolicy.placement(PortfolioVisibilityInput(isPrimaryUtility: true, isFavouriteNetwork: true)),
            .visible
        )
        XCTAssertEqual(
            PortfolioVisibilityPolicy.placement(PortfolioVisibilityInput(isOnlySelectedNetwork: true, isPrimaryUtility: true)),
            .visible
        )
        XCTAssertEqual(
            PortfolioVisibilityPolicy.placement(PortfolioVisibilityInput(isPrimaryUtility: true)),
            .zeroCollapsed
        )
    }

    func testLegacyZeroHiddenPinnedUtilityHiddenAtZeroVisibleWhenFunded() {
        var input = PortfolioVisibilityInput(
            isListedZeroDefault: true,
            isPrimaryUtility: true,
            isFavouriteNetwork: true,
            isLegacyZeroHidden: true
        )
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .zeroCollapsed)

        input.balanceIsPositive = true
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .visible)

        input.balanceIsPositive = false
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .zeroCollapsed, "back at zero, hidden again")
    }

    // MARK: - Context

    func testBitcoinAccountlessProducesSetupRow() throws {
        let wallet = AccountGenerator.generateMetaAccount()
        let bitcoin = try XCTUnwrap(UniversalWalletRegistry.bitcoinMainnetChainModel.chainAssets.first)

        let input = context(wallet: wallet).input(for: bitcoin)

        XCTAssertTrue(input.offersAccountSetup)
        XCTAssertFalse(input.hasAccount)
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .visible)

        let vetoed = context(wallet: wallet, sendVetoedChainIds: [bitcoin.chain.chainId])
        XCTAssertEqual(vetoed.placement(for: bitcoin), .zeroCollapsed, "a vetoed network never invites deposits")
    }

    func testProvisionedBitcoinAtZeroIsAListedZeroDefault() throws {
        let wallet = try UniversalWalletAccountProvisioning.addingBitcoinMainnetAccount(
            to: AccountGenerator.generateMetaAccount(),
            mnemonic: "legal winner thank year wave sausage worth useful legal winner thank yellow"
        )
        let bitcoin = try XCTUnwrap(UniversalWalletRegistry.bitcoinMainnetChainModel.chainAssets.first)

        let input = context(wallet: wallet).input(for: bitcoin)

        XCTAssertFalse(input.offersAccountSetup)
        XCTAssertTrue(input.isListedZeroDefault)
        XCTAssertEqual(PortfolioVisibilityPolicy.placement(input), .visible)
    }

    func testTairaAccountlessDoesNotProduceSetupRow() throws {
        let wallet = AccountGenerator.generateMetaAccount()
        let taira = try XCTUnwrap(UniversalWalletRegistry.tairaChainModel.chainAssets.first)

        XCTAssertEqual(context(wallet: wallet).placement(for: taira), .hidden)

        AssetVisibilityPreferenceStore.setPreference(
            .shown,
            walletId: wallet.metaId,
            assetKey: taira.assetKey,
            userDefaults: userDefaults
        )
        XCTAssertEqual(context(wallet: wallet).placement(for: taira), .visible, "Manage › Testnets shows it again")
    }

    func testProvisionedTairaIsHiddenUntilShown() throws {
        let wallet = try UniversalWalletAccountProvisioning.addingTairaTestnetAccount(
            to: AccountGenerator.generateMetaAccount(),
            mnemonic: "legal winner thank year wave sausage worth useful legal winner thank yellow"
        )
        let taira = try XCTUnwrap(UniversalWalletRegistry.tairaChainModel.chainAssets.first)
        let funded = balances(wallet: wallet, values: [taira: (free: 10, reserved: 0)])

        XCTAssertEqual(context(wallet: wallet).placement(for: taira), .hidden)
        XCTAssertEqual(context(wallet: wallet, accountInfos: funded).placement(for: taira), .hidden)
        XCTAssertEqual(
            context(wallet: wallet, accountInfos: funded, networkFilter: .chain(taira.chain.chainId)).placement(for: taira),
            .visible
        )
    }

    func testReservedOnlyBalanceCountsAsHolding() {
        let chain = makeChain(name: "Staking", rank: nil)
        let asset = makeChainAsset(chain: chain, id: "bonded", symbol: "BND")
        let wallet = AccountGenerator.generateMetaAccount()
        let reservedOnly = balances(wallet: wallet, values: [asset: (free: 0, reserved: 5)])

        XCTAssertEqual(context(wallet: wallet, accountInfos: reservedOnly).placement(for: asset), .visible)
        XCTAssertEqual(context(wallet: wallet).placement(for: asset), .zeroCollapsed)
    }

    func testLegacyHintReachesThePolicyThroughTheStore() {
        let chain = makeChain(name: "Hinted", rank: 3)
        let asset = makeChainAsset(chain: chain, id: "native", symbol: "NAT", isUtility: true, isNative: true)
        let wallet = AccountGenerator.generateMetaAccount().replacingAssetsVisibility([
            AssetVisibility(assetId: asset.identifier, hidden: true)
        ])
        let fallbackZeroDefaults = PortfolioZeroDefaultList(entries: [])

        XCTAssertEqual(context(wallet: wallet, zeroDefaults: fallbackZeroDefaults).placement(for: asset), .visible)

        AssetVisibilityPreferenceStore.migrateLegacyHides(
            wallet: wallet,
            chainAssets: [asset],
            catalogIsComplete: true,
            userDefaults: userDefaults
        )

        XCTAssertEqual(context(wallet: wallet, zeroDefaults: fallbackZeroDefaults).placement(for: asset), .zeroCollapsed)
        let funded = balances(wallet: wallet, values: [asset: (free: 1, reserved: 0)])
        XCTAssertEqual(
            context(wallet: wallet, accountInfos: funded, zeroDefaults: fallbackZeroDefaults).placement(for: asset),
            .visible
        )
    }

    func testComputedFallbackWhenTheZeroListIsUnavailable() {
        let wallet = AccountGenerator.generateMetaAccount()
        let ranked = makeChainAsset(chain: makeChain(name: "Ranked", rank: 4), id: "r", symbol: "RNK", isUtility: true)
        let unranked = makeChainAsset(chain: makeChain(name: "Unranked"), id: "u", symbol: "UNR", isUtility: true)
        let rankedTestnet = makeChainAsset(
            chain: makeChain(name: "Ranked test", rank: 5, options: [.testnet]),
            id: "t",
            symbol: "TST",
            isUtility: true
        )
        let fallback = context(wallet: wallet, zeroDefaults: PortfolioZeroDefaultList(entries: []))
        let bundled = context(wallet: wallet)

        XCTAssertEqual(fallback.placement(for: ranked), .visible)
        XCTAssertEqual(fallback.placement(for: unranked), .zeroCollapsed)
        XCTAssertEqual(fallback.placement(for: rankedTestnet), .hidden)
        XCTAssertEqual(bundled.placement(for: ranked), .zeroCollapsed, "with the list loaded only listed assets are zero defaults")
    }

    func testPrimaryUtilityPrefersListedAssetThenNativeThenLowestId() throws {
        let xLayer = try XCTUnwrap(try registryChains().first { $0.name == "X Layer Mainnet" })
        let utilitySymbols = xLayer.assets.filter(\.isUtility).map { $0.symbol.lowercased() }
        XCTAssertTrue(Set(utilitySymbols).isSuperset(of: ["okb", "wokb"]), "\(utilitySymbols)")

        let primary = try XCTUnwrap(PortfolioVisibilityPolicy.primaryUtilityAssetId(of: xLayer, zeroDefaults: .bundled))
        XCTAssertEqual(xLayer.assets.first { $0.id == primary }?.symbol.lowercased(), "okb")

        let chain = makeChain(name: "Two utilities")
        _ = makeChainAsset(chain: chain, id: "b-native", symbol: "NAT", isUtility: true, isNative: true)
        _ = makeChainAsset(chain: chain, id: "a-wrapped", symbol: "WNAT", isUtility: true)
        _ = makeChainAsset(chain: chain, id: "0-token", symbol: "TOK")
        XCTAssertEqual(PortfolioVisibilityPolicy.primaryUtilityAssetId(of: chain, zeroDefaults: .bundled), "b-native")

        let nativeOnly = makeChain(name: "Native only")
        _ = makeChainAsset(chain: nativeOnly, id: "z-native", symbol: "ZN", isNative: true)
        _ = makeChainAsset(chain: nativeOnly, id: "y-native", symbol: "YN", isNative: true)
        XCTAssertEqual(PortfolioVisibilityPolicy.primaryUtilityAssetId(of: nativeOnly, zeroDefaults: .bundled), "y-native")
    }

    /// Contract §10: the zero-default golden cases reproduced with the app's real visibility code over
    /// the reviewed registry snapshot (Solana is not part of the iOS registry snapshot).
    func testZeroDefaultParityCasesThroughThePolicy() throws {
        let data = try Data(contentsOf: XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "parity-cases.v1", withExtension: "json", subdirectory: "Registry")
        ))
        XCTAssertEqual(sha256(data), Self.parityCasesSha256)

        struct ParityCases: Decodable {
            struct ZeroDefaultCase: Decodable {
                let id: String
                let accounts: [String]
                let sendPausedChainIds: [String]?
                let expected: [String]
            }

            let zeroDefaults: [ZeroDefaultCase]
        }

        let chainAssets = try registryChains().flatMap(\.chainAssets)
        let zeroDefaults = PortfolioZeroDefaultList.bundled
        let testnets = PortfolioTestnetChainList.bundled
        let familyByEcosystem = ["substrate": "substrate", "evm": "evm", "ton": "ton", "bitcoin": "bitcoin", "solana": "solana", "iroha": "iroha"]
        var primaryIds: [ChainModel.Id: AssetModel.Id?] = [:]

        for parityCase in try JSONDecoder().decode(ParityCases.self, from: data).zeroDefaults {
            let vetoed = Set(parityCase.sendPausedChainIds ?? [])
            let visible = chainAssets.filter { chainAsset in
                let chain = chainAsset.chain
                if primaryIds[chain.chainId] == nil {
                    primaryIds[chain.chainId] = PortfolioVisibilityPolicy.primaryUtilityAssetId(
                        of: chain,
                        zeroDefaults: zeroDefaults
                    )
                }
                let family = familyByEcosystem[AssetKey.ecosystem(for: chain)]
                let input = PortfolioVisibilityInput(
                    isTestnet: testnets.isTestnet(chain),
                    hasAccount: family.map(parityCase.accounts.contains) ?? false,
                    isListedZeroDefault: zeroDefaults.contains(chainAsset),
                    isPrimaryUtility: primaryIds[chain.chainId] == chainAsset.asset.id,
                    isSendVetoed: vetoed.contains(chain.chainId)
                )
                return PortfolioVisibilityPolicy.placement(input) == .visible
            }

            let labels = Set(visible.map { "\($0.asset.symbol)@\($0.chain.name)" })
            let expected = Set(parityCase.expected.filter { $0 != "SOL@Solana" })
            XCTAssertEqual(labels, expected, parityCase.id)
        }
    }

    // MARK: - Helpers

    private func context(
        wallet: MetaAccountModel,
        accountInfos: [ChainAssetKey: AccountInfo?] = [:],
        networkFilter: NetworkManagmentFilter? = nil,
        zeroDefaults: PortfolioZeroDefaultList = .bundled,
        sendVetoedChainIds: Set<ChainModel.Id> = []
    ) -> PortfolioVisibilityContext {
        PortfolioVisibilityContext(
            wallet: wallet,
            accountInfos: accountInfos,
            networkFilter: networkFilter,
            zeroDefaults: zeroDefaults,
            testnets: .bundled,
            sendVetoedChainIds: sendVetoedChainIds,
            userDefaults: userDefaults
        )
    }

    private func balances(
        wallet: MetaAccountModel,
        values: [ChainAsset: (free: UInt64, reserved: UInt64)]
    ) -> [ChainAssetKey: AccountInfo?] {
        Dictionary(uniqueKeysWithValues: values.compactMap { chainAsset, value in
            guard let accountId = wallet.fetch(for: chainAsset.chain.accountRequest())?.accountId else {
                return nil
            }
            return (
                chainAsset.uniqueKey(accountId: accountId),
                AccountInfo(
                    nonce: 0,
                    consumers: 0,
                    providers: 0,
                    data: AccountData(free: BigUInt(value.free), reserved: BigUInt(value.reserved), frozen: 0, flags: 0)
                )
            )
        })
    }

    private func makeChain(name: String, rank: UInt16? = nil, options: [ChainOptions]? = nil) -> ChainModel {
        ChainModel(
            rank: rank,
            disabled: false,
            chainId: UUID().uuidString.lowercased(),
            parentId: nil,
            paraId: nil,
            name: name,
            xcm: nil,
            nodes: [],
            addressPrefix: 42,
            types: nil,
            icon: nil,
            options: options,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeChainAsset(
        chain: ChainModel,
        id: String,
        symbol: String,
        isUtility: Bool = false,
        isNative: Bool = false
    ) -> ChainAsset {
        let asset = AssetModel(
            id: id,
            name: symbol,
            symbol: symbol,
            precision: 0,
            icon: nil,
            price: nil,
            fiatDayChange: nil,
            currencyId: id,
            existentialDeposit: nil,
            color: nil,
            isUtility: isUtility,
            isNative: isNative,
            staking: nil,
            purchaseProviders: nil,
            type: nil,
            ethereumType: nil,
            priceProvider: nil,
            coingeckoPriceId: nil
        )
        chain.assets.insert(asset)
        return ChainAsset(chain: chain, asset: asset)
    }

    /// The reviewed registry snapshot decoded with the app's own parser, plus the networks the
    /// app merges in at runtime.
    private func registryChains() throws -> [ChainModel] {
        if let cachedRegistryChains {
            return cachedRegistryChains
        }

        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "chains_v13_20261009", withExtension: "json", subdirectory: "Registry"
        ))
        let data = try Data(contentsOf: url)
        XCTAssertEqual(sha256(data), Self.registrySnapshotSha256)

        let chains: [ChainModel]
        do {
            chains = try JSONDecoder().decode([ChainModel].self, from: data)
        } catch {
            chains = try JSONDecoder().decode(
                [ChainModel].self,
                from: ChainSyncService.coerceChainsPayloadForCompatibility(data)
            )
        }
        let result = chains + UniversalWalletRegistry.appOwnedProductionChains
        cachedRegistryChains = result
        return result
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
