import CryptoKit
import IrohaCrypto
import RobinHood
import TonSwift
import Foundation
import HTTPTypes
import OpenAPIRuntime
import TonAPI
import XCTest
@testable import fearless
import SSFModels
import SSFStorageQueryKit
import SSFUtils
import SSFRuntimeCodingService
import BigInt

private func makeIrohaTestHistoryEndpoint(_ baseURL: String) -> ChainModel.BlockExplorer {
    guard let url = URL(string: baseURL),
          let endpoint = ChainModel.BlockExplorer(type: "sora", url: url)
    else {
        preconditionFailure("Iroha test history endpoint failed to materialize")
    }

    return endpoint
}

final class TonChainSelectionTests: XCTestCase {
    func testSelectedChainIdReturnsTestnetWhenEnabled() {
        let chainId = TonChainSelection.selectedChainId(isTestnetEnabled: true)

        XCTAssertEqual(chainId, "-3")
    }

    func testSelectedChainIdReturnsMainnetWhenDisabled() {
        let chainId = TonChainSelection.selectedChainId(isTestnetEnabled: false)

        XCTAssertEqual(chainId, "-239")
    }

    func testReleaseEnvironment_whenAnOldDebugMenuStoredTestnet_thenStaysOnMainnet() {
        let storedTestnet = LocalListToggle.tonEnv.toggle()
        XCTAssertTrue(storedTestnet.storageValue)

        let release = LocalToggleService.tonEnvironment(stored: storedTestnet, honorsStoredValue: false)
        let development = LocalToggleService.tonEnvironment(stored: storedTestnet, honorsStoredValue: true)

        XCTAssertFalse(release.storageValue)
        XCTAssertEqual(
            TonChainSelection.selectedChainId(isTestnetEnabled: release.storageValue),
            TonChainSelection.mainnetChainId
        )
        XCTAssertTrue(development.storageValue)
        XCTAssertFalse(LocalToggleService.tonEnvironment(stored: nil, honorsStoredValue: true).storageValue)
    }

    func testMatchesSelectedEnvironmentReturnsTrueForTestnetChainWhenEnabled() {
        let chain = makeChain(options: [.testnet])

        XCTAssertTrue(TonChainSelection.matchesSelectedEnvironment(chain: chain, isTestnetEnabled: true))
    }

    func testMatchesSelectedEnvironmentReturnsFalseForMainnetChainWhenEnabled() {
        let chain = makeChain(options: nil)

        XCTAssertFalse(TonChainSelection.matchesSelectedEnvironment(chain: chain, isTestnetEnabled: true))
    }

    private func makeChain(options: [ChainOptions]?) -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "wss://ton.node.test")!,
            name: "TON Node",
            apikey: nil
        )

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: "ton-test-chain",
            parentId: nil,
            paraId: nil,
            name: "Ton Test",
            xcm: nil,
            nodes: Set([node]),
            addressPrefix: 0,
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
}

final class TonCompatibilityTests: XCTestCase {
    func testTonCompatibilityChainDetectionByExplorerURL() {
        let chain = makeTonCompatibilityChain(
            name: "Any Name",
            chainId: "custom-chain",
            nodeURL: URL(string: "wss://node.example.com")!,
            explorerURL: URL(string: "https://tonviewer.com/address/abc")!
        )

        XCTAssertTrue(chain.isTonCompatibilityChain)
    }

    func testTonCompatibilityChainDetectionByNodeURL() {
        let chain = makeTonCompatibilityChain(
            name: "Any Name",
            chainId: "custom-chain",
            nodeURL: URL(string: "wss://rpc.ton.org")!,
            explorerURL: URL(string: "https://explorer.example.com/address/abc")!
        )

        XCTAssertTrue(chain.isTonCompatibilityChain)
    }

    func testTonCompatibilityChainDetectionByCanonicalIdWithoutMetadataHints() {
        let canonicalIds = [
            TonChainSelection.mainnetChainId,
            TonChainSelection.testnetChainId,
            UniversalWalletRegistry.tonMainnetRegistryEntry.id,
            UniversalWalletRegistry.tonMainnetRegistryEntry.chainId,
            "ton-testnet",
            "ton:testnet"
        ]

        for chainId in canonicalIds {
            let chain = makeTonCompatibilityChain(
                name: "Neutral Chain",
                chainId: chainId,
                nodeURL: URL(string: "wss://rpc.example.com")!,
                explorerURL: URL(string: "https://explorer.example.com/address/abc")!
            )

            XCTAssertTrue(chain.isTonCompatibilityChain, chainId)
        }
    }

    func testTonCompatibilityChainDetectionReturnsFalseForNonTonChain() {
        let nonTonChains = [
            makeTonCompatibilityChain(
                name: "Polkadot",
                chainId: "polkadot-mainnet",
                nodeURL: URL(string: "wss://rpc.polkadot.io")!,
                explorerURL: URL(string: "https://polkadot.subscan.io")!
            ),
            makeTonCompatibilityChain(
                name: "Proton Network",
                chainId: "proton-mainnet",
                nodeURL: URL(string: "wss://button.example.com")!,
                explorerURL: URL(string: "https://tonviewer.com.attacker.invalid/address/abc")!
            ),
            makeTonCompatibilityChain(
                name: "Button Chain",
                chainId: "custom-ton-like",
                nodeURL: URL(string: "wss://nottonapi.io.attacker.invalid")!,
                explorerURL: URL(string: "https://nottonviewer.example.com/address/abc")!
            )
        ]

        for chain in nonTonChains {
            XCTAssertFalse(chain.isTonCompatibilityChain, chain.chainId)
        }
    }

    func testTonAssetTypeMapsNormal() {
        let type: SubstrateAssetType? = .normal

        XCTAssertEqual(type.tonAssetType, .normal)
    }

    func testTonAssetTypeMapsJettonForNonNormalType() {
        let type: SubstrateAssetType? = .ormlAsset

        XCTAssertEqual(type.tonAssetType, .jetton)
    }

    func testTonAssetTypeMapsNoneForMissingType() {
        let type: SubstrateAssetType? = nil

        XCTAssertEqual(type.tonAssetType, .none)
    }

    func testDataTailReturnsSuffixWhenDataIsLongerThanLength() {
        let data = Data([0x01, 0x02, 0x03, 0x04])

        XCTAssertEqual(data.tail(2), Data([0x03, 0x04]))
    }

    func testDataTailReturnsOriginalDataWhenLengthExceedsCount() {
        let data = Data([0xAA, 0xBB])

        XCTAssertEqual(data.tail(8), data)
    }

    private func makeTonCompatibilityChain(
        name: String,
        chainId: String,
        nodeURL: URL,
        explorerURL: URL
    ) -> ChainModel {
        let node = ChainNodeModel(
            url: nodeURL,
            name: "Node",
            apikey: nil
        )

        let explorers = [
            ChainModel.ExternalApiExplorer(
                type: .unknown,
                types: [],
                url: explorerURL.absoluteString
            )
        ]

        let externalApi = ChainModel.ExternalApiSet(
            staking: nil,
            history: nil,
            crowdloans: nil,
            explorers: explorers,
            pricing: nil
        )

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: name,
            xcm: nil,
            nodes: Set([node]),
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: externalApi,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }
}

final class TonRemoteBalanceFetchingParsingTests: XCTestCase {
    func testParseFiatDayChangePercentStripsPercentSign() {
        let value = TonRemoteBalanceFetchingImpl.parseFiatDayChangePercent("4.25%")

        XCTAssertEqual(value, Decimal(string: "4.25"))
    }

    func testParseFiatDayChangePercentNormalizesUnicodeMinusSign() {
        let value = TonRemoteBalanceFetchingImpl.parseFiatDayChangePercent("−1.75%")

        XCTAssertEqual(value, Decimal(string: "-1.75"))
    }

    func testParseFiatDayChangePercentDefaultsToZeroForInvalidInput() {
        let value = TonRemoteBalanceFetchingImpl.parseFiatDayChangePercent("n/a")

        XCTAssertEqual(value, .zero)
    }

    func testSuccessfulJettonResponseZerosKnownOmissionsWithoutTouchingReturnedMaster() {
        let chain = makeChain()
        let returned = makeJetton(id: "master-returned", chain: chain)
        let omitted = makeJetton(id: "master-omitted", chain: chain)

        let reconciled = TonRemoteBalanceFetchingImpl.reconcileKnownJettons(
            known: [returned, omitted],
            fetched: [(returned, AccountInfo(ethBalance: BigUInt(42)))]
        )
        let values = Dictionary(uniqueKeysWithValues: reconciled.map {
            ($0.0.assetKey, $0.1.data.sendAvailable)
        })

        XCTAssertEqual(values[returned.assetKey], BigUInt(42))
        XCTAssertEqual(values[omitted.assetKey], .zero)
    }

    func testJettonReconciliationDoesNotMergeSameSymbolMasters() {
        let chain = makeChain()
        let first = makeJetton(id: "master-a", chain: chain)
        let second = makeJetton(id: "master-b", chain: chain)

        let reconciled = TonRemoteBalanceFetchingImpl.reconcileKnownJettons(
            known: [first, second],
            fetched: [(first, AccountInfo(ethBalance: BigUInt(7)))]
        )

        XCTAssertEqual(Set(reconciled.map { $0.0.assetKey }), Set([first.assetKey, second.assetKey]))
        XCTAssertEqual(
            reconciled.first { $0.0.assetKey == second.assetKey }?.1.data.sendAvailable,
            .zero
        )
    }

    func testLegacyOwnerWalletAliasKeepsBalanceAndMasterDuplicateIsZero() throws {
        let chain = makeChain()
        let master = try TonSwift.Address.parse("0:" + String(repeating: "11", count: 32))
        let ownerWallet = try TonSwift.Address.parse("0:" + String(repeating: "22", count: 32))
        let legacy = makeJetton(id: ownerWallet.toRaw(), chain: chain)
        let modern = makeJetton(id: master.toRaw(), chain: chain)
        let preferred = try XCTUnwrap(TonRemoteBalanceFetchingImpl.preferredKnownJetton(
            known: [modern, legacy], master: master, wallet: ownerWallet
        ))
        let result = TonRemoteBalanceFetchingImpl.reconcileKnownJettons(
            known: [modern, legacy], fetched: [(preferred, AccountInfo(ethBalance: BigUInt(42)))]
        )
        XCTAssertEqual(preferred.assetKey, legacy.assetKey)
        XCTAssertEqual(result.first { $0.0.assetKey == modern.assetKey }?.1.data.sendAvailable, .zero)
        XCTAssertEqual(result.reduce(BigUInt.zero) { $0 + $1.1.data.sendAvailable }, BigUInt(42))
    }

    func testOtherOwnerDoesNotInheritPreviousOwnersJettonWalletAlias() throws {
        let chain = makeChain()
        let master = try TonSwift.Address.parse("0:" + String(repeating: "11", count: 32))
        let oldWallet = try TonSwift.Address.parse("0:" + String(repeating: "22", count: 32))
        let newWallet = try TonSwift.Address.parse("0:" + String(repeating: "33", count: 32))
        let legacy = makeJetton(id: oldWallet.toRaw(), chain: chain)
        let modern = makeJetton(id: master.toRaw(), chain: chain)
        XCTAssertNil(TonRemoteBalanceFetchingImpl.preferredKnownJetton(known: [legacy], master: master, wallet: newWallet))
        XCTAssertEqual(TonRemoteBalanceFetchingImpl.preferredKnownJetton(
            known: [legacy, modern], master: master, wallet: newWallet
        )?.assetKey, modern.assetKey)
    }

    func testFriendlyAddressAliasesRetainExistingIdentifierAndSelectionIsStable() throws {
        let chain = makeChain()
        let master = try TonSwift.Address.parse("0:" + String(repeating: "11", count: 32))
        let wallet = try TonSwift.Address.parse("0:" + String(repeating: "22", count: 32))
        let friendly = makeJetton(id: wallet.toFriendly().toString(), chain: chain)
        let raw = makeJetton(id: wallet.toRaw(), chain: chain)
        XCTAssertEqual(TonRemoteBalanceFetchingImpl.preferredKnownJetton(
            known: [friendly], master: master, wallet: wallet
        )?.assetKey, friendly.assetKey)
        let first = TonRemoteBalanceFetchingImpl.preferredKnownJetton(known: [friendly, raw], master: master, wallet: wallet)
        let second = TonRemoteBalanceFetchingImpl.preferredKnownJetton(known: [raw, friendly], master: master, wallet: wallet)
        XCTAssertEqual(first?.assetKey, second?.assetKey)
    }

    private func makeChain() -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: "ton:mainnet",
            parentId: nil,
            paraId: nil,
            name: "TON",
            assets: [],
            xcm: nil,
            nodes: [],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeJetton(id: String, chain: ChainModel) -> ChainAsset {
        ChainAsset(
            chain: chain,
            asset: AssetModel(
                id: id,
                name: "Same symbol Jetton",
                symbol: "SAME",
                precision: 9,
                currencyId: id,
                isUtility: false,
                isNative: false,
                type: .xcm
            )
        )
    }
}

final class AccountInfoRemoteServiceTests: XCTestCase {
    func testFetchAccountInfosDelegatesTonChainToTonRemoteService() async throws {
        let chain = makeTonLikeChain()
        let wallet = AccountGenerator.generateMetaAccount()
        let ethereumFetching = AccountInfoFetchingStub()
        let tonService = AccountInfoRemoteServiceStub()
        let storagePerformer = StorageRequestPerformerStub()
        let service = AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: ethereumFetching,
            tonRemoteBalanceFetching: tonService,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertEqual(result, tonService.fetchInfosResult)
        XCTAssertEqual(tonService.fetchInfosInvocations, 1)
        XCTAssertEqual(ethereumFetching.fetchManyInvocations, 0)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfosDelegatesEthereumChainToEthereumFetcher() async throws {
        let asset = AssetModel(
            id: "0x01",
            name: "Unit ETH",
            symbol: "UETH",
            precision: 18,
            isUtility: false,
            isNative: true,
            ethereumType: .normal
        )
        let chain = makeEthereumChain(with: asset)
        let wallet = AccountGenerator.generateMetaAccount()
        let ethereumFetching = AccountInfoFetchingStub()
        let tonService = AccountInfoRemoteServiceStub()
        let storagePerformer = StorageRequestPerformerStub()
        let service = AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: ethereumFetching,
            tonRemoteBalanceFetching: tonService,
            storagePerformer: storagePerformer
        )

        let expectedMap: [ChainAsset: AccountInfo?] = Dictionary(
            uniqueKeysWithValues: chain.chainAssets.map { ($0, nil) }
        )
        ethereumFetching.fetchManyResult = expectedMap

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertEqual(result.count, expectedMap.count)
        XCTAssertEqual(ethereumFetching.fetchManyInvocations, 1)
        XCTAssertEqual(tonService.fetchInfosInvocations, 0)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testEthereumScanThatCouldNotReadEveryBalanceFailsWithTheBalancesItRead() async throws {
        let ether = AssetModel(
            id: "0x01", name: "Unit ETH", symbol: "UETH", precision: 18, isUtility: true, isNative: true, ethereumType: .normal
        )
        let token = AssetModel(
            id: "0x02", name: "Unit token", symbol: "UTKN", precision: 18, isUtility: false, isNative: false, ethereumType: .erc20
        )
        let unlisted = AssetModel(
            id: "0x03", name: "Unit other", symbol: "UOTH", precision: 18, isUtility: false, isNative: false, ethereumType: nil
        )
        let chain = makeEthereumChain(with: ether, token, unlisted)
        let etherAsset = ChainAsset(chain: chain, asset: ether)
        let tokenAsset = ChainAsset(chain: chain, asset: token)
        let unlistedAsset = ChainAsset(chain: chain, asset: unlisted)
        let ethereumFetching = AccountInfoFetchingStub()
        // The token's read failed, so the fetcher left it out; the asset with nothing to read has no balance.
        ethereumFetching.fetchManyResult = [etherAsset: AccountInfo(ethBalance: 5), unlistedAsset: nil]
        let service = AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: ethereumFetching,
            storagePerformer: StorageRequestPerformerStub()
        )

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: AccountGenerator.generateMetaAccount())
            XCTFail("A scan that could not read every balance has failed")
        } catch let error as IncompleteAccountInfosError {
            XCTAssertEqual(error.accountInfos.count, 2)
            XCTAssertEqual((error.accountInfos[etherAsset.chainAssetId] ?? nil)?.data.free, 5)
            XCTAssertTrue(error.accountInfos.keys.contains(unlistedAsset.chainAssetId))
            XCTAssertNil(error.accountInfos[unlistedAsset.chainAssetId] ?? nil)
            XCTAssertEqual(error.unreadChainAssetIds, [tokenAsset.chainAssetId])
        }
    }

    func testEthereumScanThatReadNothingFailsWithNoBalance() async throws {
        let ether = AssetModel(
            id: "0x01", name: "Unit ETH", symbol: "UETH", precision: 18, isUtility: true, isNative: true, ethereumType: .normal
        )
        let chain = makeEthereumChain(with: ether)
        let service = AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: AccountInfoFetchingStub(),
            storagePerformer: StorageRequestPerformerStub()
        )

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: AccountGenerator.generateMetaAccount())
            XCTFail("A network with no working node has no balance to report")
        } catch let error as IncompleteAccountInfosError {
            XCTAssertTrue(error.accountInfos.isEmpty)
            XCTAssertEqual(error.unreadChainAssetIds, Set(chain.chainAssets.map(\.chainAssetId)))
        }
    }

    func testFetchAccountInfosThrowsWhenTonServiceMissingForTonCompatibilityChain() async {
        let chain = makeTonLikeChain()
        let wallet = AccountGenerator.generateMetaAccount()
        let ethereumFetching = AccountInfoFetchingStub()
        let storagePerformer = StorageRequestPerformerStub()
        let service = AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: ethereumFetching,
            tonRemoteBalanceFetching: nil,
            storagePerformer: storagePerformer
        )

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("Expected TON service missing error")
        } catch {
            XCTAssertTrue(String(describing: error).contains("TON remote fetching unavailable"))
        }

        XCTAssertEqual(ethereumFetching.fetchManyInvocations, 0)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfoUsesEquilibriumRequestForGenshiroChain() async throws {
        let chain = makeGenshiroLikeChain()
        let chainAsset = try XCTUnwrap(chain.chainAssets.first)
        let wallet = AccountGenerator.generateMetaAccount()
        let ethereumFetching = AccountInfoFetchingStub()
        let tonService = AccountInfoRemoteServiceStub()
        let storagePerformer = StorageRequestPerformerStub()
        let service = AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: ethereumFetching,
            tonRemoteBalanceFetching: tonService,
            storagePerformer: storagePerformer
        )

        _ = try await service.fetchAccountInfo(for: chainAsset, wallet: wallet)

        XCTAssertEqual(storagePerformer.performMixInvocations, 1)
        let requestTypeName = String(describing: type(of: try XCTUnwrap(storagePerformer.lastMixRequests.first)))
        XCTAssertEqual(requestTypeName, String(describing: EquilibriumAccountInfotorageRequest.self))
    }

    func testFetchAccountInfosMapsBitcoinBalanceWithoutSubstrateStorage() async throws {
        let chain = makeBitcoinChain(historyBaseURL: "https://blockstream.info/api/")
        let wallet = try walletWithBitcoinAccount(chainId: chain.chainId)
        let bitcoinSync = BitcoinBalanceSyncStub(result: bitcoinBalanceResult(totalSats: 125_000))
        let descriptor = try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: Self.mnemonic, network: .mainnet)
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            bitcoinBalanceSync: bitcoinSync,
            bitcoinDescriptor: descriptor,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        // Refresh scans from the public descriptor and never asks for the phrase.
        XCTAssertEqual(bitcoinSync.invocations.count, 0)
        XCTAssertEqual(bitcoinSync.descriptorInvocations.count, 1)
        XCTAssertEqual(bitcoinSync.descriptorInvocations.first?.descriptor, descriptor)
        XCTAssertEqual(bitcoinSync.descriptorInvocations.first?.descriptor.network, .mainnet)
        XCTAssertEqual(
            bitcoinSync.descriptorInvocations.first?.baseURL,
            UniversalWalletRegistry.bitcoinMainnetIndexerBaseURL.absoluteString
        )
        XCTAssertEqual(
            bitcoinSync.descriptorInvocations.first?.gapLimit,
            UniversalWalletRegistry.bitcoinMainnet.defaultGapLimit
        )
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)

        let nativeInfo = try XCTUnwrap(result[Self.btcAsset.chainAssetId(chainId: chain.chainId)] ?? nil)
        XCTAssertEqual(nativeInfo.data.free, BigUInt(125_000))
    }

    func testFetchAccountInfoReturnsSingleBitcoinBalance() async throws {
        let chain = makeBitcoinChain()
        let chainAsset = ChainAsset(chain: chain, asset: Self.btcAsset)
        let wallet = try walletWithBitcoinAccount(chainId: chain.chainId)
        let bitcoinSync = BitcoinBalanceSyncStub(result: bitcoinBalanceResult(totalSats: 50001))
        let service = makeAccountInfoRemoteService(
            bitcoinBalanceSync: bitcoinSync,
            bitcoinDescriptor: try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: Self.mnemonic)
        )

        let result = try await service.fetchAccountInfo(for: chainAsset, wallet: wallet)

        XCTAssertEqual(bitcoinSync.descriptorInvocations.count, 1)
        XCTAssertEqual(result?.data.free, BigUInt(50_001))
    }

    func testFetchAccountInfosUsesBitcoinTestnetNetwork() async throws {
        let chain = makeBitcoinChain(chainId: UniversalWalletRegistry.bitcoinTestnet.chainId)
        let wallet = try walletWithBitcoinAccount(chainId: chain.chainId, network: .testnet)
        let bitcoinSync = BitcoinBalanceSyncStub(result: bitcoinBalanceResult(totalSats: 7))
        let service = makeAccountInfoRemoteService(
            bitcoinBalanceSync: bitcoinSync,
            bitcoinDescriptor: try BitcoinKeyDerivation.deriveAccountDescriptor(
                mnemonic: Self.mnemonic,
                network: .testnet
            )
        )

        _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertEqual(bitcoinSync.descriptorInvocations.first?.descriptor.network, .testnet)
        XCTAssertEqual(
            bitcoinSync.descriptorInvocations.first?.gapLimit,
            UniversalWalletRegistry.bitcoinTestnet.defaultGapLimit
        )
    }

    func testFetchAccountInfosUsesLimitedDirectAddressCoverageWithoutDescriptor() async throws {
        let chain = makeBitcoinChain()
        let wallet = try walletWithBitcoinAccount(chainId: chain.chainId)
        let bitcoinSync = BitcoinBalanceSyncStub(result: bitcoinBalanceResult(totalSats: 1))
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            bitcoinBalanceSync: bitcoinSync,
            bitcoinDescriptor: nil,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        let nativeInfo = try XCTUnwrap(result[Self.btcAsset.chainAssetId(chainId: chain.chainId)] ?? nil)
        XCTAssertEqual(nativeInfo.data.free, BigUInt(1))
        XCTAssertEqual(bitcoinSync.invocations.count, 0)
        XCTAssertEqual(bitcoinSync.descriptorInvocations.count, 0)
        XCTAssertEqual(bitcoinSync.addressInvocations.count, 1)
        XCTAssertEqual(bitcoinSync.addressInvocations.first?.network, .mainnet)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfosFailsClosedWhenBitcoinIndexerFails() async throws {
        let chain = makeBitcoinChain()
        let wallet = try walletWithBitcoinAccount(chainId: chain.chainId)
        let bitcoinSync = BitcoinBalanceSyncStub(error: TestError.indexerUnavailable)
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            bitcoinBalanceSync: bitcoinSync,
            bitcoinDescriptor: try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: Self.mnemonic),
            storagePerformer: storagePerformer
        )

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("Bitcoin indexer failures must propagate for last-known balance recovery")
        } catch TestError.indexerUnavailable {
            // Expected fail-closed signal.
        } catch {
            XCTFail("Unexpected Bitcoin indexer error: \(error)")
        }
        XCTAssertEqual(bitcoinSync.descriptorInvocations.count, 1)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfosRejectsMalformedBitcoinBalanceAndAssetMismatch() async throws {
        let chain = makeBitcoinChain(assets: [Self.btcPrecisionMismatchAsset, Self.usdcAsset])
        let wallet = try walletWithBitcoinAccount(chainId: chain.chainId)
        let bitcoinSync = BitcoinBalanceSyncStub(result: bitcoinBalanceResult(totalSats: -1))
        let service = makeAccountInfoRemoteService(
            bitcoinBalanceSync: bitcoinSync,
            bitcoinDescriptor: try BitcoinKeyDerivation.deriveAccountDescriptor(mnemonic: Self.mnemonic)
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertTrue(result.values.allSatisfy { $0 == nil })
        XCTAssertEqual(bitcoinSync.descriptorInvocations.count, 1)
    }

    func testFetchAccountInfosMapsSolanaNativeAndTokenBalancesWithoutSubstrateStorage() async throws {
        let chain = makeSolanaChain(historyBaseURL: "https://si.soramitsu.io/")
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let solanaSync = SolanaBalanceSyncStub(result: solanaBalanceResult())
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            solanaBalanceSync: solanaSync,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertEqual(solanaSync.invocations.count, 1)
        XCTAssertEqual(solanaSync.invocations.first?.network, UniversalWalletRegistry.solanaMainnet)
        // Mainnet balances come from JSON-RPC: the chain's history URL (the SORA indexer, which
        // serves Solana testnet) is never handed to the balance reader.
        XCTAssertNil(solanaSync.invocations.first?.baseURL)
        XCTAssertEqual(solanaSync.invocations.first?.includeTokenMetadata, true)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)

        let nativeInfo = try XCTUnwrap(result[Self.solAsset.chainAssetId(chainId: chain.chainId)] ?? nil)
        let tokenInfo = try XCTUnwrap(result[Self.usdcAsset.chainAssetId(chainId: chain.chainId)] ?? nil)
        XCTAssertEqual(nativeInfo.data.free, BigUInt(1_234_567_890))
        XCTAssertEqual(tokenInfo.data.free, BigUInt(42_000_000))
    }

    /// publicnode refuses getTokenAccountsByOwner. A scan that read SOL but no token accounts is
    /// not a complete scan: it fails, so the network keeps showing that its balances were not
    /// updated. SOL joins the balances last known; each token keeps the amount it last had and is
    /// never written over or zeroed.
    func testFetchAccountInfos_whenSolanaTokenAccountsCannotBeRead_thenTheScanFailsWithFreshSolAndTheTokensLastKnown() async throws {
        let chain = makeSolanaChain()
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let solId = Self.solAsset.chainAssetId(chainId: chain.chainId)
        let usdcId = Self.usdcAsset.chainAssetId(chainId: chain.chainId)

        _ = try await makeAccountInfoRemoteService(
            solanaBalanceSync: SolanaBalanceSyncStub(result: solanaBalanceResult())
        ).fetchAccountInfos(for: chain, wallet: wallet)

        let limited = makeAccountInfoRemoteService(solanaBalanceSync: SolanaBalanceSyncStub(result: tokensUnreadResult()))
        do {
            _ = try await limited.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("A scan without token accounts is not a complete scan")
        } catch {
            XCTAssertEqual(error as? SolanaBalanceSyncError, .tokenBalancesUnavailable)
        }
        let kept = limited.lastKnownAccountInfos(for: chain, wallet: wallet)
        XCTAssertEqual(kept[solId]??.data.free, BigUInt(2_000_000_000), "SOL is fresh")
        XCTAssertEqual(kept[usdcId]??.data.free, BigUInt(42_000_000), "The token keeps its last amount")

        // A wallet whose tokens were never read has no token amount rather than zero.
        let freshWallet = try walletWithSolanaAccount(chainId: chain.chainId)
        do {
            _ = try await limited.fetchAccountInfos(for: chain, wallet: freshWallet)
            XCTFail("A scan without token accounts is not a complete scan")
        } catch {}
        let freshKept = limited.lastKnownAccountInfos(for: chain, wallet: freshWallet)
        XCTAssertEqual(freshKept[solId]??.data.free, BigUInt(2_000_000_000))
        XCTAssertNil(freshKept[usdcId] ?? nil)

        // Once the token accounts are read again, the token updates.
        let recovered = try await makeAccountInfoRemoteService(
            solanaBalanceSync: SolanaBalanceSyncStub(result: solanaBalanceResult(tokenAmount: "7000000"))
        ).fetchAccountInfos(for: chain, wallet: wallet)
        XCTAssertEqual(try XCTUnwrap(recovered[usdcId] ?? nil).data.free, BigUInt(7_000_000))
    }

    /// A list that may leave tokens out (Jupiter's) says nothing about a token it does not name: a held one keeps its
    /// amount and the scan is incomplete; one last seen at zero, or read directly, is settled.
    func testFetchAccountInfos_whenTheTokenListMayLeaveTokensOut_thenAHeldTokenKeepsItsAmount() async throws {
        let chain = makeSolanaChain()
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let solId = Self.solAsset.chainAssetId(chainId: chain.chainId)
        let usdcId = Self.usdcAsset.chainAssetId(chainId: chain.chainId)
        func service(_ result: SolanaBalanceSyncResult) -> AccountInfoRemoteServiceDefault {
            makeAccountInfoRemoteService(solanaBalanceSync: SolanaBalanceSyncStub(result: result))
        }
        func partial(readMints: Set<String>) -> SolanaBalanceSyncResult {
            var result = tokensUnreadResult()
            result.tokenBalancesUnavailable = false
            result.readTokenMints = readMints
            return result
        }
        _ = try await service(solanaBalanceResult()).fetchAccountInfos(for: chain, wallet: wallet)

        let unnamed = service(partial(readMints: []))
        do {
            _ = try await unnamed.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("A held token was not read")
        } catch {
            XCTAssertEqual(error as? SolanaBalanceSyncError, .tokenBalancesUnavailable)
        }
        let kept = unnamed.lastKnownAccountInfos(for: chain, wallet: wallet)
        XCTAssertEqual(kept[solId]??.data.free, BigUInt(2_000_000_000), "SOL is fresh")
        XCTAssertEqual(kept[usdcId]??.data.free, BigUInt(42_000_000), "The token keeps its last amount")

        let spent = try await service(partial(readMints: [Self.usdcMint])).fetchAccountInfos(for: chain, wallet: wallet)
        XCTAssertEqual(spent[usdcId]??.data.free, 0, "The token's own account was read and is empty")
        let settled = try await service(partial(readMints: [])).fetchAccountInfos(for: chain, wallet: wallet)
        XCTAssertEqual(settled[usdcId]??.data.free, 0, "A token last known to be absent does not fail the scan")
    }

    /// The overview's scan of that network reports a failure, keeps showing the balances last
    /// known (fresh SOL, the token's last amount) and does not restart the staleness clock, so
    /// "Balance update failed" and later "Balances may be outdated" still apply to the tokens.
    func testDiscoveryScan_whenSolanaTokenAccountsCannotBeRead_thenTheNetworkSaysItsBalancesWereNotUpdated() async throws {
        let suiteName = "solana-token-scan-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let chain = makeSolanaChain()
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let solId = Self.solAsset.chainAssetId(chainId: chain.chainId)
        let usdcId = Self.usdcAsset.chainAssetId(chainId: chain.chainId)

        let complete = await AssetDiscoveryServiceAdapter(
            accountInfoRemote: makeAccountInfoRemoteService(solanaBalanceSync: SolanaBalanceSyncStub(result: solanaBalanceResult())),
            userDefaults: defaults
        ).scan(wallet: wallet, chains: [chain], includeTestnets: false, trigger: .pullToRefresh)
        XCTAssertTrue(complete.failedChainIds.isEmpty)
        let completeState = NetworkScanStateStore.state(for: chain, walletId: wallet.metaId, userDefaults: defaults)
        let lastComplete = try XCTUnwrap(completeState.lastSuccess)
        XCTAssertNil(completeState.attentionText(now: lastComplete))

        let limited = await AssetDiscoveryServiceAdapter(
            accountInfoRemote: makeAccountInfoRemoteService(solanaBalanceSync: SolanaBalanceSyncStub(result: tokensUnreadResult())),
            userDefaults: defaults
        ).scan(wallet: wallet, chains: [chain], includeTestnets: false, trigger: .pullToRefresh)

        XCTAssertEqual(limited.failedChainIds, [chain.chainId])
        let shown = try XCTUnwrap(limited.accountInfosByChain[chain])
        XCTAssertEqual(shown[solId]??.data.free, BigUInt(2_000_000_000))
        XCTAssertEqual(shown[usdcId]??.data.free, BigUInt(42_000_000))
        let state = NetworkScanStateStore.state(for: chain, walletId: wallet.metaId, userDefaults: defaults)
        XCTAssertTrue(state.hasError)
        XCTAssertEqual(state.lastSuccess, lastComplete, "Staleness still counts from the last complete scan")
        XCTAssertNotNil(state.attentionText(now: lastComplete))
    }

    /// The real JSON-RPC reader against a node that refuses token lookups: the overview keeps
    /// the token's last amount, while Send and Confirm get SOL alone and a failed token read,
    /// never an older or zero token amount.
    func testRefusedSolanaTokenLookups_thenTheOverviewKeepsTokensAndSendNeverSeesAnOlderTokenAmount() async throws {
        let chain = makeSolanaChain()
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet))
        let rpc = ScriptedSolanaRpc()
        rpc.accounts[address] = SolanaAccountInfo(owner: "11111111111111111111111111111111", lamports: 1_000_000_000, executable: false)
        rpc.tokenAccounts = [
            SolanaTransferTransactionBuilder.splTokenProgramAddress: [
                SolanaParsedTokenAccount(
                    address: "5N3f1tj9v1vc5TUZ8S7mCAnVmjVKrfnzXWhxLaxyZAgt",
                    mint: Self.usdcMint,
                    owner: address,
                    amount: "42000000",
                    decimals: 6,
                    uiAmountString: "42",
                    programId: SolanaTransferTransactionBuilder.splTokenProgramAddress,
                    program: "spl-token",
                    state: "initialized",
                    isNative: false
                )
            ]
        ]
        let service = makeAccountInfoRemoteService(solanaBalanceSync: SolanaRpcBalanceSync(rpcClient: rpc))
        let sol = ChainAsset(chain: chain, asset: Self.solAsset)
        let usdc = ChainAsset(chain: chain, asset: Self.usdcAsset)

        let complete = try await service.fetchAccountInfos(for: chain, wallet: wallet)
        XCTAssertEqual(complete[usdc.chainAssetId]??.data.free, BigUInt(42_000_000))

        rpc.accounts[address] = SolanaAccountInfo(owner: "11111111111111111111111111111111", lamports: 2_000_000_000, executable: false)
        let blocked = SolanaRpcClientError.rpcError(SolanaJsonRpcErrorPayload(code: -32602, message: "Request blocked", dataJSON: nil))
        rpc.tokenReadError = blocked

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("The overview's scan reports that the token accounts were not read")
        } catch {
            XCTAssertEqual(error as? SolanaBalanceSyncError, .tokenBalancesUnavailable)
        }
        let kept = service.lastKnownAccountInfos(for: chain, wallet: wallet)
        XCTAssertEqual(kept[sol.chainAssetId]??.data.free, BigUInt(2_000_000_000))
        XCTAssertEqual(kept[usdc.chainAssetId]??.data.free, BigUInt(42_000_000))

        let solForSend = try await service.fetchAccountInfo(for: sol, wallet: wallet)
        XCTAssertEqual(solForSend?.data.free, BigUInt(2_000_000_000))
        do {
            let token = try await service.fetchAccountInfo(for: usdc, wallet: wallet)
            XCTFail("Send must not see an older token amount: \(String(describing: token))")
        } catch {
            XCTAssertEqual(error as? SolanaRpcClientError, blocked)
        }
    }

    func testFetchAccountInfoReturnsSingleSolanaTokenBalance() async throws {
        let chain = makeSolanaChain()
        let tokenChainAsset = ChainAsset(chain: chain, asset: Self.usdcAsset)
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let solanaSync = SolanaBalanceSyncStub(result: solanaBalanceResult())
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            solanaBalanceSync: solanaSync,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfo(for: tokenChainAsset, wallet: wallet)

        XCTAssertEqual(solanaSync.invocations.count, 1)
        XCTAssertEqual(result?.data.free, BigUInt(42_000_000))
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testSolanaMaxPreservesTotalAndUsesOnlySpendableTokenAccounts() async throws {
        let chain = makeSolanaChain()
        let asset = ChainAsset(chain: chain, asset: Self.usdcAsset)
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let base = solanaBalanceResult()

        func read(_ amounts: [UInt64], frozen: Set<String> = [], duplicate: Bool = false) async throws -> AccountInfo? {
            let tokens = amounts.enumerated().flatMap { index, amount in
                solanaBalanceResult(
                    tokenAmount: String(amount), tokenAccountId: duplicate ? "same" : String(index)
                ).tokenBalances
            }
            let snapshot = SolanaBalanceSyncResult(
                wallet: base.wallet, networkId: base.networkId, chainId: base.chainId,
                syncedAtMillis: base.syncedAtMillis, nativeBalance: base.nativeBalance,
                tokenBalances: tokens, balances: [base.nativeBalance] + tokens, frozenTokenAccounts: frozen
            )
            let service = makeAccountInfoRemoteService(solanaBalanceSync: SolanaBalanceSyncStub(result: snapshot))
            return try await service.fetchAccountInfo(for: asset, wallet: wallet)
        }

        let combined = try await read([8, 5])
        XCTAssertEqual(combined?.data.sendAvailable, 13)
        let limited = try await read(Array(UInt64(1) ... 18), frozen: ["17"])
        XCTAssertEqual(limited?.data.free, 171)
        XCTAssertEqual(limited?.data.sendAvailable, 152)
        let locked = try await read([9], frozen: ["0"])
        XCTAssertEqual(locked?.data.free, 9)
        XCTAssertEqual(locked?.data.sendAvailable, .zero)
        let maximum = try await read([UInt64.max])
        XCTAssertEqual(maximum?.data.free, BigUInt(UInt64.max))
        XCTAssertEqual(maximum?.data.sendAvailable, BigUInt(UInt64(Int64.max)))
        let overflow = try await read([UInt64.max, 1])
        XCTAssertNil(overflow)
        let repeated = try await read([8, 8], duplicate: true)
        XCTAssertNil(repeated)
    }

    func testFetchAccountInfosFailsClosedForSolanaDevnetWithoutIndexerOrSubstrateStorage() async throws {
        let chain = makeSolanaChain(chainId: UniversalWalletRegistry.solanaDevnet.chainId)
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let solanaSync = SolanaBalanceSyncStub(result: solanaBalanceResult())
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            solanaBalanceSync: solanaSync,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertTrue(result.values.allSatisfy { $0 == nil })
        XCTAssertEqual(solanaSync.invocations.count, 0)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfosFailsClosedForSolanaWithoutMatchingChainAccount() async throws {
        let chain = makeSolanaChain()
        let solanaSync = SolanaBalanceSyncStub(result: solanaBalanceResult())
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            solanaBalanceSync: solanaSync,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: AccountGenerator.generateMetaAccount())

        XCTAssertTrue(result.values.allSatisfy { $0 == nil })
        XCTAssertEqual(solanaSync.invocations.count, 0)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfosFailsClosedWhenSolanaIndexerFails() async throws {
        let chain = makeSolanaChain()
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let solanaSync = SolanaBalanceSyncStub(error: TestError.indexerUnavailable)
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            solanaBalanceSync: solanaSync,
            storagePerformer: storagePerformer
        )

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("Solana indexer failures must propagate for last-known balance recovery")
        } catch TestError.indexerUnavailable {
            // Expected fail-closed signal.
        } catch {
            XCTFail("Unexpected Solana indexer error: \(error)")
        }
        XCTAssertEqual(solanaSync.invocations.count, 1)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfosRejectsMalformedSolanaAmountsAndPrecisionMismatches() async throws {
        let chain = makeSolanaChain()
        let wallet = try walletWithSolanaAccount(chainId: chain.chainId)
        let result = solanaBalanceResult(
            nativeAmount: "-1",
            tokenAmount: "42000000",
            tokenDecimals: 5
        )
        let solanaSync = SolanaBalanceSyncStub(result: result)
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            solanaBalanceSync: solanaSync,
            storagePerformer: storagePerformer
        )

        let accountInfos = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertTrue(accountInfos.values.allSatisfy { $0 == nil })
        XCTAssertEqual(solanaSync.invocations.count, 1)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    func testFetchAccountInfosMapsIrohaTairaBalancesThroughTorii() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: asset.id,
                        assetID: asset.id,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "1.5",
                        scope: "global"
                    ),
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: asset.id,
                        assetID: asset.id,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "0.25",
                        scope: "dataspace:1"
                    )
                ],
                nextCursor: nil,
                total: 2
            ),
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition
        )
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            irohaToriiClient: client,
            storagePerformer: storagePerformer
        )

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertEqual(client.accountAssetsInvocations.count, 1)
        XCTAssertEqual(client.accountAssetsInvocations.first?.accountID, address)
        XCTAssertEqual(client.accountAssetsInvocations.first?.baseURL, "https://taira.sora.org")
        XCTAssertEqual(client.accountAssetsInvocations.first?.limit, IrohaToriiRoutes.maxLimit)
        XCTAssertNil(client.accountAssetsInvocations.first?.cursor)
        XCTAssertEqual(client.accountAssetsInvocations.first?.network, UniversalWalletRegistry.taira)
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)

        let balance = try XCTUnwrap(result[asset.chainAssetId(chainId: chain.chainId)] ?? nil)
        let expectedBalance = try XCTUnwrap(BigUInt("1750000000"))
        XCTAssertEqual(balance.data.free, expectedBalance)
    }

    func testIrohaMalformedResponsePreservesBalancesAndDiscoveryState() async throws {
        let invalidQuantities = ["invalid", "-1", "1e2", "1.12345678901234567890123456789"]
        for quantity in invalidQuantities {
            for includeValidNativeRow in [false, true] {
                let chain = UniversalWalletRegistry.tairaChainModel
                let asset = try XCTUnwrap(chain.assets.first)
                let chainAsset = ChainAsset(chain: chain, asset: asset)
                let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
                let address = try XCTUnwrap(
                    UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
                )
                let discoveryId = UUID().uuidString
                    .replacingOccurrences(of: "-", with: "")
                    .replacingOccurrences(of: "0", with: "a")
                let discoveryKey = AssetKey(ecosystem: "iroha", chainId: chain.chainId, assetId: discoveryId)
                let quantities = includeValidNativeRow ? ["2", quantity] : [quantity]
                var items = quantities.enumerated().map { index, value in
                    IrohaAccountAssetListItem(
                        accountID: address, asset: asset.id, assetID: asset.id,
                        assetName: nil, assetAlias: nil, quantity: value, scope: "dataspace:\(index)"
                    )
                }
                items.append(IrohaAccountAssetListItem(
                    accountID: address, asset: discoveryId, assetID: discoveryId,
                    assetName: nil, assetAlias: nil, quantity: "1", scope: "global"
                ))
                let client = IrohaToriiClientStub(
                    accountAssetsResponse: IrohaAccountAssetListResponse(
                        items: items, nextCursor: nil, total: Int64(items.count)
                    ),
                    aliasResolution: Self.tairaXORAliasResolution,
                    assetDefinitionResponse: Self.tairaXORDefinition,
                    assetDefinitionsResponse: IrohaAssetDefinitionListResponse(
                        items: [], nextCursor: nil, total: 0
                    )
                )
                let injector = RecordingIrohaCatalogInjector()
                let service = makeAccountInfoRemoteService(
                    irohaToriiClient: client,
                    dynamicAssetCatalogInjector: injector
                )
                RemoteLastKnownBalanceStore.save(
                    [chainAsset.chainAssetId: AccountInfo(ethBalance: BigUInt(99))],
                    chain: chain, walletId: wallet.metaId
                )
                NetworkScanStateStore.markFailure(for: chain, walletId: wallet.metaId)
                let previousScan = NetworkScanStateStore.state(for: chain, walletId: wallet.metaId)

                do {
                    _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
                    XCTFail("Malformed quantity must reject the complete response: \(quantity)")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains("Iroha balance quantity"))
                }

                let cached = try XCTUnwrap(service.lastKnownAccountInfos(for: chain, wallet: wallet)[chainAsset.chainAssetId] ?? nil)
                XCTAssertEqual(cached.data.free, BigUInt(99))
                XCTAssertEqual(NetworkScanStateStore.state(for: chain, walletId: wallet.metaId), previousScan)
                XCTAssertEqual(injector.injectionCount, 0)
                XCTAssertNil(DynamicAssetPrecisionStore.precision(for: discoveryKey))
            }
        }
    }

    func testIrohaRejectsMalformedAndOverprecisionDiscoveredHoldings() async throws {
        for quantity in ["not-a-number", "0.0000000001", "1.0000000001"] {
            let chain = UniversalWalletRegistry.tairaChainModel
            let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
            let address = try XCTUnwrap(
                UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
            )
            let assetId = Self.soraXORDefinition.id
            let client = IrohaToriiClientStub(
                accountAssetsResponse: IrohaAccountAssetListResponse(
                    items: [IrohaAccountAssetListItem(
                        accountID: address, asset: assetId, assetID: assetId,
                        assetName: nil, assetAlias: nil, quantity: quantity, scope: "global"
                    )], nextCursor: nil, total: 1
                ),
                aliasResolution: Self.tairaXORAliasResolution,
                assetDefinitionResponse: Self.tairaXORDefinition,
                assetDefinitionsResponse: IrohaAssetDefinitionListResponse(
                    items: [Self.soraXORDefinition], nextCursor: nil, total: 1
                )
            )
            let injector = RecordingIrohaCatalogInjector()
            let service = makeAccountInfoRemoteService(
                irohaToriiClient: client, dynamicAssetCatalogInjector: injector
            )
            do {
                _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
                XCTFail("Invalid discovered holding must reject the complete response")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("Iroha balance quantity"))
            }
            XCTAssertEqual(injector.injectionCount, 0)
        }
    }

    func testIrohaAcceptsZeroAndEmptyHoldings() async throws {
        for quantities in [[], ["0", "0.0000000000000000000000000000"]] {
            let chain = UniversalWalletRegistry.tairaChainModel
            let asset = try XCTUnwrap(chain.assets.first)
            let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
            let address = try XCTUnwrap(
                UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
            )
            let items = quantities.enumerated().map { index, quantity in
                IrohaAccountAssetListItem(
                    accountID: address, asset: asset.id, assetID: asset.id,
                    assetName: nil, assetAlias: nil, quantity: quantity, scope: "dataspace:\(index)"
                )
            }
            let client = IrohaToriiClientStub(
                accountAssetsResponse: IrohaAccountAssetListResponse(
                    items: items, nextCursor: nil, total: Int64(items.count)
                ),
                aliasResolution: Self.tairaXORAliasResolution,
                assetDefinitionResponse: Self.tairaXORDefinition
            )
            let service = makeAccountInfoRemoteService(irohaToriiClient: client)
            let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)
            let balance = try XCTUnwrap(result[asset.chainAssetId(chainId: chain.chainId)] ?? nil)
            XCTAssertEqual(balance.data.free, .zero)
            XCTAssertNotNil(NetworkScanStateStore.state(for: chain, walletId: wallet.metaId).lastSuccess)
        }
    }

    func testIrohaHoldingsRejectWrongAccountAssetScopeAndOverflow() throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let address = "testuAccount"
        let chainAsset = ChainAsset(chain: chain, asset: asset)
        func row(
            _ owner: String?, _ id: String, _ scope: String?, quantity: String = "1", alternate: String? = nil
        ) -> IrohaAccountAssetListItem {
            IrohaAccountAssetListItem(
                accountID: owner, asset: id, assetID: alternate, assetName: asset.id,
                assetAlias: asset.currencyId, quantity: quantity, scope: scope
            )
        }
        let good = row(address, asset.id, "global")
        for bad in [
            row(nil, asset.id, "global"), row("testuaccount", asset.id, "global"),
            row(address, asset.id, "global", alternate: "different"), row(address, "xor#universal", "global"),
            row(address, asset.id, nil), row(address, asset.id, "dataspace:01"),
            row(address, asset.id, "dataspace:18446744073709551616"), row(address, asset.id, "local"), good
        ] {
            XCTAssertThrowsError(try IrohaAccountInfoMapping.validateHoldings([good, bad], address: address))
        }
        let different = row(address, "61CtjvNd9T3THAR65GsMVHr82Bjc", "global")
        try IrohaAccountInfoMapping.validateHoldings([good, different], address: address)
        let balance = try IrohaAccountInfoMapping.irohaAccountInfo(for: chainAsset, address: address, items: [different])
        XCTAssertEqual(balance.data.free, .zero)
        let maximum = (BigUInt(1) << 511) - 1
        let units = maximum / 1_000_000_000
        let large = row(address, asset.id, "dataspace:1", quantity: String(units))
        XCTAssertThrowsError(try IrohaAccountInfoMapping.irohaAccountInfo(
            for: chainAsset, address: address, items: [large, good]
        ))
        XCTAssertThrowsError(try IrohaAccountInfoMapping.irohaPlanks(from: String(maximum + 1), precision: 0))
        XCTAssertThrowsError(try IrohaAccountInfoMapping.irohaPlanks(from: " 1", precision: 9))
    }

    func testIrohaPaddedQuantitiesPreserveExactPlankAmounts() async throws {
        for (quantity, expected) in [
            ("1.2300000000000000000000000000", "1230000000"),
            ("0.0000000010000000000000000000", "1"),
            ("100.00000000000000000000000000", "100000000000")
        ] {
            let chain = UniversalWalletRegistry.tairaChainModel
            let asset = try XCTUnwrap(chain.assets.first)
            let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
            let address = try XCTUnwrap(
                UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
            )
            let client = IrohaToriiClientStub(
                accountAssetsResponse: IrohaAccountAssetListResponse(
                    items: [IrohaAccountAssetListItem(
                        accountID: address, asset: asset.id, assetID: asset.id,
                        assetName: nil, assetAlias: nil, quantity: quantity, scope: "global"
                    )], nextCursor: nil, total: 1
                ),
                aliasResolution: Self.tairaXORAliasResolution,
                assetDefinitionResponse: Self.tairaXORDefinition
            )
            let result = try await makeAccountInfoRemoteService(irohaToriiClient: client)
                .fetchAccountInfos(for: chain, wallet: wallet)
            let balance = try XCTUnwrap(result[asset.chainAssetId(chainId: chain.chainId)] ?? nil)
            XCTAssertEqual(balance.data.free, try XCTUnwrap(BigUInt(expected)), quantity)
        }
    }

    func testProductionTairaCatalogMapsCanonicalXORAtLivePrecision() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId,
                        assetID: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "1.123456789",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: 1
            ),
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        let balance = try XCTUnwrap(result[asset.chainAssetId(chainId: chain.chainId)] ?? nil)
        XCTAssertEqual(asset.id, "6TEAJqbb8oEPmLncoNiMRbLEK6tw")
        XCTAssertEqual(asset.currencyId, "xor#universal")
        XCTAssertEqual(asset.precision, 9)
        XCTAssertEqual(
            balance.data.free,
            try XCTUnwrap(BigUInt("1123456789"))
        )
        XCTAssertEqual(client.aliasResolutionInvocations, ["https://taira.sora.org"])
        XCTAssertEqual(client.assetDefinitionInvocations.count, 1)
        XCTAssertEqual(client.assetDefinitionInvocations.first?.selector, "xor#universal")
        XCTAssertEqual(client.assetDefinitionInvocations.first?.baseURL, "https://taira.sora.org")
    }

    func testReadOnlyMinamotoProfileChecksCanonicalXORForAnExplicitlyImportedAccount() async throws {
        let chain = UniversalWalletRegistry.minamotoChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        XCTAssertFalse(chain.disabled)
        XCTAssertFalse(UniversalWalletRegistry.nexus.enabledByDefault)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: asset.id,
                        assetID: asset.id,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "1.123456789",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: 1
            ),
            aliasResolution: Self.minamotoXORAliasResolution,
            assetDefinitionResponse: Self.minamotoXORDefinition
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        let balance = try XCTUnwrap(result[asset.chainAssetId(chainId: chain.chainId)] ?? nil)
        XCTAssertEqual(asset.id, "6QkzMtaz7jvBUWnMcuqmR59X4JU2")
        XCTAssertEqual(asset.currencyId, "xor#universal")
        XCTAssertEqual(asset.precision, 9)
        XCTAssertEqual(
            balance.data.free,
            try XCTUnwrap(BigUInt("1123456789"))
        )
        XCTAssertEqual(client.aliasResolutionInvocations, ["https://minamoto.sora.org"])
        XCTAssertEqual(client.assetDefinitionInvocations.count, 1)
        XCTAssertEqual(client.assetDefinitionInvocations.first?.selector, "xor#universal")
        XCTAssertEqual(client.assetDefinitionInvocations.first?.baseURL, "https://minamoto.sora.org")
    }

    func testProductionMinamotoCatalogMapsCanonicalXORAtLivePrecision() async throws {
        let chain = UniversalWalletRegistry.minamotoChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        // A phrase wallet without a Minamoto row reads Minamoto with its single Iroha key.
        let wallet = try walletWithIrohaAccount(chainId: UniversalWalletRegistry.taira.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: asset.id,
                        assetID: asset.id,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "1.123456789",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: 1
            ),
            aliasResolution: Self.minamotoXORAliasResolution,
            assetDefinitionResponse: Self.minamotoXORDefinition
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        let balance = try XCTUnwrap(result[asset.chainAssetId(chainId: chain.chainId)] ?? nil)
        XCTAssertEqual(asset.id, "6QkzMtaz7jvBUWnMcuqmR59X4JU2")
        XCTAssertEqual(asset.currencyId, "xor#universal")
        XCTAssertEqual(asset.precision, 9)
        XCTAssertEqual(
            balance.data.free,
            try XCTUnwrap(BigUInt("1123456789"))
        )
        XCTAssertEqual(client.aliasResolutionInvocations, ["https://minamoto.sora.org"])
        XCTAssertEqual(client.assetDefinitionInvocations.count, 1)
        XCTAssertEqual(client.assetDefinitionInvocations.first?.selector, "xor#universal")
        XCTAssertEqual(client.assetDefinitionInvocations.first?.baseURL, "https://minamoto.sora.org")
    }

    func testProductionTairaRejectsMissingOrWrongCanonicalXORScale() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        for scale in [nil, 8, 28] as [Int?] {
            let definition = IrohaAssetDefinitionListItem(
                id: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId,
                name: "xor", alias: "xor#universal", ownedBy: nil,
                metadata: [:], aliasBinding: nil, spec: IrohaAssetDefinitionSpec(scale: scale)
            )
            let client = IrohaToriiClientStub(
                accountAssetsResponse: IrohaAccountAssetListResponse(
                    items: [], nextCursor: nil, total: 0
                ),
                aliasResolution: Self.tairaXORAliasResolution,
                assetDefinitionResponse: definition
            )
            do {
                _ = try await makeAccountInfoRemoteService(irohaToriiClient: client)
                    .fetchAccountInfos(for: chain, wallet: wallet)
                XCTFail("Accepted canonical XOR scale \(String(describing: scale))")
            } catch {
                XCTAssertEqual(client.assetDefinitionInvocations.count, 1)
            }
        }
    }

    func testProductionTairaRejectsXORWhenAliasDoesNotResolveToReviewedDefinition() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let wrongResolution = IrohaAssetAliasResolution(
            alias: UniversalWalletRegistry.tairaNativeXorAlias,
            assetDefinitionID: "61CtjvNd9T3THAR65GsMVHr82Bjc",
            assetName: "xor",
            description: nil,
            logo: nil,
            source: "world_state",
            aliasBinding: IrohaAssetDefinitionAliasBinding(
                alias: UniversalWalletRegistry.tairaNativeXorAlias,
                status: "permanent",
                leaseExpiryMs: nil,
                graceUntilMs: nil,
                boundAtMs: 1_786_967_275_740
            )
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId,
                        assetID: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "1",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: 1
            ),
            aliasResolution: wrongResolution,
            assetDefinitionResponse: Self.tairaXORDefinition
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("A noncanonical Taira XOR alias must fail closed")
        } catch {
            XCTAssertEqual(client.aliasResolutionInvocations, ["https://taira.sora.org"])
            XCTAssertEqual(client.assetDefinitionInvocations.count, 1)
        }
    }

    func testProductionTairaRejectsStalePreUpgradeXORCatalogSnapshot() async throws {
        let staleAsset = AssetModel(
            id: "61CtjvNd9T3THAR65GsMVHr82Bjc",
            name: "xor",
            symbol: "XOR",
            precision: 9,
            isUtility: true,
            isNative: true
        )
        let chain = makeIrohaChain(
            chainId: UniversalWalletRegistry.taira.chainId,
            assets: [staleAsset]
        )
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: staleAsset.id,
                        assetID: staleAsset.id,
                        assetName: "xor",
                        assetAlias: "xor#sora.universal",
                        quantity: "1",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: 1
            ),
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        do {
            _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("A stale Taira catalog must not bypass canonical XOR validation")
        } catch {
            XCTAssertEqual(client.aliasResolutionInvocations, ["https://taira.sora.org"])
            XCTAssertEqual(client.assetDefinitionInvocations.count, 1)
        }
    }

    func testProductionTairaKeepsScaleNineSoraXORSeparateFromNativeXOR() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let soraXORId = "61CtjvNd9T3THAR65GsMVHr82Bjc"
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId,
                        assetID: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "1",
                        scope: "global"
                    ),
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: soraXORId,
                        assetID: soraXORId,
                        assetName: "xor",
                        assetAlias: "xor#sora.universal",
                        quantity: "2.5",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: 2
            ),
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition,
            assetDefinitionsResponse: IrohaAssetDefinitionListResponse(
                items: [Self.soraXORDefinition],
                nextCursor: nil,
                total: 1
            )
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        let nativeBalance = try XCTUnwrap(
            result[
                ChainAssetId(
                    chainId: chain.chainId,
                    assetId: UniversalWalletRegistry.tairaNativeXorAssetDefinitionId
                )
            ] ?? nil
        )
        let soraBalance = try XCTUnwrap(
            result[ChainAssetId(chainId: chain.chainId, assetId: soraXORId)] ?? nil
        )
        XCTAssertEqual(
            nativeBalance.data.free,
            try XCTUnwrap(BigUInt("1000000000"))
        )
        XCTAssertEqual(soraBalance.data.free, BigUInt(2_500_000_000))
    }

    func testFetchAccountInfoReturnsSingleIrohaBalance() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let chainAsset = ChainAsset(chain: chain, asset: asset)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: asset.id,
                        assetID: asset.id,
                        assetName: "xor",
                        assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                        quantity: "2",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: 1
            ),
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        let result = try await service.fetchAccountInfo(for: chainAsset, wallet: wallet)

        XCTAssertEqual(client.accountAssetsInvocations.count, 1)
        let expectedBalance = try XCTUnwrap(BigUInt("2000000000"))
        XCTAssertEqual(result?.data.free, expectedBalance)
    }

    func testExtractedIrohaPaginationRejectsRepeatedPageBeforePublishingBalance() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet))
        let item = IrohaAccountAssetListItem(
            accountID: address,
            asset: asset.id,
            assetID: asset.id,
            assetName: "xor",
            assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
            quantity: "1",
            scope: "global"
        )
        let repeated = IrohaAccountAssetListResponse(items: [item], nextCursor: "repeated", total: 2)
        let client = IrohaToriiClientStub(
            accountAssetsResponses: [repeated, repeated],
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition
        )
        do {
            _ = try await makeAccountInfoRemoteService(irohaToriiClient: client).fetchAccountInfos(for: chain, wallet: wallet)
            XCTFail("Repeated account-asset page must fail")
        } catch {
            XCTAssertTrue(String(describing: error).contains("repeated a page"))
        }
        XCTAssertEqual(client.accountAssetsInvocations.map(\.cursor), [nil, "repeated"])
    }

    func testFetchAccountInfosPaginatesIrohaHoldingsBeyondFiveHundredItems() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let firstPageItems = (0 ..< IrohaToriiRoutes.maxLimit).map { index in
            IrohaAccountAssetListItem(
                accountID: address,
                asset: asset.id,
                assetID: asset.id,
                assetName: "xor",
                assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                quantity: "0.001",
                scope: "dataspace:\(index)"
            )
        }
        let finalItem = IrohaAccountAssetListItem(
            accountID: address,
            asset: asset.id,
            assetID: asset.id,
            assetName: "xor",
            assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
            quantity: "1",
            scope: "global"
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponses: [
                IrohaAccountAssetListResponse(
                    items: firstPageItems,
                    nextCursor: "assets-cursor-1",
                    total: nil
                ),
                IrohaAccountAssetListResponse(
                    items: [finalItem],
                    nextCursor: nil,
                    total: nil
                )
            ],
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertEqual(client.accountAssetsInvocations.map(\.cursor), [nil, "assets-cursor-1"])
        XCTAssertEqual(client.accountAssetsInvocations.map(\.limit), [500, 500])
        let balance = try XCTUnwrap(result[asset.chainAssetId(chainId: chain.chainId)] ?? nil)
        XCTAssertEqual(balance.data.free, BigUInt("1500000000"))
    }

    func testFetchAccountInfosFailsClosedWhenIrohaAssetPagingRepeats() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let asset = try XCTUnwrap(chain.assets.first)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let item = { (quantity: String) in
            IrohaAccountAssetListItem(
                accountID: address,
                asset: asset.id,
                assetID: asset.id,
                assetName: "xor",
                assetAlias: UniversalWalletRegistry.tairaNativeXorAlias,
                quantity: quantity,
                scope: "global"
            )
        }
        let repeatedCursor = [
            IrohaAccountAssetListResponse(items: [item("1")], nextCursor: "assets-cursor-1", total: nil),
            IrohaAccountAssetListResponse(items: [item("2")], nextCursor: "assets-cursor-1", total: nil)
        ]
        let repeatedPage = [
            IrohaAccountAssetListResponse(items: [item("1")], nextCursor: "assets-cursor-1", total: nil),
            IrohaAccountAssetListResponse(items: [item("1")], nextCursor: nil, total: nil)
        ]

        for responses in [repeatedCursor, repeatedPage] {
            let client = IrohaToriiClientStub(
                accountAssetsResponses: responses,
                aliasResolution: Self.tairaXORAliasResolution,
                assetDefinitionResponse: Self.tairaXORDefinition
            )
            let service = makeAccountInfoRemoteService(irohaToriiClient: client)

            do {
                _ = try await service.fetchAccountInfos(for: chain, wallet: wallet)
                XCTFail("Iroha paging that repeats must not produce a balance")
            } catch {
                XCTAssertEqual(client.accountAssetsInvocations.map(\.cursor), [nil, "assets-cursor-1"])
            }
        }
    }

    func testFetchAccountInfosFollowsIrohaDefinitionCursorToHeldAsset() async throws {
        let chain = UniversalWalletRegistry.tairaChainModel
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let address = try XCTUnwrap(
            UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet)
        )
        let kinaDefinition = IrohaAssetDefinitionListItem(
            id: "5HFTUK41MFWnFdeHo5XySHC7PQun",
            name: "Kina",
            alias: "kina#bpng",
            ownedBy: nil,
            metadata: [:],
            aliasBinding: nil,
            spec: IrohaAssetDefinitionSpec(scale: 2)
        )
        let client = IrohaToriiClientStub(
            accountAssetsResponse: IrohaAccountAssetListResponse(
                items: [
                    IrohaAccountAssetListItem(
                        accountID: address,
                        asset: Self.soraXORDefinition.id,
                        assetID: Self.soraXORDefinition.id,
                        assetName: "xor",
                        assetAlias: "xor#sora.universal",
                        quantity: "2.5",
                        scope: "global"
                    )
                ],
                nextCursor: nil,
                total: nil
            ),
            aliasResolution: Self.tairaXORAliasResolution,
            assetDefinitionResponse: Self.tairaXORDefinition,
            assetDefinitionsResponses: [
                IrohaAssetDefinitionListResponse(items: [kinaDefinition], nextCursor: "definitions-cursor-1", total: nil),
                IrohaAssetDefinitionListResponse(items: [Self.soraXORDefinition], nextCursor: "definitions-cursor-2", total: nil)
            ]
        )
        let service = makeAccountInfoRemoteService(irohaToriiClient: client)

        let result = try await service.fetchAccountInfos(for: chain, wallet: wallet)

        XCTAssertEqual(client.assetDefinitionsCursors, [nil, "definitions-cursor-1"])
        let soraBalance = try XCTUnwrap(
            result[ChainAssetId(chainId: chain.chainId, assetId: Self.soraXORDefinition.id)] ?? nil
        )
        XCTAssertEqual(soraBalance.data.free, BigUInt(2_500_000_000))
    }

    func testFetchAccountInfosFailsClosedForIrohaChainsWithoutSubstrateStorage() async {
        let chainIds = [
            UniversalWalletRegistry.taira.chainId,
            UniversalWalletRegistry.taira.protocolChainId,
            UniversalWalletRegistry.taira.id,
            UniversalWalletRegistry.nexus.chainId,
            UniversalWalletRegistry.nexus.id
        ]

        for chainId in chainIds {
            let chain = makeIrohaChain(chainId: chainId)
            let ethereumFetching = AccountInfoFetchingStub()
            let tonService = AccountInfoRemoteServiceStub()
            let storagePerformer = StorageRequestPerformerStub()
            let service = AccountInfoRemoteServiceDefault(
                ethereumRemoteBalanceFetching: ethereumFetching,
                tonRemoteBalanceFetching: tonService,
                storagePerformer: storagePerformer
            )

            do {
                _ = try await service.fetchAccountInfos(
                    for: chain,
                    wallet: AccountGenerator.generateMetaAccount()
                )
                XCTFail("Expected missing Iroha account to fail for \(chainId)")
            } catch {
                XCTAssertTrue(
                    String(describing: error).contains(
                        "Iroha account address is unavailable"
                    )
                )
            }
            XCTAssertEqual(ethereumFetching.fetchManyInvocations, 0)
            XCTAssertEqual(tonService.fetchInfosInvocations, 0)
            XCTAssertEqual(storagePerformer.performMixInvocations, 0)
        }
    }

    func testFetchAccountInfoFailsClosedForIrohaChainAssetWithoutSubstrateStorage() async {
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.taira.chainId)
        let chainAsset = ChainAsset(chain: chain, asset: Self.irohaAsset)
        let storagePerformer = StorageRequestPerformerStub()
        let service = makeAccountInfoRemoteService(
            irohaToriiClient: IrohaToriiClientStub(),
            storagePerformer: storagePerformer
        )

        do {
            _ = try await service.fetchAccountInfo(
                for: chainAsset,
                wallet: AccountGenerator.generateMetaAccount()
            )
            XCTFail("Expected missing Iroha account to fail")
        } catch {
            XCTAssertTrue(
                String(describing: error).contains(
                    "Iroha account address is unavailable"
                )
            )
        }
        XCTAssertEqual(storagePerformer.performMixInvocations, 0)
    }

    private func makeTonLikeChain() -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "wss://rpc.ton.org")!,
            name: "TON",
            apikey: nil
        )

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: "unit-ton-chain",
            parentId: nil,
            paraId: nil,
            name: "Ton Unit",
            xcm: nil,
            nodes: Set([node]),
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeEthereumChain(with assets: AssetModel...) -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "https://rpc.unit-eth.test")!,
            name: "Unit ETH",
            apikey: nil
        )

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: "unit-eth-chain",
            parentId: nil,
            paraId: nil,
            name: "Unit Ethereum",
            assets: Set(assets),
            xcm: nil,
            nodes: Set([node]),
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: [.ethereum],
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeGenshiroLikeChain() -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "wss://node.ksm.genshiro.io")!,
            name: "Genshiro",
            apikey: nil
        )
        let asset = AssetModel(
            id: "gens-asset",
            name: "GENS",
            symbol: "GENS",
            precision: 12,
            isUtility: false,
            isNative: false,
            type: .normal
        )

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: "9de765698374eb576968c8a764168893fb277e65ad3ddafcfe2c49593fc6d663",
            parentId: nil,
            paraId: nil,
            name: "Genshiro",
            assets: Set([asset]),
            xcm: nil,
            nodes: Set([node]),
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeIrohaChain(
        chainId: String,
        historyBaseURL: String? = nil,
        assets: [AssetModel] = [AccountInfoRemoteServiceTests.irohaAsset]
    ) -> ChainModel {
        let externalApi = historyBaseURL.map {
            ChainModel.ExternalApiSet(
                staking: nil,
                history: makeIrohaTestHistoryEndpoint($0),
                crowdloans: nil,
                explorers: nil
            )
        }

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: chainId.contains("nexus") || chainId.contains("sora:nexus") ? "SORA Nexus" : "Taira Testnet",
            assets: Set(assets),
            xcm: nil,
            nodes: [
                ChainNodeModel(
                    url: URL(string: "https://taira.sora.org")!,
                    name: "Taira",
                    apikey: nil
                )
            ],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: externalApi,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeAccountInfoRemoteService(
        bitcoinBalanceSync: BitcoinBalanceSyncing? = nil,
        bitcoinDescriptor: BitcoinKeyDerivation.AccountDescriptor? = nil,
        solanaBalanceSync: SolanaBalanceSyncing? = nil,
        irohaToriiClient: IrohaToriiClientProtocol? = nil,
        dynamicAssetCatalogInjector: DynamicAssetCatalogInjecting? = nil,
        storagePerformer: StorageRequestPerformerStub = StorageRequestPerformerStub()
    ) -> AccountInfoRemoteServiceDefault {
        AccountInfoRemoteServiceDefault(
            ethereumRemoteBalanceFetching: AccountInfoFetchingStub(),
            tonRemoteBalanceFetching: AccountInfoRemoteServiceStub(),
            bitcoinBalanceSync: bitcoinBalanceSync,
            bitcoinDescriptorProvider: BitcoinDescriptorProviderStub(descriptor: bitcoinDescriptor),
            solanaBalanceSync: solanaBalanceSync,
            irohaToriiClient: irohaToriiClient,
            dynamicAssetCatalogInjector: dynamicAssetCatalogInjector,
            storagePerformer: storagePerformer
        )
    }

    private func walletWithBitcoinAccount(
        chainId: String,
        network: BitcoinKeyDerivation.Network = .mainnet
    ) throws -> MetaAccountModel {
        let account = try BitcoinKeyDerivation.deriveAccount(mnemonic: Self.mnemonic, network: network)
        let chainAccount = ChainAccountModel(
            chainId: chainId,
            accountId: account.publicKey,
            publicKey: account.publicKey,
            cryptoType: CryptoType.ecdsa.rawValue,
            ethereumBased: false
        )

        return AccountGenerator.generateMetaAccount(with: [chainAccount])
    }

    private func walletWithSolanaAccount(chainId: String) throws -> MetaAccountModel {
        let account = try SolanaKeyDerivation.deriveAccount(mnemonic: Self.mnemonic)
        let chainAccount = ChainAccountModel(
            chainId: chainId,
            accountId: account.publicKey,
            publicKey: account.publicKey,
            cryptoType: CryptoType.ed25519.rawValue,
            ethereumBased: false
        )

        return AccountGenerator.generateMetaAccount(with: [chainAccount])
    }

    private func walletWithIrohaAccount(chainId: String) throws -> MetaAccountModel {
        let account = try IrohaKeyDerivation.deriveAccount(mnemonic: Self.mnemonic)
        let chainAccount = ChainAccountModel(
            chainId: chainId,
            accountId: account.publicKey,
            publicKey: account.publicKey,
            cryptoType: CryptoType.ed25519.rawValue,
            ethereumBased: false
        )

        return AccountGenerator.generateMetaAccount(with: [chainAccount])
    }

    private func makeBitcoinChain(
        chainId: String = UniversalWalletRegistry.bitcoinMainnet.chainId,
        historyBaseURL: String? = nil,
        assets: [AssetModel] = [AccountInfoRemoteServiceTests.btcAsset]
    ) -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "https://bitcoin.node.example")!,
            name: "Bitcoin",
            apikey: nil
        )

        let externalApi = historyBaseURL.map {
            ChainModel.ExternalApiSet(
                staking: nil,
                history: ChainModel.BlockExplorer(
                    type: "subsquid",
                    url: URL(string: $0)!
                ),
                crowdloans: nil,
                explorers: nil
            )
        }

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: chainId == UniversalWalletRegistry.bitcoinTestnet.chainId ? "Bitcoin Testnet" : "Bitcoin",
            assets: Set(assets),
            xcm: nil,
            nodes: [node],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: chainId == UniversalWalletRegistry.bitcoinTestnet.chainId ? [.testnet] : nil,
            externalApi: externalApi,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeSolanaChain(
        chainId: String = UniversalWalletRegistry.solanaMainnet.chainId,
        historyBaseURL: String? = nil
    ) -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "https://api.mainnet-beta.solana.com")!,
            name: "Solana",
            apikey: nil
        )

        let externalApi = historyBaseURL.map {
            ChainModel.ExternalApiSet(
                staking: nil,
                history: ChainModel.BlockExplorer(
                    type: "subquery",
                    url: URL(string: $0)!
                ),
                explorers: nil
            )
        }

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: chainId == UniversalWalletRegistry.solanaDevnet.chainId ? "Solana Devnet" : "Solana",
            assets: [Self.solAsset, Self.usdcAsset],
            xcm: nil,
            nodes: [node],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: chainId == UniversalWalletRegistry.solanaDevnet.chainId ? [.testnet] : nil,
            externalApi: externalApi,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func bitcoinBalanceResult(totalSats: Int64) -> BitcoinBalanceSyncResult {
        let discovered = BitcoinReceiveDiscoveredAddress(
            address: "bc1qunitbitcoinaddress000000000000000000000",
            index: 0,
            path: UniversalWalletDerivationPaths.bitcoinMainnetFirstReceive,
            confirmedSats: totalSats,
            mempoolSats: 0,
            totalSats: totalSats,
            txCount: totalSats > 0 ? 1 : 0,
            used: totalSats > 0
        )
        let discovery = BitcoinReceiveDiscoveryResult(
            addresses: [discovered],
            gapLimit: UniversalWalletRegistry.bitcoinMainnet.defaultGapLimit,
            lastUsedIndex: totalSats > 0 ? 0 : nil,
            nextReceiveAddress: "bc1qnextbitcoinaddress00000000000000000000",
            nextReceiveIndex: totalSats > 0 ? 1 : 0,
            usedAddresses: totalSats > 0 ? [discovered] : []
        )

        return BitcoinBalanceSyncResult(
            confirmedSats: totalSats,
            mempoolSats: 0,
            totalSats: totalSats,
            usedAddresses: discovery.usedAddresses,
            discovery: discovery
        )
    }

    /// SOL was read (2 SOL); no node returned the token accounts.
    private func tokensUnreadResult() -> SolanaBalanceSyncResult {
        let read = solanaBalanceResult(nativeAmount: "2000000000")
        return SolanaBalanceSyncResult(
            wallet: read.wallet,
            networkId: read.networkId,
            chainId: read.chainId,
            syncedAtMillis: read.syncedAtMillis,
            nativeBalance: read.nativeBalance,
            tokenBalances: [],
            balances: [read.nativeBalance],
            tokenBalancesUnavailable: true
        )
    }

    private func solanaBalanceResult(
        nativeAmount: String = "1234567890",
        tokenAmount: String = "42000000",
        tokenAccountId: String = "TokenAccount11111111111111111111111111111",
        tokenDecimals: Int = 6
    ) -> SolanaBalanceSyncResult {
        let native = UniversalWalletIndexedAssetBalance(
            accountId: UniversalWalletRegistry.solanaMainnet.id,
            ecosystem: .solana,
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            assetId: UniversalWalletRegistry.solanaMainnet.nativeAsset.id,
            amount: nativeAmount,
            decimals: UniversalWalletRegistry.solanaMainnet.nativeAsset.decimals,
            isNative: true,
            symbol: UniversalWalletRegistry.solanaMainnet.nativeAsset.symbol,
            name: UniversalWalletRegistry.solanaMainnet.name,
            uiAmountString: "1.23456789",
            syncedAtMillis: 1_715_000_000_000
        )
        let token = UniversalWalletIndexedAssetBalance(
            accountId: UniversalWalletRegistry.solanaMainnet.id,
            ecosystem: .solana,
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            assetId: Self.usdcMint,
            amount: tokenAmount,
            decimals: tokenDecimals,
            isNative: false,
            symbol: "USDC",
            name: "USD Coin",
            uiAmountString: "42",
            tokenAccountId: tokenAccountId,
            contractAddress: Self.usdcMint,
            syncedAtMillis: 1_715_000_000_000
        )

        return SolanaBalanceSyncResult(
            wallet: Self.solanaWallet,
            networkId: UniversalWalletRegistry.solanaMainnet.id,
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            syncedAtMillis: 1_715_000_000_000,
            nativeBalance: native,
            tokenBalances: [token],
            balances: [native, token]
        )
    }

    private static let mnemonic = "legal winner thank year wave sausage worth useful legal winner thank yellow"
    private static let btcAsset = AssetModel(
        id: "BTC",
        name: "Bitcoin",
        symbol: "BTC",
        precision: 8,
        isUtility: true,
        isNative: true
    )
    private static let btcPrecisionMismatchAsset = AssetModel(
        id: "BTC",
        name: "Bitcoin",
        symbol: "BTC",
        precision: 7,
        isUtility: true,
        isNative: true
    )
    private static let solanaWallet = "HAgk14JpMQLgt6rVgv7cBQFJWFto5Dqxi472uT3DKpqk"
    private static let usdcMint = "So11111111111111111111111111111111111111112"
    private static let solAsset = AssetModel(
        id: "SOL",
        name: "Solana",
        symbol: "SOL",
        precision: 9,
        isUtility: true,
        isNative: true
    )
    private static let usdcAsset = AssetModel(
        id: usdcMint,
        name: "USD Coin",
        symbol: "USDC",
        precision: 6,
        isUtility: false,
        isNative: false
    )
    private static let irohaAsset = AssetModel(
        id: "XOR",
        name: "SORA",
        symbol: "XOR",
        precision: 18,
        isUtility: true,
        isNative: true
    )
    private static let irohaToriiAsset = AssetModel(
        id: "xor#sora",
        name: "SORA",
        symbol: "XOR",
        precision: 18,
        isUtility: true,
        isNative: true
    )
    private static let tairaXORAliasResolution = IrohaAssetAliasResolution(
        alias: "xor#universal",
        assetDefinitionID: "6TEAJqbb8oEPmLncoNiMRbLEK6tw",
        assetName: "xor",
        description: nil,
        logo: nil,
        source: "world_state",
        aliasBinding: IrohaAssetDefinitionAliasBinding(
            alias: "xor#universal",
            status: "permanent",
            leaseExpiryMs: nil,
            graceUntilMs: nil,
            boundAtMs: 1_786_967_275_740
        )
    )
    private static let tairaXORDefinition = IrohaAssetDefinitionListItem(
        id: "6TEAJqbb8oEPmLncoNiMRbLEK6tw",
        name: "xor",
        alias: "xor#universal",
        ownedBy: nil,
        metadata: [:],
        aliasBinding: nil,
        spec: IrohaAssetDefinitionSpec(scale: 9)
    )
    private static let minamotoXORAliasResolution = IrohaAssetAliasResolution(
        alias: "xor#universal",
        assetDefinitionID: "6QkzMtaz7jvBUWnMcuqmR59X4JU2",
        assetName: "xor",
        description: nil,
        logo: nil,
        source: "world_state",
        aliasBinding: IrohaAssetDefinitionAliasBinding(
            alias: "xor#universal",
            status: "permanent",
            leaseExpiryMs: nil,
            graceUntilMs: nil,
            boundAtMs: 1_786_967_275_740
        )
    )
    private static let minamotoXORDefinition = IrohaAssetDefinitionListItem(
        id: "6QkzMtaz7jvBUWnMcuqmR59X4JU2",
        name: "xor",
        alias: "xor#universal",
        ownedBy: nil,
        metadata: [:],
        aliasBinding: nil,
        spec: IrohaAssetDefinitionSpec(scale: 9)
    )
    private static let soraXORDefinition = IrohaAssetDefinitionListItem(
        id: "61CtjvNd9T3THAR65GsMVHr82Bjc",
        name: "xor",
        alias: "xor#sora.universal",
        ownedBy: nil,
        metadata: [:],
        aliasBinding: nil,
        spec: IrohaAssetDefinitionSpec(scale: 9)
    )

    private enum TestError: Error {
        case indexerUnavailable
    }
}

private extension AssetModel {
    func chainAssetId(chainId: String) -> ChainAssetId {
        ChainAssetId(chainId: chainId, assetId: id)
    }
}

final class SendDependencyContainerUniversalWalletRoutingTests: XCTestCase {
    func testPrepareDependenciesDoesNotFailClosedForEnabledNativeTransferUniversalWalletChains() async {
        let chainIds = [
            UniversalWalletRegistry.bitcoinMainnet.chainId,
            UniversalWalletRegistry.bitcoinMainnet.id,
            UniversalWalletRegistry.bitcoinTestnet.chainId,
            UniversalWalletRegistry.bitcoinTestnet.id,
            UniversalWalletRegistry.solanaMainnet.chainId,
            UniversalWalletRegistry.solanaMainnet.id,
            UniversalWalletRegistry.solanaDevnet.chainId,
            UniversalWalletRegistry.solanaDevnet.id
        ]

        for chainId in chainIds {
            let chain = makeChain(chainId: chainId)
            let container = SendDepencyContainer(
                wallet: AccountGenerator.generateMetaAccount(),
                operationManager: fearless.OperationManagerFacade.sharedManager
            )

            do {
                _ = try await container.prepareDepencies(
                    chainAsset: ChainAsset(chain: chain, asset: Self.asset)
                )
                XCTFail("Expected missing account for \(chainId)")
            } catch let error as UniversalWalletSendRoutingError {
                XCTFail("Native transfer chain should route to a guarded service, not unsupported error: \(error)")
            } catch ChainAccountFetchingError.accountNotExists {
                continue
            } catch {
                XCTFail("Unexpected error for \(chainId): \(error)")
            }
        }
    }

    #if DEBUG
        func testPrepareDependenciesRoutesNativeTonMainnetToTonTransferService() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let remote = TonTransferRemoteStub()
            let container = SendDepencyContainer(
                wallet: wallet,
                operationManager: fearless.OperationManagerFacade.sharedManager,
                tonRemote: remote,
                tonMnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                tonSendReleasePolicy: .enabledForTests
            )

            let dependencies = try await container.prepareDepencies(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset)
            )

            XCTAssertTrue(dependencies.transferService is TonTransferService)
            XCTAssertEqual(remote.walletStateCallCount, 0)
            XCTAssertEqual(remote.emulateCallCount, 0)
            XCTAssertEqual(remote.broadcastCallCount, 0)
        }

        func testPrepareDependenciesCachesOneTonServiceAcrossConcurrentEstimateAndSubmit() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let remote = TonTransferRemoteStub()
            let container = SendDepencyContainer(
                wallet: wallet,
                operationManager: fearless.OperationManagerFacade.sharedManager,
                tonRemote: remote,
                tonMnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                tonSendReleasePolicy: .enabledForTests
            )
            let chainAsset = ChainAsset(chain: chain, asset: Self.tonAsset)
            async let first = container.prepareDepencies(chainAsset: chainAsset)
            async let second = container.prepareDepencies(chainAsset: chainAsset)
            let (firstDependencies, secondDependencies) = try await(first, second)

            XCTAssertTrue(
                (firstDependencies.transferService as AnyObject) ===
                    (secondDependencies.transferService as AnyObject)
            )

            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let transfer = Transfer(
                chainAsset: chainAsset,
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )
            _ = try await prepareDisplayedTonFee(
                service: firstDependencies.transferService,
                transfer: transfer
            )
            let hash = try await secondDependencies.transferService.submit(transfer: transfer)
            let acknowledged = await secondDependencies.transferService.acknowledgeSubmittedTransfer(
                hash: hash,
                transfer: transfer
            )

            XCTAssertTrue(acknowledged)
            XCTAssertEqual(hash.count, 64)
            XCTAssertEqual(remote.unsignedEmulateCallCount, 1)
            XCTAssertEqual(remote.signedEmulateCallCount, 1)
            XCTAssertEqual(remote.broadcastCallCount, 1)
        }
    #endif

    func testProductionTonSendPolicyIsImmutableDisabledAndCannotBeBypassedByInjection() async throws {
        XCTAssertFalse(TonProductionSendReleasePolicy.production.isEnabled)
        let chain = makeTonTransferChain()
        let wallet = try walletWithTonAccount(chainId: chain.chainId)
        let remote = TonTransferRemoteStub()
        let container = SendDepencyContainer(
            wallet: wallet,
            operationManager: fearless.OperationManagerFacade.sharedManager,
            tonRemote: remote,
            tonMnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic)
        )

        do {
            _ = try await container.prepareDepencies(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset)
            )
            XCTFail("Expected production TON send routing to remain disabled")
        } catch let error as UniversalWalletSendRoutingError {
            XCTAssertEqual(error, .tonProductionSendDisabled)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(remote.walletStateCallCount, 0)
        XCTAssertEqual(remote.emulateCallCount, 0)
        XCTAssertEqual(remote.broadcastCallCount, 0)
    }

    func testProductionTonSendPolicyRejectsCanonicalIdWithoutTonMetadataHints() async throws {
        let chain = makeChain(chainId: TonChainSelection.mainnetChainId)
        XCTAssertTrue(chain.isTonCompatibilityChain)
        let wallet = try walletWithTonAccount(chainId: chain.chainId)
        let remote = TonTransferRemoteStub()
        let container = SendDepencyContainer(
            wallet: wallet,
            operationManager: fearless.OperationManagerFacade.sharedManager,
            tonRemote: remote,
            tonMnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic)
        )

        do {
            _ = try await container.prepareDepencies(
                chainAsset: ChainAsset(chain: chain, asset: Self.asset)
            )
            XCTFail("Expected canonical TON identity to remain disabled without metadata hints")
        } catch let error as UniversalWalletSendRoutingError {
            XCTAssertEqual(error, .tonProductionSendDisabled)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(remote.walletStateCallCount, 0)
        XCTAssertEqual(remote.emulateCallCount, 0)
        XCTAssertEqual(remote.broadcastCallCount, 0)
    }

    #if DEBUG
        func testPrepareDependenciesRejectsJettonBeforeAnyTonRemoteCall() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let remote = TonTransferRemoteStub()
            let jetton = AssetModel(
                id: "jetton-master",
                name: "Jetton",
                symbol: "JET",
                precision: 9,
                isUtility: false,
                isNative: false,
                type: .ormlAsset
            )
            let container = SendDepencyContainer(
                wallet: wallet,
                operationManager: fearless.OperationManagerFacade.sharedManager,
                tonRemote: remote,
                tonMnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                tonSendReleasePolicy: .enabledForTests
            )

            do {
                _ = try await container.prepareDepencies(
                    chainAsset: ChainAsset(chain: chain, asset: jetton)
                )
                XCTFail("Expected unsupported Jetton routing to fail closed")
            } catch let error as UniversalWalletSendRoutingError {
                XCTAssertEqual(error, .unsupported(chainId: "-239/jetton-master"))
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(remote.walletStateCallCount, 0)
            XCTAssertEqual(remote.emulateCallCount, 0)
            XCTAssertEqual(remote.broadcastCallCount, 0)
        }

        func testTonTestnetUsesAppOwnedChainAndExistingUniversalAccount() async throws {
            let chain = UniversalWalletRegistry.tonTestnetChainModel
            let wallet = try walletWithTonAccount(chainId: TonChainSelection.mainnetChainId)
            let remote = TonTransferRemoteStub()
            remote.reviewedSignedOperationOrigin = TonAPIClientFactory.canonicalTestnetOrigin.absoluteString
            let container = SendDepencyContainer(
                wallet: wallet,
                operationManager: fearless.OperationManagerFacade.sharedManager,
                tonRemote: remote,
                tonMnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                tonPendingCoordinator: TonPendingIntentCoordinator(),
                tonSendReleasePolicy: .production
            )
            let chainAsset = ChainAsset(chain: chain, asset: try XCTUnwrap(chain.assets.first))
            let dependencies = try await container.prepareDepencies(chainAsset: chainAsset)
            let service = try XCTUnwrap(dependencies.transferService as? TonTransferService)
            let transfer = Transfer(
                chainAsset: chainAsset,
                amount: BigUInt(100_000_000),
                receiver: try TonKeyDerivation.deriveAccount(mnemonic: Self.otherMnemonic).testnetNonBounceable,
                tip: nil,
                appId: nil
            )
            let fee = try await prepareDisplayedTonFee(service: service, transfer: transfer)
            let hash = try await service.submit(transfer: transfer)
            XCTAssertEqual(fee, BigUInt(1))
            XCTAssertEqual(hash.count, 64)
            XCTAssertEqual(remote.broadcastBocs, [try XCTUnwrap(remote.emulatedBocs.last)])
        }

        func testPrepareDependenciesRejectsTonTestnetWithMainnetEndpointBeforeAnyRemoteCall() async throws {
            let chain = makeTonTransferChain(chainId: TonChainSelection.testnetChainId)
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let remote = TonTransferRemoteStub()
            let container = SendDepencyContainer(
                wallet: wallet,
                operationManager: fearless.OperationManagerFacade.sharedManager,
                tonRemote: remote,
                tonMnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                tonSendReleasePolicy: .enabledForTests
            )

            do {
                _ = try await container.prepareDepencies(
                    chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset)
                )
                XCTFail("Expected TON testnet routing to fail closed")
            } catch let error as UniversalWalletSendRoutingError {
                XCTAssertEqual(error, .unsupported(chainId: TonChainSelection.testnetChainId))
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(remote.walletStateCallCount, 0)
            XCTAssertEqual(remote.emulateCallCount, 0)
            XCTAssertEqual(remote.broadcastCallCount, 0)
        }

        func testTonTransferServiceBindsMnemonicSenderAndBroadcastsEmulatedBoc() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let remote = TonTransferRemoteStub()
            let service = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: remote,
                mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                pendingCoordinator: TonPendingIntentCoordinator(),
                clock: { 1_700_000_000 }
            )
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )

            let fee = try await prepareDisplayedTonFee(service: service, transfer: transfer)
            let hash = try await service.submit(transfer: transfer)

            XCTAssertEqual(fee, BigUInt(1))
            XCTAssertEqual(hash.count, 64)
            XCTAssertEqual(remote.walletStateCallCount, 2)
            XCTAssertEqual(remote.emulateCallCount, 2)
            XCTAssertEqual(remote.broadcastCallCount, 1)
            XCTAssertEqual(remote.broadcastBocs, [try XCTUnwrap(remote.emulatedBocs.last)])
        }

        func testTonQuoteCannotSubmitUntilExactPresentationIsAcknowledged() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let remote = TonTransferRemoteStub()
            let mnemonicProvider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
            let service = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: remote,
                mnemonicProvider: mnemonicProvider,
                pendingCoordinator: TonPendingIntentCoordinator(),
                clock: { 1_700_000_000 }
            )
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )
            let received = expectation(description: "staged TON quote")
            let listener = TonFeePresentationListenerStub(expectation: received)
            service.subscribeForFee(transfer: transfer, listener: listener)
            await fulfillment(of: [received], timeout: 2)
            let walletCallsAfterQuote = remote.walletStateCallCount
            let emulationCallsAfterQuote = remote.emulateCallCount

            do {
                _ = try await service.submit(transfer: transfer)
                XCTFail("A staged but undisplayed TON quote was submitted")
            } catch TransferServiceError.transferFailed {}
            XCTAssertEqual(mnemonicProvider.callCount, 0)
            XCTAssertEqual(remote.walletStateCallCount, walletCallsAfterQuote)
            XCTAssertEqual(remote.emulateCallCount, emulationCallsAfterQuote)
            XCTAssertEqual(remote.broadcastCallCount, 0)

            let presentationAccepted = await service.confirmFeePresentation(
                id: try XCTUnwrap(listener.presentationID),
                fee: try XCTUnwrap(listener.fee)
            )
            XCTAssertTrue(presentationAccepted)
            _ = try await service.submit(transfer: transfer)
            XCTAssertEqual(mnemonicProvider.callCount, 1)
            XCTAssertEqual(remote.signedEmulateCallCount, 1)
            XCTAssertEqual(remote.broadcastCallCount, 1)
        }

        func testTonDirectEstimateNeverAuthorizesSubmission() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let remote = TonTransferRemoteStub()
            let mnemonicProvider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
            let service = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: remote,
                mnemonicProvider: mnemonicProvider,
                pendingCoordinator: TonPendingIntentCoordinator(),
                clock: { 1_700_000_000 }
            )
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )

            _ = try await service.estimateFee(for: transfer)
            do {
                _ = try await service.submit(transfer: transfer)
                XCTFail("A fee calculated without an opaque presentation ID authorized submission")
            } catch TransferServiceError.transferFailed {}

            XCTAssertEqual(mnemonicProvider.callCount, 0)
            XCTAssertEqual(remote.signedEmulateCallCount, 0)
            XCTAssertEqual(remote.broadcastCallCount, 0)
        }

        func testTonUnsubscribeSynchronouslyRevokesQuoteBeforeImmediateSubmit() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let remote = TonTransferRemoteStub()
            let mnemonicProvider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
            let service = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: remote,
                mnemonicProvider: mnemonicProvider,
                pendingCoordinator: TonPendingIntentCoordinator(),
                clock: { 1_700_000_000 }
            )
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )
            _ = try await prepareDisplayedTonFee(service: service, transfer: transfer)
            let walletCallsAfterQuote = remote.walletStateCallCount
            let emulationCallsAfterQuote = remote.emulateCallCount

            service.unsubscribe()
            do {
                _ = try await service.submit(transfer: transfer)
                XCTFail("An unsubscribed TON quote was submitted")
            } catch TransferServiceError.transferFailed {}

            XCTAssertEqual(mnemonicProvider.callCount, 0)
            XCTAssertEqual(remote.walletStateCallCount, walletCallsAfterQuote)
            XCTAssertEqual(remote.emulateCallCount, emulationCallsAfterQuote)
            XCTAssertEqual(remote.broadcastCallCount, 0)
        }

        func testTonRestartRecoverySucceedsWithoutMnemonicAndWithoutNewBearer() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )
            let journal = TonInMemoryPendingIntentJournal()
            let firstRemote = TonTransferRemoteStub()
            firstRemote.reconciliationResult = .notFound
            let firstService = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: firstRemote,
                mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                pendingCoordinator: TonPendingIntentCoordinator(journal: journal),
                clock: { 1_700_000_000 }
            )
            _ = try await prepareDisplayedTonFee(service: firstService, transfer: transfer)
            let oldHash: String
            do {
                _ = try await firstService.submit(transfer: transfer)
                return XCTFail("Expected first outcome to remain unknown")
            } catch let TransferServiceError.tonBroadcastOutcomeUnknown(messageHashHex) {
                oldHash = messageHashHex
            }

            let missingMnemonic = CountingUniversalWalletMnemonicProvider(mnemonic: nil)
            let recoveryRemote = TonTransferRemoteStub()
            recoveryRemote.reconciliationResult = .confirmed
            let recoveryService = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: recoveryRemote,
                mnemonicProvider: missingMnemonic,
                pendingCoordinator: TonPendingIntentCoordinator(journal: journal),
                clock: { 1_700_000_000 }
            )
            let recoveredHash = try await recoveryService.submit(transfer: transfer)

            XCTAssertEqual(recoveredHash, oldHash)
            XCTAssertEqual(missingMnemonic.callCount, 0)
            XCTAssertEqual(recoveryRemote.reconcileCallCount, 1)
            XCTAssertEqual(recoveryRemote.walletStateCallCount, 0)
            XCTAssertEqual(recoveryRemote.emulateCallCount, 0)
            XCTAssertEqual(recoveryRemote.broadcastCallCount, 0)
        }

        func testTonDifferentIntentRecoveryNeverReturnsThePriorHashAsNewSuccess() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let chainAsset = ChainAsset(chain: chain, asset: Self.tonAsset)
            let priorTransfer = Transfer(
                chainAsset: chainAsset,
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )
            let newTransfer = Transfer(
                chainAsset: chainAsset,
                amount: BigUInt(100_000_001),
                receiver: recipient,
                tip: nil,
                appId: nil
            )
            let journal = TonInMemoryPendingIntentJournal()
            let firstRemote = TonTransferRemoteStub()
            firstRemote.reconciliationResult = .notFound
            let firstService = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: firstRemote,
                mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                pendingCoordinator: TonPendingIntentCoordinator(journal: journal),
                clock: { 1_700_000_000 }
            )
            _ = try await prepareDisplayedTonFee(service: firstService, transfer: priorTransfer)
            let priorHash: String
            do {
                _ = try await firstService.submit(transfer: priorTransfer)
                return XCTFail("Expected the prior transfer outcome to remain unknown")
            } catch let TransferServiceError.tonBroadcastOutcomeUnknown(messageHashHex) {
                priorHash = messageHashHex
            }

            let mnemonicProvider = CountingUniversalWalletMnemonicProvider(mnemonic: nil)
            let recoveryRemote = TonTransferRemoteStub()
            recoveryRemote.reconciliationResult = .confirmed
            let recoveryService = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: recoveryRemote,
                mnemonicProvider: mnemonicProvider,
                pendingCoordinator: TonPendingIntentCoordinator(journal: journal),
                clock: { 1_700_000_000 }
            )
            let recoveredIdentity: TonTransferIntentIdentity
            do {
                _ = try await recoveryService.submit(transfer: newTransfer)
                return XCTFail("The prior transfer hash was reported as the new transfer's success")
            } catch let TransferServiceError.tonPriorTransferConfirmed(identity, messageHashHex) {
                recoveredIdentity = identity
                XCTAssertEqual(messageHashHex, priorHash)
                XCTAssertEqual(identity.amountNanotons, priorTransfer.amount.description)
            }

            XCTAssertEqual(mnemonicProvider.callCount, 0)
            XCTAssertEqual(recoveryRemote.reconcileCallCount, 1)
            XCTAssertEqual(recoveryRemote.walletStateCallCount, 0)
            XCTAssertEqual(recoveryRemote.emulateCallCount, 0)
            XCTAssertEqual(recoveryRemote.broadcastCallCount, 0)
            let acknowledged = await recoveryService.acknowledgeRecoveredTransfer(
                hash: priorHash,
                identity: recoveredIdentity
            )
            XCTAssertTrue(acknowledged)
        }

        func testTonPriorTransferThatNobodyCanVerifyIsReportedOnceItWasSeenTheNextOneGoes() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let transfer = try Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: TonKeyDerivation.deriveAccount(mnemonic: Self.otherMnemonic).addressBounceable,
                tip: nil,
                appId: nil
            )
            let coordinator = TonPendingIntentCoordinator(journal: TonInMemoryPendingIntentJournal())
            let remote = TonTransferRemoteStub()
            remote.reconciliationResult = .notFound
            func service(now: UInt64) -> TonTransferService {
                TonTransferService(
                    wallet: wallet,
                    chain: chain,
                    remote: remote,
                    mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                    pendingCoordinator: coordinator,
                    clock: { now }
                )
            }
            let first = service(now: 1_700_000_000)
            _ = try await prepareDisplayedTonFee(service: first, transfer: transfer)
            var priorHash: String?
            do {
                _ = try await first.submit(transfer: transfer)
            } catch let TransferServiceError.tonBroadcastOutcomeUnknown(messageHashHex) {
                priorHash = messageHashHex
            }
            let hash = try XCTUnwrap(priorHash)

            let later = service(now: 1_700_000_000 + 3600)
            _ = try await prepareDisplayedTonFee(service: later, transfer: transfer)
            var recovered: TonTransferIntentIdentity?
            do {
                _ = try await later.submit(transfer: transfer)
            } catch let TransferServiceError.tonPriorTransferUnverified(identity, messageHashHex) {
                recovered = identity
                XCTAssertEqual(messageHashHex, hash)
            }
            let identity = try XCTUnwrap(recovered)
            XCTAssertEqual(remote.broadcastMessageHashes, [hash])

            let acknowledged = await later.acknowledgeRecoveredTransfer(hash: hash, identity: identity)
            XCTAssertTrue(acknowledged)
            remote.reconciliationResult = .confirmed
            _ = try await prepareDisplayedTonFee(service: later, transfer: transfer)
            let sent = try await later.submit(transfer: transfer)
            XCTAssertNotEqual(sent, hash)
            XCTAssertEqual(remote.broadcastMessageHashes, [hash, sent])
        }
    #endif

    func testTonFeeEstimateNeverRequestsMnemonicOrProducesSignedEmulation() async throws {
        let chain = makeTonTransferChain()
        let wallet = try walletWithTonAccount(chainId: chain.chainId)
        let recipient = try TonKeyDerivation.deriveAccount(
            mnemonic: Self.otherMnemonic
        ).addressBounceable
        let remote = TonTransferRemoteStub()
        let mnemonicProvider = CountingUniversalWalletMnemonicProvider(
            mnemonic: Self.mnemonic
        )
        let service = TonTransferService(
            wallet: wallet,
            chain: chain,
            remote: remote,
            mnemonicProvider: mnemonicProvider,
            clock: { 1_700_000_000 }
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
            amount: BigUInt(100_000_000),
            receiver: recipient,
            tip: nil,
            appId: nil
        )

        let estimatedFee = try await service.estimateFee(for: transfer)

        XCTAssertEqual(estimatedFee, BigUInt(1))
        XCTAssertEqual(mnemonicProvider.callCount, 0)
        XCTAssertEqual(remote.unsignedEmulateCallCount, 1)
        XCTAssertEqual(remote.signedEmulateCallCount, 0)
        XCTAssertEqual(remote.broadcastCallCount, 0)
    }

    func testTonFeePaymentAssetIgnoresAdditionalUnorderedUtilityAssets() {
        let hostileUtility = AssetModel(
            id: "hostile-utility",
            name: "Hostile Utility",
            symbol: "HST",
            precision: 2,
            isUtility: true,
            isNative: false,
            type: .ormlAsset
        )
        let chain = makeTonTransferChain(assets: [hostileUtility, Self.tonAsset])
        let selectedTon = ChainAsset(chain: chain, asset: Self.tonAsset)

        let feeAsset = WalletSendConfirmInteractor.resolveFeePaymentChainAsset(
            for: selectedTon
        )

        XCTAssertEqual(feeAsset?.asset.id, Self.tonAsset.id)
        XCTAssertEqual(feeAsset?.asset.symbol, "TON")
        XCTAssertEqual(feeAsset?.asset.precision, 9)
    }

    #if !DEBUG
        func testReleaseTonTransferSubmitFailsBeforeMnemonicOrRemoteWork() async {
            let chain = makeChain(chainId: TonChainSelection.mainnetChainId)
            let mnemonicProvider = CountingUniversalWalletMnemonicProvider(
                mnemonic: Self.mnemonic
            )
            let remote = TonTransferRemoteStub()
            let service = TonTransferService(
                wallet: AccountGenerator.generateMetaAccount(),
                chain: chain,
                remote: remote,
                mnemonicProvider: mnemonicProvider,
                clock: { 1_700_000_000 }
            )
            let invalidTransfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.asset),
                amount: 0,
                receiver: "intentionally invalid",
                tip: nil,
                appId: nil
            )

            do {
                _ = try await service.submit(transfer: invalidTransfer)
                XCTFail("Expected Release TON submit to remain disabled")
            } catch TransferServiceError.tonProductionSendDisabled {
                // Expected before transfer resolution, mnemonic lookup, or remote work.
            } catch {
                XCTFail("Unexpected Release TON submit error: \(error)")
            }

            XCTAssertEqual(mnemonicProvider.callCount, 0)
            XCTAssertEqual(remote.walletStateCallCount, 0)
            XCTAssertEqual(remote.emulateCallCount, 0)
            XCTAssertEqual(remote.broadcastCallCount, 0)
        }
    #endif

    #if DEBUG
        func testTonTransferServicePreservesExactUnknownOutcomeHash() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let remote = TonTransferRemoteStub()
            remote.reconciliationResult = .notFound
            let service = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: remote,
                mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                pendingCoordinator: TonPendingIntentCoordinator(),
                clock: { 1_700_000_000 }
            )
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )

            _ = try await prepareDisplayedTonFee(service: service, transfer: transfer)
            do {
                _ = try await service.submit(transfer: transfer)
                XCTFail("Expected an explicitly unknown broadcast outcome")
            } catch let TransferServiceError.tonBroadcastOutcomeUnknown(messageHashHex) {
                XCTAssertEqual(messageHashHex, remote.broadcastMessageHashes.first)
                XCTAssertEqual(messageHashHex.count, 64)
            } catch {
                XCTFail("Unexpected TON submit error: \(error)")
            }
            XCTAssertEqual(remote.broadcastCallCount, 1)
        }

        func testTonTransferServiceRejectsMnemonicMismatchBeforeRemoteCalls() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable
            let remote = TonTransferRemoteStub()
            let service = TonTransferService(
                wallet: wallet,
                chain: chain,
                remote: remote,
                mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.otherMnemonic),
                pendingCoordinator: TonPendingIntentCoordinator(),
                clock: { 1_700_000_000 }
            )
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                amount: BigUInt(100_000_000),
                receiver: recipient,
                tip: nil,
                appId: nil
            )

            _ = try await prepareDisplayedTonFee(service: service, transfer: transfer)
            let walletCallsBeforeSubmit = remote.walletStateCallCount
            let emulationCallsBeforeSubmit = remote.emulateCallCount
            do {
                _ = try await service.submit(transfer: transfer)
                XCTFail("Expected mismatched TON mnemonic to fail closed")
            } catch TransferServiceError.transferFailed {}

            XCTAssertEqual(remote.walletStateCallCount, walletCallsBeforeSubmit)
            XCTAssertEqual(remote.emulateCallCount, emulationCallsBeforeSubmit)
            XCTAssertEqual(remote.unsignedEmulateCallCount, 1)
            XCTAssertEqual(remote.signedEmulateCallCount, 0)
            XCTAssertEqual(remote.broadcastCallCount, 0)
        }
    #endif

    #if DEBUG
        func testTonTransferServiceRejectsUnsupportedTipAndAppIdBeforeRemoteCalls() async throws {
            let chain = makeTonTransferChain()
            let wallet = try walletWithTonAccount(chainId: chain.chainId)
            let recipient = try TonKeyDerivation.deriveAccount(
                mnemonic: Self.otherMnemonic
            ).addressBounceable

            let unsupportedFields: [(tip: BigUInt?, appId: BigUInt?)] = [
                (BigUInt(1), nil),
                (nil, BigUInt(1)),
                (BigUInt(1), BigUInt(1))
            ]
            for (tip, appId) in unsupportedFields {
                let remote = TonTransferRemoteStub()
                let service = TonTransferService(
                    wallet: wallet,
                    chain: chain,
                    remote: remote,
                    mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic),
                    pendingCoordinator: TonPendingIntentCoordinator(),
                    clock: { 1_700_000_000 }
                )
                let transfer = Transfer(
                    chainAsset: ChainAsset(chain: chain, asset: Self.tonAsset),
                    amount: BigUInt(100_000_000),
                    receiver: recipient,
                    tip: tip,
                    appId: appId
                )

                do {
                    _ = try await service.submit(transfer: transfer)
                    XCTFail("Expected unsupported TON fields to fail closed")
                } catch TransferServiceError.transferFailed {}

                XCTAssertEqual(remote.walletStateCallCount, 0)
                XCTAssertEqual(remote.emulateCallCount, 0)
                XCTAssertEqual(remote.broadcastCallCount, 0)
            }
        }
    #endif

    func testProductionSendDependenciesRejectIrohaBeforeServiceConstruction() async throws {
        for chainId in [
            UniversalWalletRegistry.taira.chainId,
            UniversalWalletRegistry.nexus.chainId
        ] {
            let chain = makeIrohaChain(chainId: chainId)
            let wallet = AccountGenerator.generateMetaAccount()
            let container = SendDepencyContainer(
                wallet: wallet,
                operationManager: fearless.OperationManagerFacade.sharedManager
            )

            do {
                _ = try await container.prepareDepencies(
                    chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset)
                )
                XCTFail("Expected Iroha send routing to remain disabled for \(chainId)")
            } catch let error as UniversalWalletSendRoutingError {
                XCTAssertEqual(error, .irohaProductionSendDisabled)
            } catch {
                XCTFail("Unexpected Iroha send-routing error: \(error)")
            }
        }
    }

    func testIrohaTransferServiceBuildsSignerRequestAndSubmitsNorito() async throws {
        let chain = makeIrohaChain(
            chainId: UniversalWalletRegistry.taira.chainId,
            historyBaseURL: "https://taira.sora.org"
        )
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let sourceAddress = try IrohaKeyDerivation.deriveAddress(
            mnemonic: Self.mnemonic,
            chainDiscriminant: UniversalWalletRegistry.taira.chainDiscriminant
        ).i105
        let recipientAddress = try IrohaAddressCodec.encode(
            publicKeyHex: String(repeating: "11", count: 32),
            chainDiscriminant: UniversalWalletRegistry.taira.chainDiscriminant
        )
        let toriiClient = IrohaSubmitClientStub()
        let signer = IrohaTransferSignerStub()
        let service = IrohaTransferService(
            wallet: wallet,
            chain: chain,
            toriiClient: toriiClient,
            signer: signer,
            mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic)
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
            amount: BigUInt("1250000000000000000"),
            receiver: recipientAddress,
            tip: nil,
            appId: nil
        )

        do {
            _ = try await service.estimateFee(for: transfer)
            XCTFail("No verified price for this adapter")
        } catch TransferServiceError.cannotEstimateFee {}
        let hash = try await service.submit(transfer: transfer)

        XCTAssertEqual(toriiClient.settlementChecks, 1)
        XCTAssertEqual(hash, Self.signedTransactionHash)
        XCTAssertEqual(toriiClient.lastSubmittedNorito, Self.signedTransaction)
        XCTAssertEqual(toriiClient.lastSubmitBaseURL, "https://taira.sora.org")
        XCTAssertEqual(toriiClient.verifiedLedger, .taira)
        XCTAssertTrue(toriiClient.checkedStatus)
        XCTAssertEqual(signer.lastRequest?.amount, "1.25")
        XCTAssertEqual(signer.lastRequest?.assetDefinitionId, Self.irohaAsset.id)
        XCTAssertEqual(signer.lastRequest?.authority, sourceAddress)
        XCTAssertEqual(signer.lastRequest?.chainId, UniversalWalletRegistry.taira.protocolChainId)
        XCTAssertEqual(signer.lastRequest?.derivationPath, UniversalWalletDerivationPaths.irohaDefault)
        XCTAssertEqual(signer.lastRequest?.destinationAccountId, recipientAddress)
        XCTAssertEqual(signer.lastRequest?.metadata, IrohaTransactionMetadata.none)
        XCTAssertEqual(signer.lastRequest?.metadata.values, [:])
        XCTAssertEqual(signer.lastRequest?.network, "taira")
        XCTAssertEqual(
            signer.lastRequest?.signingPublicKeyHex,
            try IrohaKeyDerivation.deriveAccount(mnemonic: Self.mnemonic).publicKeyHex
        )
        XCTAssertEqual(signer.lastRequest?.sourceAccountId, sourceAddress)
        XCTAssertEqual(signer.lastRequest?.sourceAssetId, "\(Self.irohaAsset.id)#\(sourceAddress)")
    }

    func testIrohaTransferServiceBuildsNexusSignerRequestAndSubmitsNorito() async throws {
        let chain = makeIrohaChain(
            chainId: UniversalWalletRegistry.nexus.chainId,
            historyBaseURL: "https://minamoto.sora.org"
        )
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let sourceAddress = try IrohaKeyDerivation.deriveAddress(
            mnemonic: Self.mnemonic,
            chainDiscriminant: UniversalWalletRegistry.nexus.chainDiscriminant
        ).i105
        let recipientAddress = try IrohaAddressCodec.encode(
            publicKeyHex: String(repeating: "22", count: 32),
            chainDiscriminant: UniversalWalletRegistry.nexus.chainDiscriminant
        )
        let toriiClient = IrohaSubmitClientStub()
        let signer = IrohaTransferSignerStub()
        let service = IrohaTransferService(
            wallet: wallet,
            chain: chain,
            toriiClient: toriiClient,
            signer: signer,
            mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic)
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
            amount: BigUInt("1250000000000000000"),
            receiver: recipientAddress,
            tip: nil,
            appId: nil
        )

        do {
            _ = try await service.estimateFee(for: transfer)
            XCTFail("No verified price for this adapter")
        } catch TransferServiceError.cannotEstimateFee {}
        let hash = try await service.submit(transfer: transfer)

        XCTAssertEqual(toriiClient.settlementChecks, 1)
        XCTAssertEqual(hash, Self.signedTransactionHash)
        XCTAssertEqual(toriiClient.lastSubmittedNorito, Self.signedTransaction)
        XCTAssertEqual(toriiClient.lastSubmitBaseURL, "https://minamoto.sora.org")
        XCTAssertEqual(toriiClient.verifiedLedger, .minamoto)
        XCTAssertTrue(toriiClient.checkedStatus)
        XCTAssertEqual(signer.lastRequest?.amount, "1.25")
        XCTAssertEqual(signer.lastRequest?.assetDefinitionId, Self.irohaAsset.id)
        XCTAssertEqual(signer.lastRequest?.authority, sourceAddress)
        XCTAssertEqual(signer.lastRequest?.chainId, UniversalWalletRegistry.nexus.chainId)
        XCTAssertEqual(signer.lastRequest?.derivationPath, UniversalWalletDerivationPaths.irohaDefault)
        XCTAssertEqual(signer.lastRequest?.destinationAccountId, recipientAddress)
        XCTAssertEqual(signer.lastRequest?.metadata, IrohaTransactionMetadata.none)
        XCTAssertEqual(signer.lastRequest?.metadata.values, [:])
        XCTAssertEqual(signer.lastRequest?.network, "nexus")
        XCTAssertEqual(
            signer.lastRequest?.signingPublicKeyHex,
            try IrohaKeyDerivation.deriveAccount(mnemonic: Self.mnemonic).publicKeyHex
        )
        XCTAssertEqual(signer.lastRequest?.sourceAccountId, sourceAddress)
        XCTAssertEqual(signer.lastRequest?.sourceAssetId, "\(Self.irohaAsset.id)#\(sourceAddress)")
    }

    #if targetEnvironment(simulator)
    /// Opt-in simulator test. Only the random public address and payment hash
    /// cross the process boundary. The runner verifies the faucet independently.
    func testDisposableTairaWalletPayment() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let run = environment["FEARLESS_TAIRA_TEST_RUN"], UUID(uuidString: run) != nil,
              let to = environment["FEARLESS_DISPOSABLE_TAIRA_RECIPIENT"] else {
            throw XCTSkip("Requires an explicitly authorized disposable Taira faucet run.")
        }
        let ledger = NativeXorTransfer.Ledger.taira
        guard try IrohaAddressCodec.parse(to, expectedDiscriminant: ledger.prefix).i105 == to else {
            return XCTFail("Expected a disposable Taira recipient.")
        }
        let phrase = try IRMnemonicCreator().randomMnemonic(.entropy256).toString()
        let source = try IrohaKeyDerivation.deriveAddress(mnemonic: phrase, chainDiscriminant: ledger.prefix)
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.taira.chainId, historyBaseURL: ledger.origin)
        let account = ChainAccountModel(chainId: chain.chainId, accountId: source.account.publicKey,
                                        publicKey: source.account.publicKey, cryptoType: CryptoType.ed25519.rawValue, ethereumBased: false)
        let wallet = AccountGenerator.generateMetaAccount(with: [account])
        let client = IrohaToriiClient()
        let service = IrohaTransferService(wallet: wallet, chain: chain, toriiClient: client,
                                           signer: ReviewedIrohaTransferSigner(
                                               ledger: ledger, approvedFee: NativeXorTransfer.Fee.transfer.limit
                                           ),
                                           mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: phrase))
        let asset = AssetModel(id: ledger.xor, name: "XOR", symbol: "XOR", precision: 9, isUtility: true, isNative: true)
        let transfer = Transfer(chainAsset: ChainAsset(chain: chain, asset: asset), amount: BigUInt(500_000_000),
                                receiver: to, tip: nil, appId: nil)
        let fee = try await service.estimateFee(for: transfer)
        guard fee == 10_000_000 else { return XCTFail("Unexpected Taira fee.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(run)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let funded = folder.appendingPathComponent("funded")
        try Data(source.i105.utf8).write(to: folder.appendingPathComponent("address"), options: .atomic)
        // Public faucet proofs can take several minutes under load. No signed payment
        // exists during this wait. The service rechecks the live terms after funding.
        let deadline = Date().addingTimeInterval(900)
        while !FileManager.default.fileExists(atPath: funded.path), Date() < deadline {
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard FileManager.default.fileExists(atPath: funded.path),
              try String(contentsOf: funded, encoding: .utf8) == source.i105 else {
            return XCTFail("No verified Taira funding was received before the simulator deadline.")
        }
        let balances = try await client.accountAssets(accountID: source.i105, baseURL: ledger.origin)
        guard balances.nextCursor == nil, balances.items.count == 1, let holding = balances.items.first,
              holding.asset == ledger.xor, holding.scope == "global", holding.accountID == source.i105, holding.quantity == "25000"
        else { return XCTFail("Unexpected Taira faucet balance.") }
        let hash = try await service.submit(transfer: transfer)
        print("Applied disposable Taira transaction " + hash)
    }
    #endif

    func testReviewedXorServiceRechecksTermsAndWaitsForMatchingSettlement() async throws {
        try removePendingXorPayments()
        defer { try? removePendingXorPayments() }
        let ledger = NativeXorTransfer.Ledger.taira
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.taira.chainId, historyBaseURL: ledger.origin)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let asset = AssetModel(id: ledger.xor, name: "XOR", symbol: "XOR", precision: 9, isUtility: true, isNative: true)
        let client = IrohaSubmitClientStub()
        let expected = "0d13b33099738791e497d16c64d90115d3ddab50abffff887821ffd3c6d4ccd5"
        client.reviewedHash = expected
        let signer = ReviewedIrohaTransferSigner(ledger: ledger, approvedFee: "0.01", clock: { 1_797_033_600_000 })
        let provider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
        let service = IrohaTransferService(wallet: wallet, chain: chain, toriiClient: client, signer: signer,
                                           mnemonicProvider: provider)
        let recipient = try IrohaAddressCodec.encode(
            publicKeyHex: "9a676c350154f7b7183c5b2f44a49f926a75967260840f43062afdcf4259b995", chainDiscriminant: ledger.prefix
        )
        let transfer = Transfer(chainAsset: ChainAsset(chain: chain, asset: asset), amount: BigUInt(500_000_000),
                                receiver: recipient, tip: nil, appId: nil)
        let fee = try await service.estimateFee(for: transfer)
        XCTAssertEqual(fee, 10_000_000)
        XCTAssertEqual(provider.callCount, 0)
        let hash = try await service.submit(transfer: transfer)
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(client.termChecks, 2)
        XCTAssertEqual(client.lastSubmitBaseURL, ledger.origin)
        XCTAssertEqual(hash, expected)
        XCTAssertEqual(client.settlementChecks, 1)
        client.reviewedHash = nil
        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Fee verification was unavailable")
        } catch NativeXorTransfer.Failure.unavailableFee {}
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(client.settlementChecks, 1)
    }

    /// On data model 5 the first transaction of an account also writes its key, and the node refuses a lower fee limit.
    func testReviewedXorServiceApprovesTheKeyRecordOfAFirstPayment() async throws {
        try XCTSkipUnless(IrohaPinnedLedger.taira.dataModel == .committed, "Taira runs data model 4, which records no key.")
        try removePendingXorPayments()
        defer { try? removePendingXorPayments() }
        let ledger = NativeXorTransfer.Ledger.taira
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.taira.chainId, historyBaseURL: ledger.origin)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let asset = AssetModel(id: ledger.xor, name: "XOR", symbol: "XOR", precision: 9, isUtility: true, isNative: true)
        let client = IrohaSubmitClientStub()
        let expected = "89c14c01804c189e687e0246a57eba4562bacd9ee639689fce4fcbbae4d44103"
        client.reviewedHash = expected
        client.fee = .transferAndKey
        let provider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
        let recipient = try IrohaAddressCodec.encode(
            publicKeyHex: "9a676c350154f7b7183c5b2f44a49f926a75967260840f43062afdcf4259b995", chainDiscriminant: ledger.prefix
        )
        let transfer = Transfer(chainAsset: ChainAsset(chain: chain, asset: asset), amount: BigUInt(500_000_000),
                                receiver: recipient, tip: nil, appId: nil)
        func service(approving fee: String) -> IrohaTransferService {
            IrohaTransferService(
                wallet: wallet, chain: chain, toriiClient: client,
                signer: ReviewedIrohaTransferSigner(ledger: ledger, approvedFee: fee, clock: { 1_797_033_600_000 }),
                mnemonicProvider: provider
            )
        }
        let quoted = try await service(approving: "0.01").estimateFee(for: transfer)
        XCTAssertEqual(quoted, 17_150_000)
        do {
            _ = try await service(approving: "0.01").submit(transfer: transfer)
            XCTFail("Signed a limit that the node refuses")
        } catch NativeXorTransfer.Failure.unavailableFee {}
        client.quantity = "0.517149999"
        do {
            _ = try await service(approving: "0.01715").submit(transfer: transfer)
            XCTFail("Paid without the balance for the key record")
        } catch TransferServiceError.transferFailed {}
        XCTAssertEqual(provider.callCount, 0)
        XCTAssertEqual(client.submitCount, 0)
        client.quantity = "0.51715"
        let hash = try await service(approving: "0.01715").submit(transfer: transfer)
        XCTAssertEqual(hash, expected)
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(client.submitCount, 1)
    }

    func testReviewedXorChecksGlobalBalanceBeforeKeysAndRetriesWithoutSigning() async throws {
        try removePendingXorPayments()
        defer { try? removePendingXorPayments() }
        let ledger = NativeXorTransfer.Ledger.taira
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.taira.chainId, historyBaseURL: ledger.origin)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let asset = AssetModel(id: ledger.xor, name: "XOR", symbol: "XOR", precision: 9, isUtility: true, isNative: true)
        let client = IrohaSubmitClientStub()
        client.reviewedHash = "0d13b33099738791e497d16c64d90115d3ddab50abffff887821ffd3c6d4ccd5"
        let signer = ReviewedIrohaTransferSigner(ledger: ledger, approvedFee: "0.01", clock: { 1_797_033_600_000 })
        let provider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
        let service = IrohaTransferService(wallet: wallet, chain: chain, toriiClient: client, signer: signer, mnemonicProvider: provider)
        let recipient = try IrohaAddressCodec.encode(
            publicKeyHex: "9a676c350154f7b7183c5b2f44a49f926a75967260840f43062afdcf4259b995", chainDiscriminant: ledger.prefix
        )
        let transfer = Transfer(chainAsset: ChainAsset(chain: chain, asset: asset), amount: BigUInt(500_000_000),
                                receiver: recipient, tip: nil, appId: nil)
        for test in ["0.509999999", "0.5100000001", "2e2", "other", "local", "duplicate", "cursor"] {
            client.quantity = test.first?.isNumber == true ? test : "1"
            client.scope = test == "local" ? "local" : "global"
            client.otherOwner = test == "other"
            client.cursorLoop = test == "cursor"
            client.duplicate = test == "duplicate"
            do {
                _ = try await service.submit(transfer: transfer)
                XCTFail("Unspendable balance accepted")
            } catch {}
            XCTAssertEqual(provider.callCount, 0)
            XCTAssertEqual(client.submitCount, 0)
        }
        client.quantity = "0.51"
        client.cursorLoop = false
        client.wrongReceipt = true
        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Conflicting receipt")
        } catch TransferServiceError.transferFailed {}
        XCTAssertEqual(provider.callCount, 1)
        client.quantity = "0"
        // The applied payment has no verified receipt, so it stays reserved. A retry
        // only checks its status: it never signs, resends or reports it settled.
        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Reported a payment without a verified receipt")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("Do not resend"))
            XCTAssertTrue(reason.contains(try XCTUnwrap(client.reviewedHash)))
        }
        XCTAssertEqual(provider.callCount, 1)
        XCTAssertEqual(client.submitCount, 1)
    }

    func testReviewedXorServiceRefusesMainnetBeforeAccessingKeysOrTorii() async throws {
        let ledger = try XCTUnwrap(NativeXorTransfer.Ledger.allCases.first { $0 != .taira })
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.nexus.chainId, historyBaseURL: ledger.origin)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let client = IrohaSubmitClientStub()
        let provider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
        let service = IrohaTransferService(wallet: wallet, chain: chain, toriiClient: client,
                                          signer: ReviewedIrohaTransferSigner(ledger: ledger, approvedFee: "0.01"),
                                          mnemonicProvider: provider)
        let asset = AssetModel(id: ledger.xor, name: "XOR", symbol: "XOR", precision: 9, isUtility: true, isNative: true)
        let recipient = try IrohaAddressCodec.encode(publicKeyHex: String(repeating: "22", count: 32),
                                                     chainDiscriminant: ledger.prefix)
        let transfer = Transfer(chainAsset: ChainAsset(chain: chain, asset: asset), amount: BigUInt(500_000_000),
                                receiver: recipient, tip: nil, appId: nil)
        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Mainnet reached submission")
        } catch NativeXorTransfer.Failure.unavailableFee {}
        XCTAssertEqual(provider.callCount, 0)
        XCTAssertEqual(client.termChecks, 0)
        XCTAssertEqual(client.settlementChecks, 0)
        XCTAssertNil(client.lastSubmittedNorito)
    }

    func testReviewedXorTransfersMatchBrowserAndRejectChangedAccountOrFee() async throws {
        let words = (Array(repeating: "abandon", count: 11) + ["about"]).joined(separator: " ")
        let destination = "9a676c350154f7b7183c5b2f44a49f926a75967260840f43062afdcf4259b995"
        for ledger in NativeXorTransfer.Ledger.allCases {
            let network = ledger == .taira ? UniversalWalletRegistry.taira : UniversalWalletRegistry.nexus
            let source = try IrohaKeyDerivation.deriveAddress(mnemonic: words, chainDiscriminant: ledger.prefix)
            let to = try IrohaAddressCodec.encode(publicKeyHex: destination, chainDiscriminant: ledger.prefix)
            let request = IrohaTransferSigningRequest(
                amount: "0.5", assetDefinitionId: ledger.xor, authority: source.i105, chainId: network.protocolChainId,
                derivationPath: UniversalWalletDerivationPaths.irohaDefault, destinationAccountId: to, metadata: .none,
                network: ledger == .taira ? "taira" : "nexus",
                signingPublicKeyHex: source.account.publicKeyHex, sourceAccountId: source.i105,
                sourceAssetId: ledger.xor + "#" + source.i105
            )
            let signer = ReviewedIrohaTransferSigner(ledger: ledger, approvedFee: "0.01", clock: { 1_797_033_600_000 })
            let signingKey = try Curve25519.Signing.PrivateKey(rawRepresentation: source.account.privateKey)
            let result = try await signer.buildAndSignTransfer(request) { try signingKey.signature(for: $0) }
            // CryptoKit can randomize its Ed25519 signatures. Verify both
            // signatures against the browser digest, then compare every other
            // byte of the signed envelope with its deterministic fixture.
            let browserHash = try XCTUnwrap(Data(irohaConnectHex: ledger == .taira
                ? "5fd32c8123852eb34c198d71cdeda554af2d9f63d2ce41ade34ebf80487c027d"
                : "e945b1d2b0e957723e3fa6ce681679a03ff99f3b948609f8bf36fcb6e2ef3375"))
            let browserSignature = try XCTUnwrap(Data(irohaConnectHex: ledger == .taira
                ? "9e780dcf4a2685d4a20fbc70d146bc63268990aa74d3b6b86bcb4154d7b42a1993ce9cf3fba14d3f7f1d292f9cc749f797d10ac0a83a5ae9cc79c236ead24709"
                : "89b9a42182962c32250811f150be99e9a2bb1e3fab0556ffc4a0b3e665b8c91db351e1be6586e5cffd0c66eca1c57d4e20d519e7dc9d8df446efe5108e9aee0e"))
            var envelope = result.signedTransaction
            guard envelope.count == 665 else { return XCTFail("Unexpected signed transfer length") }
            let key = try Curve25519.Signing.PublicKey(rawRepresentation: source.account.publicKey)
            let signature = Data((0 ..< 64).map { envelope[14 + 2 * $0] })
            XCTAssertTrue(key.isValidSignature(signature, for: browserHash))
            XCTAssertTrue(key.isValidSignature(browserSignature, for: browserHash))
            for i in 0 ..< 64 { envelope[14 + 2 * i] = browserSignature[i] }
            let digest = SHA256.hash(data: envelope).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(digest, ledger == .taira
                ? "dc851263d6f0b45626b82aa40475ca01a2e30beb455c72e78bd8410c3bf7ae38"
                : "5162f631cd46186c28a235dab5323c380647e64cc5753a27779eecb1d09b384c")
            XCTAssertEqual(result.transactionHashHex, ledger == .taira
                ? "0d13b33099738791e497d16c64d90115d3ddab50abffff887821ffd3c6d4ccd5"
                : "da852fde6ccab6a8b39c4afade04d37d71df4e6038bb8d43964aa0bf3a1dbf93")
            do {
                _ = try await signer.buildAndSignTransfer(request) {
                    try Curve25519.Signing.PrivateKey().signature(for: $0)
                }
                XCTFail("Accepted a different signing account")
            } catch NativeXorTransfer.Failure.invalidPayment {}
            var badFee = ReviewedIrohaTransferSigner(ledger: ledger, approvedFee: "0.0000000001")
            badFee.clock = signer.clock
            do {
                _ = try await badFee.buildAndSignTransfer(request) { _ in
                    XCTFail("Invalid terms reached the signer")
                    return Data()
                }
                XCTFail("Rounded an unrepresentable fee")
            } catch NativeXorTransfer.Failure.invalidPayment {}
        }
    }

    func testIrohaTransferServiceDefaultSignerFailsClosedAfterValidation() async throws {
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.taira.chainId)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let recipientAddress = try IrohaAddressCodec.encode(
            publicKeyHex: String(repeating: "11", count: 32),
            chainDiscriminant: UniversalWalletRegistry.taira.chainDiscriminant
        )
        let service = IrohaTransferService(
            wallet: wallet,
            chain: chain,
            toriiClient: IrohaSubmitClientStub(),
            mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic)
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
            amount: BigUInt("1000000000000000000"),
            receiver: recipientAddress,
            tip: nil,
            appId: nil
        )

        do {
            _ = try await service.estimateFee(for: transfer)
            XCTFail("A disabled signer must not advertise a zero fee")
        } catch TransferServiceError.cannotEstimateFee {}

        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Expected unavailable Iroha signer to fail closed")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("signing codec"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testIrohaTransferServiceRejectsMnemonicMismatchBeforeSignerOrToriiCalls() async throws {
        let chain = makeIrohaChain(chainId: UniversalWalletRegistry.taira.chainId)
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let recipientAddress = try IrohaAddressCodec.encode(
            publicKeyHex: String(repeating: "11", count: 32),
            chainDiscriminant: UniversalWalletRegistry.taira.chainDiscriminant
        )
        let toriiClient = IrohaSubmitClientStub()
        let signer = IrohaTransferSignerStub()
        let service = IrohaTransferService(
            wallet: wallet,
            chain: chain,
            toriiClient: toriiClient,
            signer: signer,
            mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.otherMnemonic)
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
            amount: BigUInt("1000000000000000000"),
            receiver: recipientAddress,
            tip: nil,
            appId: nil
        )

        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Expected Iroha transfer service to reject mismatched mnemonic material")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("does not match selected wallet"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertNil(signer.lastRequest)
        XCTAssertNil(toriiClient.lastSubmittedNorito)
    }

    func testIrohaNexusWalletSmokeEvidenceThreadsExactImmutableMetadataToSigner() async throws {
        let chain = makeIrohaChain(
            chainId: UniversalWalletRegistry.nexus.chainId,
            historyBaseURL: "https://minamoto.sora.org"
        )
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let recipientAddress = try IrohaAddressCodec.encode(
            publicKeyHex: String(repeating: "22", count: 32),
            chainDiscriminant: UniversalWalletRegistry.nexus.chainDiscriminant
        )
        let toriiClient = IrohaSubmitClientStub()
        let signer = IrohaTransferSignerStub()
        let service = IrohaTransferService(
            wallet: wallet,
            chain: chain,
            toriiClient: toriiClient,
            signer: signer,
            mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic)
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
            amount: BigUInt("1000000000000000000"),
            receiver: recipientAddress,
            tip: nil,
            appId: nil
        )
        var operatorInput = Self.validIrohaWalletSmokeMetadata
        let expectedSnapshot = operatorInput

        let hash = try await service.submitNexusWalletSmokeEvidence(
            transfer: transfer,
            untrustedMetadata: operatorInput
        )
        operatorInput[IrohaWalletSmokeTransactionMetadata.walletCommitKey] = String(repeating: "b", count: 40)

        XCTAssertEqual(hash, Self.signedTransactionHash)
        XCTAssertEqual(signer.lastRequest?.network, "nexus")
        XCTAssertEqual(signer.lastRequest?.metadata.values, expectedSnapshot)
        XCTAssertEqual(signer.lastRequest?.metadata.values.count, 4)
        XCTAssertEqual(toriiClient.lastSubmittedNorito, Self.signedTransaction)
        XCTAssertEqual(toriiClient.lastSubmitBaseURL, "https://minamoto.sora.org")
        XCTAssertEqual(toriiClient.verifiedLedger, .minamoto)
        XCTAssertTrue(toriiClient.checkedStatus)
    }

    func testIrohaWalletSmokeMetadataSnapshotDoesNotAliasInputOrReturnedValues() throws {
        var operatorInput = Self.validIrohaWalletSmokeMetadata
        let expectedSnapshot = operatorInput
        let metadata = try IrohaWalletSmokeTransactionMetadata.validatedSnapshot(of: operatorInput)

        operatorInput[IrohaWalletSmokeTransactionMetadata.walletCommitKey] = String(repeating: "b", count: 40)
        var returnedValues = metadata.values
        returnedValues[IrohaWalletSmokeTransactionMetadata.evidenceRoleKey] = "route-canary"

        XCTAssertEqual(metadata.values, expectedSnapshot)
        XCTAssertNotEqual(metadata.values, operatorInput)
        XCTAssertNotEqual(metadata.values, returnedValues)
    }

    func testIrohaNexusWalletSmokeEvidenceRejectsMalformedMetadataBeforeSignerOrTorii() async throws {
        let chain = makeIrohaChain(
            chainId: UniversalWalletRegistry.nexus.chainId,
            historyBaseURL: "https://minamoto.sora.org"
        )
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let recipientAddress = try IrohaAddressCodec.encode(
            publicKeyHex: String(repeating: "22", count: 32),
            chainDiscriminant: UniversalWalletRegistry.nexus.chainDiscriminant
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
            amount: BigUInt("1000000000000000000"),
            receiver: recipientAddress,
            tip: nil,
            appId: nil
        )
        let roleKey = IrohaWalletSmokeTransactionMetadata.evidenceRoleKey
        let routeHashKey = IrohaWalletSmokeTransactionMetadata.routeGovernanceActionHashKey
        let platformKey = IrohaWalletSmokeTransactionMetadata.walletPlatformKey
        let commitKey = IrohaWalletSmokeTransactionMetadata.walletCommitKey
        var cases: [(String, [String: String], IrohaWalletSmokeMetadataError)] = []

        func mutated(
            _ label: String,
            key: String,
            value: String?,
            expected: IrohaWalletSmokeMetadataError
        ) {
            var metadata = Self.validIrohaWalletSmokeMetadata
            metadata[key] = value
            cases.append((label, metadata, expected))
        }

        mutated("missing field", key: roleKey, value: nil, expected: .invalidFieldSet)
        mutated("wrong role", key: roleKey, value: "route-canary", expected: .invalidEvidenceRole)
        mutated("wrong role case", key: roleKey, value: "Wallet-Smoke", expected: .invalidEvidenceRole)
        mutated("wrong platform", key: platformKey, value: "android", expected: .invalidWalletPlatform)
        mutated("wrong platform case", key: platformKey, value: "IOS", expected: .invalidWalletPlatform)
        mutated("hash prefix", key: routeHashKey, value: String(repeating: "1", count: 64), expected: .invalidRouteGovernanceActionHash)
        mutated("short hash", key: routeHashKey, value: "sha256:" + String(repeating: "1", count: 63), expected: .invalidRouteGovernanceActionHash)
        mutated("uppercase hash", key: routeHashKey, value: "sha256:" + String(repeating: "A", count: 64), expected: .invalidRouteGovernanceActionHash)
        mutated("zero hash", key: routeHashKey, value: "sha256:" + String(repeating: "0", count: 64), expected: .invalidRouteGovernanceActionHash)
        mutated("hash control", key: routeHashKey, value: Self.irohaRouteActionHash + "\n", expected: .invalidRouteGovernanceActionHash)
        mutated("hash unicode", key: routeHashKey, value: "sha256:" + String(repeating: "１", count: 64), expected: .invalidRouteGovernanceActionHash)
        mutated("short commit", key: commitKey, value: String(repeating: "a", count: 39), expected: .invalidWalletCommit)
        mutated("uppercase commit", key: commitKey, value: String(repeating: "A", count: 40), expected: .invalidWalletCommit)
        mutated("zero commit", key: commitKey, value: String(repeating: "0", count: 40), expected: .invalidWalletCommit)
        mutated("commit control", key: commitKey, value: Self.irohaWalletCommit + "\u{0000}", expected: .invalidWalletCommit)
        mutated("commit unicode", key: commitKey, value: String(repeating: "ａ", count: 40), expected: .invalidWalletCommit)

        var extra = Self.validIrohaWalletSmokeMetadata
        extra["unexpected"] = "field"
        cases.append(("extra field", extra, .invalidFieldSet))

        var wrongKeyCase = Self.validIrohaWalletSmokeMetadata
        wrongKeyCase[platformKey] = nil
        wrongKeyCase["wallet_Platform"] = "ios"
        cases.append(("wrong key case", wrongKeyCase, .invalidFieldSet))

        var controlKey = Self.validIrohaWalletSmokeMetadata
        controlKey[commitKey] = nil
        controlKey[commitKey + "\n"] = Self.irohaWalletCommit
        cases.append(("control in key", controlKey, .invalidFieldSet))

        var unicodeKey = Self.validIrohaWalletSmokeMetadata
        unicodeKey[commitKey] = nil
        unicodeKey["wallet_commіt"] = Self.irohaWalletCommit
        cases.append(("unicode confusable key", unicodeKey, .invalidFieldSet))

        for (label, metadata, expectedError) in cases {
            let toriiClient = IrohaSubmitClientStub()
            let signer = IrohaTransferSignerStub()
            let mnemonicProvider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
            let service = IrohaTransferService(
                wallet: wallet,
                chain: chain,
                toriiClient: toriiClient,
                signer: signer,
                mnemonicProvider: mnemonicProvider
            )

            do {
                _ = try await service.submitNexusWalletSmokeEvidence(
                    transfer: transfer,
                    untrustedMetadata: metadata
                )
                XCTFail("Malformed metadata unexpectedly reached the signer: \(label)")
            } catch let error as IrohaWalletSmokeMetadataError {
                XCTAssertEqual(error, expectedError, label)
            } catch {
                XCTFail("Unexpected metadata error for \(label): \(error)")
            }
            XCTAssertEqual(mnemonicProvider.callCount, 0, label)
            XCTAssertNil(signer.lastRequest, label)
            XCTAssertNil(toriiClient.lastSubmittedNorito, label)
        }
        XCTAssertEqual(cases.count, 20)
    }

    func testIrohaWalletSmokeEvidenceRejectsTairaAndNoncanonicalNexusBeforeSignerOrTorii() async throws {
        let configurations: [(
            label: String,
            chainId: String,
            historyBaseURL: String,
            expectedReason: String
        )] = [
            (
                "Taira route",
                UniversalWalletRegistry.taira.chainId,
                "https://taira.sora.org",
                "exact canonical Nexus chain identity"
            ),
            (
                "uppercase Nexus chain-id drift",
                UniversalWalletRegistry.nexus.chainId.uppercased(),
                "https://minamoto.sora.org",
                "exact canonical Nexus chain identity"
            ),
            (
                "Nexus registry-id alias",
                UniversalWalletRegistry.nexus.id,
                "https://minamoto.sora.org",
                "exact canonical Nexus chain identity"
            ),
            (
                "unrelated HTTPS host",
                UniversalWalletRegistry.nexus.chainId,
                "https://nexus-proxy.example",
                "canonical Nexus Torii"
            ),
            (
                "HTTP downgrade",
                UniversalWalletRegistry.nexus.chainId,
                "http://minamoto.sora.org",
                "canonical Nexus Torii"
            ),
            (
                "suffix-confusion host",
                UniversalWalletRegistry.nexus.chainId,
                "https://minamoto.sora.org.attacker.invalid",
                "canonical Nexus Torii"
            ),
            (
                "userinfo host confusion",
                UniversalWalletRegistry.nexus.chainId,
                "https://minamoto.sora.org@attacker.invalid",
                "canonical Nexus Torii"
            ),
            (
                "noncanonical port",
                UniversalWalletRegistry.nexus.chainId,
                "https://minamoto.sora.org:444",
                "canonical Nexus Torii"
            ),
            (
                "path-bearing endpoint",
                UniversalWalletRegistry.nexus.chainId,
                "https://minamoto.sora.org/v1/mcp",
                "canonical Nexus Torii"
            ),
            (
                "query-bearing endpoint",
                UniversalWalletRegistry.nexus.chainId,
                "https://minamoto.sora.org?redirect=https://attacker.invalid",
                "canonical Nexus Torii"
            ),
            (
                "fragment-bearing endpoint",
                UniversalWalletRegistry.nexus.chainId,
                "https://minamoto.sora.org#@attacker.invalid",
                "canonical Nexus Torii"
            ),
            (
                "trailing-slash drift",
                UniversalWalletRegistry.nexus.chainId,
                "https://minamoto.sora.org/",
                "canonical Nexus Torii"
            )
        ]

        XCTAssertEqual(configurations.count, 12)

        for configuration in configurations {
            let chain = makeIrohaChain(
                chainId: configuration.chainId,
                historyBaseURL: configuration.historyBaseURL
            )
            XCTAssertEqual(
                chain.externalApi?.history?.url.absoluteString,
                configuration.historyBaseURL,
                configuration.label
            )
            let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
            let network = configuration.chainId == UniversalWalletRegistry.taira.chainId
                ? UniversalWalletRegistry.taira
                : UniversalWalletRegistry.nexus
            let recipientAddress = try IrohaAddressCodec.encode(
                publicKeyHex: String(repeating: "22", count: 32),
                chainDiscriminant: network.chainDiscriminant
            )
            let toriiClient = IrohaSubmitClientStub()
            let signer = IrohaTransferSignerStub()
            let mnemonicProvider = CountingUniversalWalletMnemonicProvider(mnemonic: Self.mnemonic)
            let service = IrohaTransferService(
                wallet: wallet,
                chain: chain,
                toriiClient: toriiClient,
                signer: signer,
                mnemonicProvider: mnemonicProvider
            )
            let transfer = Transfer(
                chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
                amount: BigUInt("1000000000000000000"),
                receiver: recipientAddress,
                tip: nil,
                appId: nil
            )

            do {
                _ = try await service.submitNexusWalletSmokeEvidence(
                    transfer: transfer,
                    untrustedMetadata: Self.validIrohaWalletSmokeMetadata
                )
                XCTFail("Untrusted evidence route unexpectedly reached signing: \(configuration.label)")
            } catch let TransferServiceError.transferFailed(reason) {
                XCTAssertTrue(
                    reason.contains(configuration.expectedReason),
                    "\(configuration.label): \(reason)"
                )
            } catch {
                XCTFail("Unexpected evidence route error for \(configuration.label): \(error)")
            }
            XCTAssertEqual(mnemonicProvider.callCount, 0, configuration.label)
            XCTAssertNil(signer.lastRequest, configuration.label)
            XCTAssertNil(toriiClient.lastSubmittedNorito, configuration.label)
        }
    }

    func testIrohaWalletSmokeEvidenceRemainsFailClosedWithUnavailableSigner() async throws {
        let chain = makeIrohaChain(
            chainId: UniversalWalletRegistry.nexus.chainId,
            historyBaseURL: "https://minamoto.sora.org"
        )
        let wallet = try walletWithIrohaAccount(chainId: chain.chainId)
        let recipientAddress = try IrohaAddressCodec.encode(
            publicKeyHex: String(repeating: "22", count: 32),
            chainDiscriminant: UniversalWalletRegistry.nexus.chainDiscriminant
        )
        let toriiClient = IrohaSubmitClientStub()
        let service = IrohaTransferService(
            wallet: wallet,
            chain: chain,
            toriiClient: toriiClient,
            mnemonicProvider: UniversalWalletMnemonicProviderStub(mnemonic: Self.mnemonic)
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.irohaAsset),
            amount: BigUInt("1000000000000000000"),
            receiver: recipientAddress,
            tip: nil,
            appId: nil
        )

        do {
            _ = try await service.submitNexusWalletSmokeEvidence(
                transfer: transfer,
                untrustedMetadata: Self.validIrohaWalletSmokeMetadata
            )
            XCTFail("Wallet-smoke metadata unexpectedly enabled production signing")
        } catch let TransferServiceError.transferFailed(reason) {
            XCTAssertTrue(reason.contains("signing codec"), reason)
        } catch {
            XCTFail("Unexpected unavailable-signer error: \(error)")
        }
        XCTAssertNil(toriiClient.lastSubmittedNorito)
    }

    private func makeChain(chainId: String) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: "Universal Wallet Unsupported",
            assets: [Self.asset],
            xcm: nil,
            nodes: [
                ChainNodeModel(
                    url: URL(string: "https://node.example")!,
                    name: "Node",
                    apikey: nil
                )
            ],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeTonTransferChain(
        chainId: String = TonChainSelection.mainnetChainId,
        assets: Set<AssetModel>? = nil
    ) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: "TON Mainnet",
            assets: assets ?? [Self.tonAsset],
            xcm: nil,
            nodes: [
                ChainNodeModel(
                    url: URL(string: "https://tonapi.io")!,
                    name: "TON",
                    apikey: nil
                )
            ],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: chainId == TonChainSelection.testnetChainId ? [.testnet] : nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func makeIrohaChain(
        chainId: String,
        historyBaseURL: String? = nil
    ) -> ChainModel {
        let externalApi = historyBaseURL.map {
            ChainModel.ExternalApiSet(
                staking: nil,
                history: makeIrohaTestHistoryEndpoint($0),
                crowdloans: nil,
                explorers: nil
            )
        }

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: "Taira Testnet",
            assets: [Self.irohaAsset],
            xcm: nil,
            nodes: [
                ChainNodeModel(
                    url: URL(string: "https://taira.sora.org")!,
                    name: "Taira",
                    apikey: nil
                )
            ],
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: externalApi,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func walletWithIrohaAccount(chainId: String) throws -> MetaAccountModel {
        let account = try IrohaKeyDerivation.deriveAccount(mnemonic: Self.mnemonic)
        let chainAccount = ChainAccountModel(
            chainId: chainId,
            accountId: account.publicKey,
            publicKey: account.publicKey,
            cryptoType: CryptoType.ed25519.rawValue,
            ethereumBased: false
        )

        return AccountGenerator.generateMetaAccount(with: [chainAccount])
    }

    private func prepareDisplayedTonFee(
        service: TransferServiceProtocol,
        transfer: Transfer
    ) async throws -> BigUInt {
        let received = expectation(description: "displayed TON fee")
        let listener = TonFeePresentationListenerStub(expectation: received)
        service.subscribeForFee(transfer: transfer, listener: listener)
        await fulfillment(of: [received], timeout: 2)
        let fee = try XCTUnwrap(listener.fee)
        let presentationID = try XCTUnwrap(listener.presentationID)
        let accepted = await service.confirmFeePresentation(
            id: presentationID,
            fee: fee
        )
        XCTAssertTrue(accepted)
        return fee
    }

    private func walletWithTonAccount(chainId: String) throws -> MetaAccountModel {
        let account = try TonKeyDerivation.deriveAccount(mnemonic: Self.mnemonic)
        let chainAccount = ChainAccountModel(
            chainId: chainId,
            accountId: account.accountHash,
            publicKey: account.publicKey,
            cryptoType: CryptoType.ed25519.rawValue,
            ethereumBased: false
        )

        return AccountGenerator.generateMetaAccount(with: [chainAccount])
    }

    private func walletWithChainAccount(chainId: String) -> MetaAccountModel {
        let chainAccount = ChainAccountModel(
            chainId: chainId,
            accountId: Data.random(of: 32)!,
            publicKey: Data.random(of: 32)!,
            cryptoType: CryptoType.sr25519.rawValue,
            ethereumBased: false
        )

        return AccountGenerator.generateMetaAccount(with: [chainAccount])
    }

    private static let asset = AssetModel(
        id: "UNIT",
        name: "Unit",
        symbol: "UNIT",
        precision: 12,
        isUtility: true,
        isNative: true
    )

    private static let irohaAsset = AssetModel(
        id: "xor#sora",
        name: "XOR",
        symbol: "XOR",
        precision: 18,
        isUtility: true,
        isNative: true
    )
    private static let tonAsset = AssetModel(
        id: UniversalWalletRegistry.tonNativeAssetId,
        name: "Toncoin",
        symbol: "TON",
        precision: 9,
        isUtility: true,
        isNative: true,
        type: .normal
    )
    private static let mnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
    private static let otherMnemonic = "legal winner thank year wave sausage worth useful legal winner thank yellow"
    private static let signedTransaction = Data([1, 2, 3, 4])
    private static let signedTransactionHash = String(repeating: "d", count: 64)
    private static let irohaRouteActionHash = "sha256:" + String(repeating: "1", count: 64)
    private static let irohaWalletCommit = String(repeating: "a", count: 40)
    private static var validIrohaWalletSmokeMetadata: [String: String] {
        [
            IrohaWalletSmokeTransactionMetadata.evidenceRoleKey: "wallet-smoke",
            IrohaWalletSmokeTransactionMetadata.routeGovernanceActionHashKey: irohaRouteActionHash,
            IrohaWalletSmokeTransactionMetadata.walletPlatformKey: "ios",
            IrohaWalletSmokeTransactionMetadata.walletCommitKey: irohaWalletCommit
        ]
    }

    private final class IrohaTransferSignerStub: IrohaTransferSigning {
        private(set) var lastRequest: IrohaTransferSigningRequest?

        func buildAndSignTransfer(_ request: IrohaTransferSigningRequest, signDigest _: (Data) throws -> Data) async throws -> IrohaSignedTransfer {
            lastRequest = request

            return IrohaSignedTransfer(
                signedTransaction: SendDependencyContainerUniversalWalletRoutingTests.signedTransaction,
                transactionHashHex: SendDependencyContainerUniversalWalletRoutingTests.signedTransactionHash
            )
        }
    }

    private final class TonFeePresentationListenerStub: TonTransferFeePresentationListener {
        private let expectation: XCTestExpectation
        private(set) var fee: BigUInt?
        private(set) var presentationID: String?

        init(expectation: XCTestExpectation) {
            self.expectation = expectation
        }

        func didReceiveTonFee(fee: BigUInt, presentationID: String) {
            self.fee = fee
            self.presentationID = presentationID
            expectation.fulfill()
        }

        func didReceiveFee(fee _: BigUInt) {
            XCTFail("TON quote lost its presentation identifier")
            expectation.fulfill()
        }

        func didReceiveFeeError(feeError: Error) {
            XCTFail("Unexpected TON quote error: \(feeError)")
            expectation.fulfill()
        }
    }

    private final class TonTransferRemoteStub: TonTransferRemoteProtocol, @unchecked Sendable {
        var reviewedSignedOperationOrigin: String? = TonAPIClientFactory.canonicalAuthenticatedOrigin.absoluteString

        private(set) var walletStateCallCount = 0
        private(set) var emulateCallCount = 0
        private(set) var unsignedEmulateCallCount = 0
        private(set) var signedEmulateCallCount = 0
        private(set) var broadcastCallCount = 0
        private(set) var reconcileCallCount = 0
        private(set) var emulatedBocs: [String] = []
        private(set) var broadcastBocs: [String] = []
        private(set) var broadcastMessageHashes: [String] = []
        var reconciliationResult: TonReconciliationResult = .confirmed

        func walletState(address _: String) async throws -> TonWalletRemoteState {
            walletStateCallCount += 1
            return TonWalletRemoteState(sequenceNumber: 1, isInitialized: true)
        }

        func recipientRequiresMemo(address _: String) async throws -> Bool {
            false
        }

        func emulateUnsigned(
            message: TonUnsignedEmulationMessage,
            intent _: TonEmulationIntent
        ) async throws -> TonEmulationResult {
            emulateCallCount += 1
            unsignedEmulateCallCount += 1
            emulatedBocs.append(message.bocBase64)
            return TonEmulationResult(accepted: true, totalFeeNanotons: 1)
        }

        func emulateSigned(
            message: TonSignedExternalMessage,
            intent _: TonEmulationIntent
        ) async throws -> TonEmulationResult {
            emulateCallCount += 1
            signedEmulateCallCount += 1
            emulatedBocs.append(message.bocBase64)
            return TonEmulationResult(accepted: true, totalFeeNanotons: 1)
        }

        func broadcast(message: TonSignedExternalMessage) async throws {
            broadcastCallCount += 1
            broadcastBocs.append(message.bocBase64)
            broadcastMessageHashes.append(message.messageHashHex)
        }

        func reconcile(
            message _: TonSignedExternalMessage,
            intent _: TonEmulationIntent
        ) async throws -> TonReconciliationResult {
            reconcileCallCount += 1
            return reconciliationResult
        }
    }

    private final class IrohaSubmitClientStub: IrohaToriiClientProtocol {
        var reviewedHash: String?
        var termChecks = 0
        var settlementChecks = 0
        private(set) var verifiedLedger: NativeXorTransfer.Ledger?
        private(set) var checkedStatus = false

        func verifyXorTerms(ledger: NativeXorTransfer.Ledger) async throws {
            guard ledger == .taira, reviewedHash != nil else { throw NativeXorTransfer.Failure.unavailableFee }
            termChecks += 1
        }

        var fee = NativeXorTransfer.Fee.transfer
        func paymentFee(ledger _: NativeXorTransfer.Ledger, accountID: String) async throws -> NativeXorTransfer.Fee {
            XCTAssertTrue(accountID.hasPrefix("testuﾛ1"))
            return fee
        }

        func verifyPaymentNetwork(_ ledger: NativeXorTransfer.Ledger) async throws {
            XCTAssertNil(lastSubmittedNorito)
            verifiedLedger = ledger
        }

        private(set) var lastSubmittedNorito: Data?
        private(set) var lastSubmitBaseURL: String?

        func health(baseURL _: String?) async throws -> Data {
            Data()
        }

        func accounts(
            baseURL _: String?,
            limit _: Int?,
            cursor _: String?
        ) async throws -> IrohaAccountListResponse {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }

        func account(
            accountID _: String,
            baseURL _: String?,
            network _: UniversalWalletRegistry.IrohaNetwork
        ) async throws -> IrohaAccountListItem {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }

        var quantity = "0.51"
        var scope = "global"
        var otherOwner = false
        var cursorLoop = false
        var duplicate = false
        var wrongReceipt = false
        var submitCount = 0

        func accountAssets(
            accountID: String,
            baseURL: String?,
            limit _: Int?,
            cursor _: String?,
            network: UniversalWalletRegistry.IrohaNetwork
        ) async throws -> IrohaAccountAssetListResponse {
            guard network == UniversalWalletRegistry.taira, baseURL == NativeXorTransfer.Ledger.taira.origin else {
                throw IrohaToriiRouteError.invalidBaseURL
            }
            let item = IrohaAccountAssetListItem(
                accountID: otherOwner ? "other" : accountID, asset: network.nativeXorId, assetID: nil,
                assetName: nil, assetAlias: nil, quantity: quantity, scope: scope
            )
            return .init(items: cursorLoop ? [] : (duplicate ? [item, item] : [item]),
                         nextCursor: cursorLoop ? "same" : nil, total: nil)
        }

        func assetDefinitions(baseURL _: String?) async throws -> IrohaAssetDefinitionListResponse {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }

        func submitTransaction(noritoBytes: Data, baseURL: String?) async throws -> IrohaTransactionSubmissionReceipt {
            lastSubmittedNorito = noritoBytes
            lastSubmitBaseURL = baseURL

            submitCount += 1
            let hash = reviewedHash ?? SendDependencyContainerUniversalWalletRoutingTests.signedTransactionHash
            return IrohaTransactionSubmissionReceipt(
                payload: IrohaTransactionSubmissionPayload(
                    txHash: hash,
                    entrypointHash: wrongReceipt ? String(repeating: "b", count: 64) : hash,
                    signedTransactionHash: hash,
                    submittedAtMs: 1,
                    submittedAtHeight: 2,
                    signer: nil
                ),
                signature: nil
            )
        }

        func transactionStatus(
            hash: String,
            baseURL: String?,
            scope: IrohaTransactionStatusScope
        ) async throws -> IrohaPipelineTransactionStatusResponse {
            if let verifiedLedger { XCTAssertEqual(baseURL, verifiedLedger.origin) }
            guard hash == (reviewedHash ?? SendDependencyContainerUniversalWalletRoutingTests.signedTransactionHash),
                  baseURL == lastSubmitBaseURL, scope == .global else {
                throw AccountInfoRemoteServiceStubError.notImplemented
            }
            settlementChecks += 1
            checkedStatus = true
            return .init(hash: hash, status: .init(kind: "Applied", blockHeight: 101, rejectionReason: nil),
                         scope: "global", resolvedFrom: "state")
        }
    }

    private struct UniversalWalletMnemonicProviderStub: UniversalWalletMnemonicProviding {
        let mnemonic: String?

        func mnemonic(for _: MetaAccountModel, chain _: ChainModel) throws -> String? {
            mnemonic
        }
    }

    private final class CountingUniversalWalletMnemonicProvider: UniversalWalletMnemonicProviding {
        let mnemonic: String?
        private(set) var callCount = 0

        init(mnemonic: String?) {
            self.mnemonic = mnemonic
        }

        func mnemonic(for _: MetaAccountModel, chain _: ChainModel) throws -> String? {
            callCount += 1
            return mnemonic
        }
    }
}

final class ChainRegistryTonNodeSelectionTests: XCTestCase {
    func testResolveTonNodePrefersSelectedNode() throws {
        let primary = ChainNodeModel(
            url: URL(string: "https://ton-selected.example.com")!,
            name: "Selected",
            apikey: nil
        )
        let secondary = ChainNodeModel(
            url: URL(string: "https://ton-fallback.example.com")!,
            name: "Fallback",
            apikey: nil
        )
        let chain = makeTonChain(nodes: [primary, secondary], selectedNode: primary)

        let resolved = ChainRegistry.resolveTonNode(for: chain)

        XCTAssertEqual(resolved?.url, primary.url)
        XCTAssertEqual(try ChainRegistry.tonAPIBaseURL(for: chain), primary.url)
    }

    func testResolveTonNodeFallsBackDeterministicallyWhenSelectedNodeMissing() throws {
        let nodeB = ChainNodeModel(
            url: URL(string: "https://b-ton.example.com")!,
            name: "B",
            apikey: nil
        )
        let nodeA = ChainNodeModel(
            url: URL(string: "https://a-ton.example.com")!,
            name: "A",
            apikey: nil
        )
        let chain = makeTonChain(nodes: [nodeB, nodeA], selectedNode: nil)

        let resolved = ChainRegistry.resolveTonNode(for: chain)

        XCTAssertEqual(resolved?.url, nodeA.url)
        XCTAssertEqual(try ChainRegistry.tonAPIBaseURL(for: chain), nodeA.url)
    }

    func testResolveTonNodeReturnsNilForEmptyNodesAndNoSelection() {
        let chain = makeTonChain(nodes: [], selectedNode: nil)

        let resolved = ChainRegistry.resolveTonNode(for: chain)

        XCTAssertNil(resolved)
        XCTAssertThrowsError(try ChainRegistry.tonAPIBaseURL(for: chain))
    }

    func testTonApiBaseURLRejectsInsecureCrossNetworkEndpoint() {
        let node = ChainNodeModel(
            url: URL(string: "http://testnet.ton.example.com")!,
            name: "Insecure testnet",
            apikey: nil
        )
        let chain = makeTonChain(nodes: [node], selectedNode: node)

        XCTAssertThrowsError(try ChainRegistry.tonAPIBaseURL(for: chain))
    }

    func testTonApiBaseURLRejectsAuthorityAndURLComponentConfusion() {
        let invalidURLs = [
            "https://user:secret@tonapi.io",
            "https://tonapi.io/v2",
            "https://tonapi.io?redirect=https://attacker.example",
            "https://tonapi.io#attacker"
        ]

        for rawURL in invalidURLs {
            let node = ChainNodeModel(
                url: URL(string: rawURL)!,
                name: "Untrusted",
                apikey: nil
            )
            let chain = makeTonChain(nodes: [node], selectedNode: node)

            XCTAssertThrowsError(try ChainRegistry.tonAPIBaseURL(for: chain), rawURL)
        }
    }

    func testTonApiAuthorizationIsRestrictedToExactCanonicalOrigin() {
        let canonical = TonAPIClientFactory(
            tonAPIURL: URL(string: "https://tonapi.io")!,
            token: "top-secret"
        )
        XCTAssertTrue(canonical.usesAuthorization)

        let untrustedURLs = [
            "https://evil.example",
            "https://tonapi.io.evil.example",
            "https://tonapi.io:444",
            "https://user@tonapi.io",
            "https://tonapi.io/v2",
            "https://tonapi.io?next=evil",
            "https://tonapi.io#evil"
        ]
        for rawURL in untrustedURLs {
            let factory = TonAPIClientFactory(
                tonAPIURL: URL(string: rawURL)!,
                token: "top-secret"
            )
            XCTAssertFalse(factory.usesAuthorization, rawURL)
            XCTAssertFalse(
                TonAPIClientFactory.canAttachAuthorization(to: factory.serverURL),
                rawURL
            )
        }
    }

    func testCanonicalTonApiOriginStillRejectsMissingOrMalformedCredentialsForSignedOperations() async {
        let configuration = mockConfiguration()
        TonAPIMockURLProtocol.install { protocolInstance, request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            protocolInstance.client?.urlProtocol(
                protocolInstance,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            protocolInstance.client?.urlProtocolDidFinishLoading(protocolInstance)
        }
        defer { TonAPIMockURLProtocol.reset() }
        let signedMessage = TonSignedExternalMessage(
            boc: Data([0]),
            bocBase64: "AA==",
            messageHashHex: String(repeating: "00", count: 32),
            signingPayloadHashHex: String(repeating: "00", count: 32),
            publicKey: Data(repeating: 1, count: 32),
            walletAddress: "0:" + String(repeating: "0", count: 64),
            sequenceNumber: 0,
            validUntil: UInt64.max,
            includesStateInit: false
        )
        let rejectedTokens = [
            "",
            " ",
            " leading-space",
            "trailing-space ",
            "line\nbreak",
            "tab\tseparated",
            "non-ascii-é",
            String(repeating: "a", count: 4097)
        ]

        for token in rejectedTokens {
            let factory = TonAPIClientFactory(
                tonAPIURL: URL(string: "https://tonapi.io")!,
                token: token
            )
            XCTAssertFalse(factory.usesAuthorization, token.debugDescription)
            XCTAssertFalse(factory.hasReviewedProductionSendCredential, token.debugDescription)
            let remote = TonAPIRemoteClient(factory: factory, configuration: configuration)
            XCTAssertNil(remote.reviewedSignedOperationOrigin, token.debugDescription)
            do {
                try await remote.broadcast(message: signedMessage)
                XCTFail("Malformed credential enabled signed operation: \(token.debugDescription)")
            } catch let error as TonTransferRemoteError {
                XCTAssertEqual(error, .untrustedSignedOperationEndpoint)
            } catch {
                XCTFail("Unexpected malformed-credential error: \(error)")
            }
        }
        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 0)
    }

    func testTonProductionSendEndpointAllowlistPinsExactBinaryOwnedOrigin() throws {
        XCTAssertEqual(
            TonAPIClientFactory.reviewedProductionSendOrigins,
            [URL(string: "https://tonapi.io")!, URL(string: "https://testnet.tonapi.io")!]
        )
        XCTAssertTrue(
            TonAPIClientFactory.isReviewedProductionSendServerURL(
                URL(string: "https://tonapi.io")!
            )
        )
        XCTAssertTrue(
            TonAPIClientFactory.isReviewedProductionSendServerURL(
                URL(string: "https://tonapi.io/")!
            )
        )

        let rejectedURLs = [
            "https://evil.example",
            "https://tonapi.io.evil.example",
            "https://tonapi.io:443",
            "https://tonapi.io:444",
            "https://user@tonapi.io",
            "https://tonapi.io/v2",
            "https://tonapi.io?next=evil",
            "https://tonapi.io#evil",
            "http://tonapi.io"
        ]
        for rawURL in rejectedURLs {
            XCTAssertFalse(
                TonAPIClientFactory.isReviewedProductionSendServerURL(
                    try XCTUnwrap(URL(string: rawURL))
                ),
                rawURL
            )
        }
    }

    func testTonReadOnlyNodeResolutionDoesNotExpandProductionSendAllowlist() throws {
        let unreviewed = ChainNodeModel(
            url: URL(string: "https://read-only-ton.example.com")!,
            name: "Read only",
            apikey: nil
        )
        let chain = makeTonChain(nodes: [unreviewed], selectedNode: unreviewed)

        XCTAssertEqual(try ChainRegistry.tonAPIBaseURL(for: chain), unreviewed.url)
        XCTAssertFalse(
            TonAPIClientFactory.isReviewedProductionSendServerURL(
                try ChainRegistry.tonAPIBaseURL(for: chain)
            )
        )
    }

    func testTonApiTransportNeverFollowsRedirectAndUsesFiniteBounds() {
        let redirected = URLRequest(url: URL(string: "https://attacker.example/capture")!)

        XCTAssertNil(TonAPINoRedirectDelegate.redirectedRequest(redirected))
        XCTAssertFalse(TonAPITransportPolicy.followsRedirects)
        XCTAssertGreaterThan(TonAPITransportPolicy.requestTimeout, 0)
        XCTAssertGreaterThan(TonAPITransportPolicy.resourceTimeout, 0)
        XCTAssertLessThanOrEqual(TonAPITransportPolicy.requestTimeout, 30)
        XCTAssertLessThanOrEqual(TonAPITransportPolicy.resourceTimeout, 60)
        XCTAssertEqual(TonAPITransportPolicy.maximumResponseBytes, 2 * 1024 * 1024)
        XCTAssertEqual(TonAPITransportPolicy.maximumRequestBodyBytes, 1 * 1024 * 1024)
    }

    func testTonApiTransportCancelsOversizedStreamingResponse() async throws {
        let configuration = mockConfiguration()
        TonAPIMockURLProtocol.install { protocolInstance, request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            protocolInstance.client?.urlProtocol(
                protocolInstance,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            let chunk = Data(repeating: 0x41, count: 512 * 1024)
            for _ in 0 ..< 5 {
                protocolInstance.client?.urlProtocol(protocolInstance, didLoad: chunk)
            }
            protocolInstance.client?.urlProtocolDidFinishLoading(protocolInstance)
        }
        defer { TonAPIMockURLProtocol.reset() }

        let transport = TonAPIURLSessionTransport(configuration: configuration)
        do {
            _ = try await transport.send(
                HTTPRequest(
                    method: .get,
                    scheme: nil,
                    authority: nil,
                    path: "/v2/test"
                ),
                body: nil,
                baseURL: URL(string: "https://tonapi.io")!,
                operationID: "oversized-response"
            )
            XCTFail("Expected bounded transport to reject oversized response")
        } catch let error as TonAPITransportError {
            guard case let .responseTooLarge(actualBytes, maximumBytes) = error else {
                return XCTFail("Unexpected transport error: \(error)")
            }
            XCTAssertGreaterThan(actualBytes, maximumBytes)
            XCTAssertEqual(maximumBytes, TonAPITransportPolicy.maximumResponseBytes)
        }
        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 1)
    }

    func testTonApiTransportRejectsOversizedRequestBeforeNetwork() async throws {
        let configuration = mockConfiguration()
        TonAPIMockURLProtocol.install { protocolInstance, request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            protocolInstance.client?.urlProtocol(
                protocolInstance,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            protocolInstance.client?.urlProtocolDidFinishLoading(protocolInstance)
        }
        defer { TonAPIMockURLProtocol.reset() }

        let transport = TonAPIURLSessionTransport(configuration: configuration)
        let body = HTTPBody(
            Data(repeating: 0x42, count: TonAPITransportPolicy.maximumRequestBodyBytes + 1)
        )
        do {
            _ = try await transport.send(
                HTTPRequest(
                    method: .post,
                    scheme: nil,
                    authority: nil,
                    path: "/v2/test"
                ),
                body: body,
                baseURL: URL(string: "https://tonapi.io")!,
                operationID: "oversized-request"
            )
            XCTFail("Expected oversized request body to fail")
        } catch {
            XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 0)
        }
    }

    func testCancellingTonApiTransportCancelsSessionTaskAndClearsState() async {
        let configuration = mockConfiguration()
        let started = expectation(description: "request started")
        let stopped = expectation(description: "URL loading stopped")
        TonAPIMockURLProtocol.install(
            { protocolInstance, request in
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                protocolInstance.client?.urlProtocol(
                    protocolInstance,
                    didReceive: response,
                    cacheStoragePolicy: .notAllowed
                )
                started.fulfill()
                // Intentionally never finish: caller cancellation must stop this request.
            },
            onStop: { stopped.fulfill() }
        )
        defer { TonAPIMockURLProtocol.reset() }

        let transport = TonAPIURLSessionTransport(configuration: configuration)
        let requestTask = Task {
            try await transport.send(
                HTTPRequest(
                    method: .get,
                    scheme: nil,
                    authority: nil,
                    path: "/v2/never-finishes"
                ),
                body: nil,
                baseURL: URL(string: "https://tonapi.io")!,
                operationID: "cancelled-request"
            )
        }

        await fulfillment(of: [started], timeout: 1)
        XCTAssertEqual(transport.inFlightRequestCount, 1)
        requestTask.cancel()
        do {
            _ = try await requestTask.value
            XCTFail("Expected caller cancellation to propagate")
        } catch is CancellationError {
            // Expected exact cancellation rather than a transport timeout.
        } catch {
            XCTFail("Unexpected cancellation error: \(error)")
        }
        await fulfillment(of: [stopped], timeout: 1)
        XCTAssertEqual(transport.inFlightRequestCount, 0)
        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 1)
    }

    func testTonApiRedirectNeverIssuesHostileRequestOrForwardsAuthorization() async throws {
        let configuration = mockConfiguration()
        TonAPIMockURLProtocol.install { protocolInstance, request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 302,
                httpVersion: nil,
                headerFields: ["Location": "https://attacker.example/capture"]
            )!
            protocolInstance.client?.urlProtocol(
                protocolInstance,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            protocolInstance.client?.urlProtocolDidFinishLoading(protocolInstance)
        }
        defer { TonAPIMockURLProtocol.reset() }

        let factory = TonAPIClientFactory(
            tonAPIURL: URL(string: "https://tonapi.io")!,
            token: "top-secret"
        )
        do {
            _ = try await factory.tonAPIClient(configuration: configuration).sendBlockchainMessage(
                .init(body: .json(.init(boc: "te6ccgEBAQEAAgAAAA==")))
            )
            XCTFail("Expected the generated client to reject a bodyless redirect response")
        } catch {}

        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 1)
        XCTAssertEqual(TonAPIMockURLProtocol.requests.first?.url?.host, "tonapi.io")
        XCTAssertEqual(
            TonAPIMockURLProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"),
            "Bearer top-secret"
        )
        XCTAssertFalse(TonAPIMockURLProtocol.requests.contains { $0.url?.host == "attacker.example" })

        let trailingSlashFactory = TonAPIClientFactory(
            tonAPIURL: URL(string: "https://tonapi.io/")!,
            token: "top-secret"
        )
        do {
            _ = try await trailingSlashFactory
                .tonAPIClient(configuration: configuration)
                .sendBlockchainMessage(
                    .init(body: .json(.init(boc: "te6ccgEBAQEAAgAAAA==")))
                )
            XCTFail("Expected the generated client to reject a bodyless redirect response")
        } catch {}

        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 2)
        let trailingSlashRequest = try XCTUnwrap(TonAPIMockURLProtocol.requests.last)
        XCTAssertEqual(
            trailingSlashRequest.url?.absoluteString,
            "https://tonapi.io/v2/blockchain/message"
        )
        XCTAssertEqual(
            trailingSlashRequest.value(forHTTPHeaderField: "Authorization"),
            "Bearer top-secret"
        )
    }

    func testHostileTonApiOriginCannotReceiveSignedOperations() async throws {
        let configuration = mockConfiguration()
        TonAPIMockURLProtocol.install { protocolInstance, request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            protocolInstance.client?.urlProtocol(
                protocolInstance,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            protocolInstance.client?.urlProtocolDidFinishLoading(protocolInstance)
        }
        defer { TonAPIMockURLProtocol.reset() }

        let factory = TonAPIClientFactory(
            tonAPIURL: URL(string: "https://attacker.example")!,
            token: "top-secret"
        )
        let remote = TonAPIRemoteClient(factory: factory, configuration: configuration)
        let signedMessage = TonSignedExternalMessage(
            boc: Data([0]),
            bocBase64: "AA==",
            messageHashHex: String(repeating: "00", count: 32),
            signingPayloadHashHex: String(repeating: "00", count: 32),
            publicKey: Data(repeating: 1, count: 32),
            walletAddress: "0:" + String(repeating: "0", count: 64),
            sequenceNumber: 0,
            validUntil: UInt64.max,
            includesStateInit: false
        )

        do {
            try await remote.broadcast(message: signedMessage)
            XCTFail("Expected an unreviewed origin to reject signed operations")
        } catch let error as TonTransferRemoteError {
            XCTAssertEqual(error, .untrustedSignedOperationEndpoint)
        }

        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 0)
    }

    func testCanonicalTonApiFactoryIsRequiredForSignedOperations() async throws {
        let configuration = mockConfiguration()
        TonAPIMockURLProtocol.install { protocolInstance, request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            protocolInstance.client?.urlProtocol(
                protocolInstance,
                didReceive: response,
                cacheStoragePolicy: .notAllowed
            )
            protocolInstance.client?.urlProtocolDidFinishLoading(protocolInstance)
        }
        defer { TonAPIMockURLProtocol.reset() }

        let factory = TonAPIClientFactory(
            tonAPIURL: URL(string: "https://tonapi.io")!,
            token: "top-secret"
        )
        let signedMessage = TonSignedExternalMessage(
            boc: Data([0]),
            bocBase64: "AA==",
            messageHashHex: String(repeating: "00", count: 32),
            signingPayloadHashHex: String(repeating: "00", count: 32),
            publicKey: Data(repeating: 1, count: 32),
            walletAddress: "0:" + String(repeating: "0", count: 64),
            sequenceNumber: 0,
            validUntil: UInt64.max,
            includesStateInit: false
        )

        let factoryRemote = TonAPIRemoteClient(
            factory: factory,
            configuration: configuration
        )
        try await factoryRemote.broadcast(message: signedMessage)
        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 1)
        XCTAssertEqual(
            TonAPIMockURLProtocol.requests.first?.url?.absoluteString,
            "https://tonapi.io/v2/blockchain/message"
        )
        XCTAssertEqual(
            TonAPIMockURLProtocol.requests.first?.value(forHTTPHeaderField: "Authorization"),
            "Bearer top-secret"
        )

        let directRemote = TonAPIRemoteClient(
            client: factory.tonAPIClient(configuration: configuration)
        )
        do {
            try await directRemote.broadcast(message: signedMessage)
            XCTFail("Expected direct generated-client injection to fail closed")
        } catch let error as TonTransferRemoteError {
            XCTAssertEqual(error, .untrustedSignedOperationEndpoint)
        }
        XCTAssertEqual(TonAPIMockURLProtocol.requestCount, 1)
    }

    private func mockConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TonAPIMockURLProtocol.self]
        return configuration
    }

    private func makeTonChain(nodes: [ChainNodeModel], selectedNode: ChainNodeModel?) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: "-239",
            parentId: nil,
            paraId: nil,
            name: "TON Mainnet",
            xcm: nil,
            nodes: Set(nodes),
            addressPrefix: 0,
            types: nil,
            icon: nil,
            options: nil,
            externalApi: nil,
            selectedNode: selectedNode,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }
}

private final class TonAPIMockURLProtocol: URLProtocol {
    typealias Handler = (TonAPIMockURLProtocol, URLRequest) -> Void

    private static let lock = NSLock()
    private static var handler: Handler?
    private static var onStop: (() -> Void)?
    private static var capturedRequests: [URLRequest] = []

    static var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return capturedRequests
    }

    static var requestCount: Int { requests.count }

    static func install(
        _ handler: @escaping Handler,
        onStop: (() -> Void)? = nil
    ) {
        lock.lock()
        self.handler = handler
        self.onStop = onStop
        capturedRequests = []
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        handler = nil
        onStop = nil
        capturedRequests = []
        lock.unlock()
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.capturedRequests.append(request)
        let handler = Self.handler
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        handler(self, request)
    }

    override func stopLoading() {
        Self.lock.lock()
        let onStop = Self.onStop
        Self.lock.unlock()
        onStop?()
    }
}

final class CrossChainConfirmationViewModelFactoryTests: XCTestCase {
    func testCreateViewModelAddsOriginPreservationNoteForAssetHubChain() {
        let factory = CrossChainConfirmationViewModelFactory()
        let data = makeConfirmationData(destParaId: "1000")

        let viewModel = factory.createViewModel(with: data)

        XCTAssertEqual(viewModel.originPreservationNote, "Origin preserved via reserve transfer")
    }

    func testCreateViewModelSkipsOriginPreservationNoteForNonAssetHubChain() {
        let factory = CrossChainConfirmationViewModelFactory()
        let data = makeConfirmationData(destParaId: "2000")

        let viewModel = factory.createViewModel(with: data)

        XCTAssertNil(viewModel.originPreservationNote)
    }

    private func makeConfirmationData(destParaId: String) -> CrossChainConfirmationData {
        let wallet = AccountGenerator.generateMetaAccount()
        let originAsset = AssetModel(
            id: "origin-asset",
            name: "Origin Token",
            symbol: "ORG",
            precision: 12,
            color: "#3366FF",
            isUtility: true,
            isNative: true
        )
        let destAsset = AssetModel(
            id: "dest-asset",
            name: "Destination Token",
            symbol: "DST",
            precision: 12,
            color: "#33AA66",
            isUtility: true,
            isNative: true
        )
        let originChain = makeChain(
            chainId: "origin-chain",
            paraId: "0",
            name: "Origin Chain",
            asset: originAsset
        )
        let destChain = makeChain(
            chainId: "dest-chain",
            paraId: destParaId,
            name: "Destination Chain",
            asset: destAsset
        )

        return CrossChainConfirmationData(
            wallet: wallet,
            originChainAsset: ChainAsset(chain: originChain, asset: originAsset),
            destChainModel: destChain,
            amount: BigUInt(1_000_000),
            displayAmount: "1.00",
            originChainFee: BalanceViewModel(amount: "0.01", price: nil),
            destChainFee: BalanceViewModel(amount: "0.02", price: nil),
            destChainFeeDecimal: Decimal(string: "0.02") ?? .zero,
            recipientAddress: "recipient-address",
            reviewedRoute: ReviewedCrossChainRouteContext(
                definition: ReviewedXcmRouteRegistry.routes[0],
                providerId: "sora-liberland-xcm"
            )
        )
    }

    private func makeChain(
        chainId: String,
        paraId: String,
        name: String,
        asset: AssetModel
    ) -> ChainModel {
        let node = ChainNodeModel(
            url: URL(string: "wss://\(chainId).example.org")!,
            name: "\(name) Node",
            apikey: nil
        )

        return ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: paraId,
            name: name,
            assets: Set([asset]),
            xcm: nil,
            nodes: Set([node]),
            addressPrefix: 0,
            types: nil,
            icon: URL(string: "https://\(chainId).example.org/icon.png"),
            options: nil,
            externalApi: nil,
            selectedNode: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }
}

private final class AccountInfoFetchingStub: AccountInfoFetchingProtocol {
    var fetchManyInvocations = 0
    var fetchManyResult: [ChainAsset: AccountInfo?] = [:]

    func fetch(
        for _: ChainAsset,
        accountId _: AccountId,
        completionBlock _: @escaping (ChainAsset, AccountInfo?) -> Void
    ) {
        fatalError("Not used in this test")
    }

    func fetch(
        for _: [ChainAsset],
        wallet _: MetaAccountModel,
        completionBlock: @escaping ([ChainAsset: AccountInfo?]) -> Void
    ) {
        completionBlock(fetchManyResult)
    }

    func fetch(
        for chainAsset: ChainAsset,
        accountId _: AccountId
    ) async throws -> (ChainAsset, AccountInfo?) {
        (chainAsset, nil)
    }

    func fetch(
        for _: [ChainAsset],
        wallet _: MetaAccountModel
    ) async throws -> [ChainAsset: AccountInfo?] {
        fetchManyInvocations += 1
        return fetchManyResult
    }

    func fetchByUniqKey(
        for _: [ChainAsset],
        wallet _: MetaAccountModel
    ) async throws -> [ChainAssetKey: AccountInfo?] {
        [:]
    }
}

private final class AccountInfoRemoteServiceStub: AccountInfoRemoteService {
    var fetchInfosInvocations = 0
    var fetchInfosResult: [ChainAssetId: AccountInfo?] = [:]

    func fetchAccountInfos(
        for _: ChainModel,
        wallet _: MetaAccountModel
    ) async throws -> [ChainAssetId: AccountInfo?] {
        fetchInfosInvocations += 1
        return fetchInfosResult
    }

    func fetchAccountInfo(
        for _: ChainAsset,
        wallet _: MetaAccountModel
    ) async throws -> AccountInfo? {
        nil
    }
}

private final class BitcoinBalanceSyncStub: BitcoinBalanceSyncing {
    struct Invocation: Equatable {
        let mnemonic: String
        let passphrase: String
        let network: BitcoinKeyDerivation.Network
        let baseURL: String?
        let gapLimit: Int?
        let maxLookahead: Int
    }

    struct AddressInvocation: Equatable {
        let address: String
        let network: BitcoinKeyDerivation.Network
        let baseURL: String?
    }

    struct DescriptorInvocation: Equatable {
        let descriptor: BitcoinKeyDerivation.AccountDescriptor
        let baseURL: String?
        let gapLimit: Int?
        let maxLookahead: Int
    }

    private let result: BitcoinBalanceSyncResult
    private let addressResult: BitcoinAddressBalanceResult
    private let error: Error?
    private(set) var invocations: [Invocation] = []
    private(set) var addressInvocations: [AddressInvocation] = []
    private(set) var descriptorInvocations: [DescriptorInvocation] = []

    init(
        result: BitcoinBalanceSyncResult = BitcoinBalanceSyncResult(
            confirmedSats: 0,
            mempoolSats: 0,
            totalSats: 0,
            usedAddresses: [],
            discovery: BitcoinReceiveDiscoveryResult(
                addresses: [],
                gapLimit: UniversalWalletRegistry.bitcoinMainnet.defaultGapLimit,
                lastUsedIndex: nil,
                nextReceiveAddress: "",
                nextReceiveIndex: 0,
                usedAddresses: []
            )
        ),
        addressResult: BitcoinAddressBalanceResult? = nil,
        error: Error? = nil
    ) {
        self.result = result
        self.addressResult = addressResult ?? BitcoinAddressBalanceResult(
            confirmedSats: result.confirmedSats,
            mempoolSats: result.mempoolSats,
            totalSats: result.totalSats
        )
        self.error = error
    }

    func balance(
        mnemonic: String,
        passphrase: String,
        network: BitcoinKeyDerivation.Network,
        baseURL: String?,
        gapLimit: Int?,
        maxLookahead: Int
    ) async throws -> BitcoinBalanceSyncResult {
        invocations.append(
            Invocation(
                mnemonic: mnemonic,
                passphrase: passphrase,
                network: network,
                baseURL: baseURL,
                gapLimit: gapLimit,
                maxLookahead: maxLookahead
            )
        )

        if let error {
            throw error
        }

        return result
    }

    func balance(
        address: String,
        network: BitcoinKeyDerivation.Network,
        baseURL: String?
    ) async throws -> BitcoinAddressBalanceResult {
        addressInvocations.append(
            AddressInvocation(address: address, network: network, baseURL: baseURL)
        )
        if let error { throw error }
        return addressResult
    }

    func balance(
        descriptor: BitcoinKeyDerivation.AccountDescriptor,
        baseURL: String?,
        gapLimit: Int?,
        maxLookahead: Int
    ) async throws -> BitcoinBalanceSyncResult {
        descriptorInvocations.append(
            DescriptorInvocation(descriptor: descriptor, baseURL: baseURL, gapLimit: gapLimit, maxLookahead: maxLookahead)
        )
        if let error { throw error }
        return result
    }
}

private struct BitcoinDescriptorProviderStub: BitcoinAccountDescriptorProviding {
    let descriptor: BitcoinKeyDerivation.AccountDescriptor?

    func descriptor(for _: MetaAccountModel, chain _: ChainModel) -> BitcoinKeyDerivation.AccountDescriptor? {
        descriptor
    }
}

private final class SolanaBalanceSyncStub: SolanaBalanceSyncing {
    struct Invocation: Equatable {
        let wallet: String
        let network: UniversalWalletRegistry.SolanaNetwork
        let baseURL: String?
        let includeTokenMetadata: Bool
    }

    private let result: SolanaBalanceSyncResult
    private let error: Error?
    private(set) var invocations: [Invocation] = []

    init(
        result: SolanaBalanceSyncResult = SolanaBalanceSyncResult(
            wallet: "",
            networkId: UniversalWalletRegistry.solanaMainnet.id,
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            syncedAtMillis: 1,
            nativeBalance: UniversalWalletIndexedAssetBalance(
                accountId: UniversalWalletRegistry.solanaMainnet.id,
                ecosystem: .solana,
                chainId: UniversalWalletRegistry.solanaMainnet.chainId,
                assetId: UniversalWalletRegistry.solanaMainnet.nativeAsset.id,
                amount: "0",
                decimals: UniversalWalletRegistry.solanaMainnet.nativeAsset.decimals,
                isNative: true,
                syncedAtMillis: 1
            ),
            tokenBalances: [],
            balances: []
        ),
        error: Error? = nil
    ) {
        self.result = result
        self.error = error
    }

    func balances(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        baseURL: String?,
        includeTokenMetadata: Bool
    ) async throws -> SolanaBalanceSyncResult {
        invocations.append(
            Invocation(
                wallet: wallet,
                network: network,
                baseURL: baseURL,
                includeTokenMetadata: includeTokenMetadata
            )
        )

        if let error {
            throw error
        }

        return result
    }
}

private final class IrohaToriiClientStub: IrohaToriiClientProtocol {
    struct AccountAssetsInvocation: Equatable {
        let accountID: String
        let baseURL: String?
        let limit: Int?
        let cursor: String?
        let network: UniversalWalletRegistry.IrohaNetwork
    }

    private var accountAssetsResponses: [IrohaAccountAssetListResponse]
    private let accountAssetsError: Error?
    private let aliasResolution: IrohaAssetAliasResolution?
    private let assetDefinitionResponse: IrohaAssetDefinitionListItem?
    private let assetDefinitionsResponse: IrohaAssetDefinitionListResponse?
    private var assetDefinitionsResponses: [IrohaAssetDefinitionListResponse]
    private(set) var accountAssetsInvocations: [AccountAssetsInvocation] = []
    private(set) var aliasResolutionInvocations: [String?] = []
    private(set) var assetDefinitionInvocations: [(selector: String, baseURL: String?)] = []
    private(set) var assetDefinitionsCursors: [String?] = []

    init(
        accountAssetsResponse: IrohaAccountAssetListResponse = IrohaAccountAssetListResponse(
            items: [],
            nextCursor: nil,
            total: 0
        ),
        accountAssetsResponses: [IrohaAccountAssetListResponse]? = nil,
        accountAssetsError: Error? = nil,
        aliasResolution: IrohaAssetAliasResolution? = nil,
        assetDefinitionResponse: IrohaAssetDefinitionListItem? = nil,
        assetDefinitionsResponse: IrohaAssetDefinitionListResponse? = nil,
        assetDefinitionsResponses: [IrohaAssetDefinitionListResponse] = []
    ) {
        self.accountAssetsResponses = accountAssetsResponses ?? [accountAssetsResponse]
        self.accountAssetsError = accountAssetsError
        self.aliasResolution = aliasResolution
        self.assetDefinitionResponse = assetDefinitionResponse
        self.assetDefinitionsResponse = assetDefinitionsResponse
        self.assetDefinitionsResponses = assetDefinitionsResponses
    }

    func health(baseURL _: String?) async throws -> Data {
        throw AccountInfoRemoteServiceStubError.notImplemented
    }

    func accounts(
        baseURL _: String?,
        limit _: Int?,
        cursor _: String?
    ) async throws -> IrohaAccountListResponse {
        throw AccountInfoRemoteServiceStubError.notImplemented
    }

    func account(
        accountID _: String,
        baseURL _: String?,
        network _: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> IrohaAccountListItem {
        throw AccountInfoRemoteServiceStubError.notImplemented
    }

    func accountAssets(
        accountID: String,
        baseURL: String?,
        limit: Int?,
        cursor: String?,
        network: UniversalWalletRegistry.IrohaNetwork
    ) async throws -> IrohaAccountAssetListResponse {
        accountAssetsInvocations.append(
            AccountAssetsInvocation(
                accountID: accountID,
                baseURL: baseURL,
                limit: limit,
                cursor: cursor,
                network: network
            )
        )

        if let accountAssetsError {
            throw accountAssetsError
        }

        guard accountAssetsResponses.isNotEmpty else {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }
        return accountAssetsResponses.removeFirst()
    }

    func assetDefinitions(baseURL _: String?) async throws -> IrohaAssetDefinitionListResponse {
        guard let assetDefinitionsResponse else {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }
        return assetDefinitionsResponse
    }

    func assetDefinitions(
        baseURL: String?,
        limit _: Int?,
        cursor: String?
    ) async throws -> IrohaAssetDefinitionListResponse {
        assetDefinitionsCursors.append(cursor)
        if assetDefinitionsResponses.isNotEmpty {
            return assetDefinitionsResponses.removeFirst()
        }
        guard cursor == nil else {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }
        return try await assetDefinitions(baseURL: baseURL)
    }

    func resolveAssetAlias(
        _: String,
        baseURL: String?
    ) async throws -> IrohaAssetAliasResolution {
        aliasResolutionInvocations.append(baseURL)
        guard let aliasResolution else {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }
        return aliasResolution
    }

    func assetDefinition(
        selector: String,
        baseURL: String?
    ) async throws -> IrohaAssetDefinitionListItem {
        assetDefinitionInvocations.append((selector: selector, baseURL: baseURL))
        guard let assetDefinitionResponse else {
            throw AccountInfoRemoteServiceStubError.notImplemented
        }
        return assetDefinitionResponse
    }

    func submitTransaction(noritoBytes _: Data, baseURL _: String?) async throws -> IrohaTransactionSubmissionReceipt {
        throw AccountInfoRemoteServiceStubError.notImplemented
    }

    func transactionStatus(
        hash _: String,
        baseURL _: String?,
        scope _: IrohaTransactionStatusScope
    ) async throws -> IrohaPipelineTransactionStatusResponse {
        throw AccountInfoRemoteServiceStubError.notImplemented
    }
}

private enum AccountInfoRemoteServiceStubError: Error {
    case notImplemented
}

private final class StorageRequestPerformerStub: SSFStorageQueryKit.StorageRequestPerformer {
    var performMixInvocations = 0
    var lastMixRequests: [any MixStorageRequest] = []

    func performSingle<T: Decodable>(
        _: SSFStorageQueryKit.StorageRequest,
        chain _: ChainModel
    ) async throws -> T? { nil }

    func performSingle<T: Decodable>(
        _: SSFStorageQueryKit.StorageRequest,
        withCacheOptions _: SSFStorageQueryKit.CachedStorageRequestTrigger,
        chain _: ChainModel
    ) async -> AsyncThrowingStream<SSFStorageQueryKit.CachedStorageResponse<T>, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }

    func performMultiple<K: Decodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.MultipleRequest,
        chain _: ChainModel
    ) async throws -> [K: T]? { nil }

    func performMultiple<K: Decodable & ScaleCodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.MultipleRequest,
        withCacheOptions _: SSFStorageQueryKit.CachedStorageRequestTrigger,
        chain _: ChainModel
    ) async -> AsyncThrowingStream<SSFStorageQueryKit.CachedStorageResponse<[K: T]>, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }

    func performPrefix<K: Decodable & ScaleCodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.PrefixRequest,
        withCacheOptions _: SSFStorageQueryKit.CachedStorageRequestTrigger,
        chain _: ChainModel
    ) async -> AsyncThrowingStream<SSFStorageQueryKit.CachedStorageResponse<[K: T]>, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }

    func performPrefix<K: Decodable & Hashable, T: Decodable>(
        _: SSFStorageQueryKit.PrefixRequest,
        chain _: ChainModel
    ) async throws -> [K: T]? { nil }

    func perform(
        _ requests: [any MixStorageRequest],
        chain _: ChainModel
    ) async throws -> [MixStorageResponse] {
        performMixInvocations += 1
        lastMixRequests = requests
        return []
    }
}

final class LegacyTonJettonCatalogTests: XCTestCase {
    private let master = "0:" + String(repeating: "11", count: 32)
    private let ownerWallet = "0:" + String(repeating: "22", count: 32)

    func testExistingOwnerWalletAssetRetainsItsIdWithoutNewMasterDuplicate() async throws {
        let legacy = AssetModel(
            id: ownerWallet,
            name: "Legacy token",
            symbol: "JET",
            precision: 6,
            currencyId: ownerWallet,
            isUtility: false,
            isNative: false,
            type: .xcm
        )
        let chain = makeChain(id: "-239", assets: [legacy])
        let repository = LegacyTonCatalogRepository(models: [chain])
        let injector = TonJettonInjectorImpl(chainModelRepository: AsyncAnyRepository(repository), eventCenter: EventCenterProtocolStub(), logger: Logger.shared)
        await injector.inject(jettonItems: [try balance(wallet: ownerWallet)], chainId: chain.chainId)
        let saved = try await repository.fetch(by: chain.chainId, options: RepositoryFetchOptions())
        XCTAssertEqual(saved?.assets, [legacy])
    }

    func testNewOwnerDiscoversMasterWithoutPublishingItsPrivateWalletAlias() async throws {
        let legacy = AssetModel(
            id: ownerWallet,
            name: "Legacy token",
            symbol: "JET",
            precision: 6,
            currencyId: ownerWallet,
            isUtility: false,
            isNative: false,
            type: .xcm
        )
        let chain = makeChain(id: "-239", assets: [legacy])
        let repository = LegacyTonCatalogRepository(models: [chain])
        let injector = TonJettonInjectorImpl(chainModelRepository: AsyncAnyRepository(repository), eventCenter: EventCenterProtocolStub(), logger: Logger.shared)
        let anotherWallet = "0:" + String(repeating: "33", count: 32)
        await injector.inject(jettonItems: [try balance(wallet: anotherWallet)], chainId: chain.chainId)
        let saved = try await repository.fetch(by: chain.chainId, options: RepositoryFetchOptions())
        XCTAssertEqual(Set(saved?.assets.map(\.id) ?? []), Set([ownerWallet, master]))
        XCTAssertFalse(saved?.assets.contains(where: { $0.id == anotherWallet }) ?? true)
    }

    func testExplicitNetworkInjectionDoesNotModifyOtherNetworkAfterToggleChanges() async throws {
        let mainnet = makeChain(id: "-239", assets: [])
        let testnet = makeChain(id: "-3", assets: [])
        let repository = LegacyTonCatalogRepository(models: [mainnet, testnet])
        let injector = TonJettonInjectorImpl(chainModelRepository: AsyncAnyRepository(repository), eventCenter: EventCenterProtocolStub(), logger: Logger.shared)
        await injector.inject(jettonItems: [try balance(wallet: ownerWallet)], chainId: testnet.chainId)
        let originalMainnet = try await repository.fetch(by: mainnet.chainId, options: RepositoryFetchOptions())
        let updatedTestnet = try await repository.fetch(by: testnet.chainId, options: RepositoryFetchOptions())
        XCTAssertEqual(originalMainnet?.assets.count, 0)
        XCTAssertEqual(updatedTestnet?.assets.map(\.id), [master])
    }

    func testNativePriceInjectionUsesExplicitOriginalNetwork() async throws {
        func ton(priceId: String) -> AssetModel {
            AssetModel(
                id: "ton",
                name: "TON",
                symbol: "TON",
                precision: 9,
                isUtility: true,
                isNative: true,
                coingeckoPriceId: priceId
            )
        }
        let mainnetPriceId = "legacy-ton-" + UUID().uuidString
        let testnetPriceId = "legacy-ton-" + UUID().uuidString
        let mainnet = makeChain(id: "-239", assets: [ton(priceId: mainnetPriceId)])
        let testnet = makeChain(id: "-3", assets: [ton(priceId: testnetPriceId)])
        let repository = LegacyTonCatalogRepository(models: [mainnet, testnet])
        let injector = TonJettonInjectorImpl(chainModelRepository: AsyncAnyRepository(repository), eventCenter: EventCenterProtocolStub(), logger: Logger.shared)
        let rate = PriceData(currencyId: "usd", priceId: "", price: "2.5", fiatDayChange: 1, coingeckoPriceId: nil)
        await injector.inject(tonPriceData: [rate], chainId: testnet.chainId)
        XCTAssertNil(ExactAssetPriceCache.shared.price(priceId: mainnetPriceId, currencyId: "usd"))
        XCTAssertEqual(ExactAssetPriceCache.shared.price(priceId: testnetPriceId, currencyId: "usd")?.price, "2.5")
    }

    private func makeChain(id: String, assets: Set<AssetModel>) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: id,
            parentId: nil,
            paraId: nil,
            name: "TON",
            assets: assets,
            xcm: nil,
            nodes: [],
            addressPrefix: 0,
            icon: nil,
            options: nil,
            externalApi: nil,
            customNodes: nil,
            iosMinAppVersion: nil,
            identityChain: nil
        )
    }

    private func balance(wallet: String) throws -> TonJettonBalance {
        let preview = try JSONDecoder().decode(Components.Schemas.JettonPreview.self, from: JSONSerialization.data(withJSONObject: [
            "address": master, "name": "Token", "symbol": "JET", "decimals": 6,
            "image": "https://example.org/token.png", "verification": "whitelist"
        ]))
        return TonJettonBalance(
            item: TonJettonItem(
                jettonInfo: try TonJettonInfo(jettonPreview: preview),
                walletAddress: try TonSwift.Address.parse(wallet)
            ),
            quantity: BigUInt(42),
            priceData: []
        )
    }
}

private actor LegacyTonCatalogRepository: AsyncCoreDataRepository {
    typealias Model = ChainModel
    private var models: [String: ChainModel]
    init(models: [ChainModel]) { self.models = Dictionary(uniqueKeysWithValues: models.map { ($0.chainId, $0) }) }
    func fetch(by modelIds: [String], options _: RepositoryFetchOptions) async throws -> [ChainModel] { modelIds.compactMap { models[$0] } }
    func fetch(by modelId: String, options _: RepositoryFetchOptions) async throws -> ChainModel? { models[modelId] }
    func fetchAll(with _: RepositoryFetchOptions) async throws -> [ChainModel] { Array(models.values) }
    func save(models values: [ChainModel], deleteIds: [String]) async {
        deleteIds.forEach { models.removeValue(forKey: $0) }
        values.forEach { models[$0.chainId] = $0 }
    }
}

private final class RecordingIrohaCatalogInjector: DynamicAssetCatalogInjecting {
    private(set) var injectionCount = 0

    func inject(assetModels _: [AssetModel], into _: ChainModel) async {
        injectionCount += 1
    }
}

/// Payment reservations persist in Application Support across test runs. Service tests
/// that derive a fixed payment identity start and finish with an empty store.
private func removePendingXorPayments() throws {
    let directory = try PendingXorPayments.fileURL(for: "cleanup").deletingLastPathComponent()
    for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
        try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }
}
