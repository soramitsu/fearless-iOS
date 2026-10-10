import XCTest
import BigInt
import SSFModels
@testable import fearless

/// A Bitcoin/Solana veto is enforced where Send routes the network (before account lookup,
/// cache access or transport construction) and again inside `submit`, so a veto that
/// arrives after the fee quote still prevents key access, signing and broadcast.
final class SendDependencyGateTests: XCTestCase {
    func testPrepareDependencies_whenBitcoinPaused_thenThrowsPausedBeforeAccountLookup() async {
        let container = makeContainer(
            wallet: AccountGenerator.generateMetaAccount(),
            remoteConfig: RemoteConfigBox(Self.vetoConfig(bitcoin: false))
        )

        for chainId in [UniversalWalletRegistry.bitcoinMainnet.chainId, UniversalWalletRegistry.bitcoinTestnet.id] {
            do {
                _ = try await container.prepareDepencies(chainAsset: Self.chainAsset(chainId: chainId, asset: Self.btcAsset))
                XCTFail("Expected paused Bitcoin routing for \(chainId)")
            } catch let error as UniversalWalletSendRoutingError {
                XCTAssertEqual(error, .bitcoinSendPaused)
            } catch {
                XCTFail("Expected the veto before account lookup for \(chainId), got \(error)")
            }
        }
    }

    func testPrepareDependencies_whenSolanaPaused_thenThrowsPausedBeforeAccountLookup() async {
        let container = makeContainer(
            wallet: AccountGenerator.generateMetaAccount(),
            remoteConfig: RemoteConfigBox(Self.vetoConfig(solana: false))
        )

        for chainId in [UniversalWalletRegistry.solanaMainnet.chainId, UniversalWalletRegistry.solanaDevnet.id] {
            do {
                _ = try await container.prepareDepencies(chainAsset: Self.chainAsset(chainId: chainId, asset: Self.solAsset))
                XCTFail("Expected paused Solana routing for \(chainId)")
            } catch let error as UniversalWalletSendRoutingError {
                XCTAssertEqual(error, .solanaSendPaused)
            } catch {
                XCTFail("Expected the veto before account lookup for \(chainId), got \(error)")
            }
        }
    }

    func testPrepareDependencies_whenOnlyBitcoinIsVetoed_thenSolanaStillRoutes() async {
        let container = makeContainer(
            wallet: AccountGenerator.generateMetaAccount(),
            remoteConfig: RemoteConfigBox(Self.vetoConfig(bitcoin: false))
        )

        do {
            _ = try await container.prepareDepencies(
                chainAsset: Self.chainAsset(chainId: UniversalWalletRegistry.solanaMainnet.chainId, asset: Self.solAsset)
            )
            XCTFail("Expected the missing Solana account to be reported")
        } catch ChainAccountFetchingError.accountNotExists {
            // Routed past the gate to the ordinary account lookup.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testPrepareDependencies_whenEnabledByDefault_thenRoutesBitcoinToGatedTransferService() async throws {
        let wallet = try Self.walletWithBitcoinAccount()
        let container = SendDepencyContainer(
            wallet: wallet,
            operationManager: fearless.OperationManagerFacade.sharedManager
        )

        let dependencies = try await container.prepareDepencies(
            chainAsset: Self.chainAsset(chainId: UniversalWalletRegistry.bitcoinMainnet.chainId, asset: Self.btcAsset)
        )

        XCTAssertTrue(dependencies.transferService is BitcoinTransferService)
    }

    func testPrepareDependencies_whenVetoArrivesAfterRouting_thenCachedServiceIsNotReturned() async throws {
        let wallet = try Self.walletWithBitcoinAccount()
        let remoteConfig = RemoteConfigBox(.defaultConfig)
        let container = makeContainer(wallet: wallet, remoteConfig: remoteConfig)
        let chainAsset = Self.chainAsset(chainId: UniversalWalletRegistry.bitcoinMainnet.chainId, asset: Self.btcAsset)
        _ = try await container.prepareDepencies(chainAsset: chainAsset)

        remoteConfig.config = Self.vetoConfig(bitcoin: false)

        do {
            _ = try await container.prepareDepencies(chainAsset: chainAsset)
            XCTFail("Expected the cached Bitcoin service to be withheld after a veto")
        } catch let error as UniversalWalletSendRoutingError {
            XCTAssertEqual(error, .bitcoinSendPaused)
        }
    }

    func testBitcoinSubmit_whenVetoArrivesAfterQuote_thenNoKeyAccessOrBroadcast() async throws {
        let wallet = try Self.walletWithBitcoinAccount()
        let chain = Self.chain(chainId: UniversalWalletRegistry.bitcoinMainnet.chainId, asset: Self.btcAsset)
        let client = BitcoinIndexerClientSpy()
        let mnemonicProvider = CountingMnemonicProvider(mnemonic: Self.mnemonic)
        let remoteConfig = RemoteConfigBox(.defaultConfig)
        let service = BitcoinTransferService(
            wallet: wallet,
            chain: chain,
            client: client,
            mnemonicProvider: mnemonicProvider,
            sendGate: UniversalSendGate(policy: .production, remoteConfig: { remoteConfig.config })
        )
        let transfer = Self.bitcoinTransfer(chain: chain)

        let fee = try await service.estimateFee(for: transfer)
        let mnemonicReadsAfterQuote = mnemonicProvider.callCount
        remoteConfig.config = Self.vetoConfig(bitcoin: false)

        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Expected the vetoed Bitcoin transfer to stop before broadcast")
        } catch TransferServiceError.bitcoinSendPaused {
            // Expected.
        }

        XCTAssertGreaterThan(fee, .zero)
        XCTAssertEqual(client.broadcastCallCount, 0)
        XCTAssertEqual(mnemonicProvider.callCount, mnemonicReadsAfterQuote)
    }

    func testBitcoinSubmit_whenNotVetoed_thenBroadcastsOnce() async throws {
        let wallet = try Self.walletWithBitcoinAccount()
        let chain = Self.chain(chainId: UniversalWalletRegistry.bitcoinMainnet.chainId, asset: Self.btcAsset)
        let client = BitcoinIndexerClientSpy()
        let service = BitcoinTransferService(
            wallet: wallet,
            chain: chain,
            client: client,
            mnemonicProvider: CountingMnemonicProvider(mnemonic: Self.mnemonic),
            sendGate: UniversalSendGate(policy: .production, remoteConfig: { .defaultConfig })
        )
        let transfer = Self.bitcoinTransfer(chain: chain)

        _ = try await service.estimateFee(for: transfer)
        let txid = try await service.submit(transfer: transfer)

        XCTAssertEqual(client.broadcastCallCount, 1)
        XCTAssertEqual(txid, Self.expectedBitcoinTxid)
    }

    func testSolanaSubmit_whenVetoed_thenNoKeyAccessRpcOrBroadcast() async throws {
        let account = try SolanaKeyDerivation.deriveAccount(mnemonic: Self.mnemonic)
        let wallet = AccountGenerator.generateMetaAccount(with: [
            ChainAccountModel(
                chainId: UniversalWalletRegistry.solanaMainnet.chainId,
                accountId: account.publicKey,
                publicKey: account.publicKey,
                cryptoType: CryptoType.ed25519.rawValue,
                ethereumBased: false
            )
        ])
        let chain = Self.chain(chainId: UniversalWalletRegistry.solanaMainnet.chainId, asset: Self.solAsset)
        let rpc = SolanaRpcClientSpy()
        let mnemonicProvider = CountingMnemonicProvider(mnemonic: Self.mnemonic)
        let service = try SolanaTransferService(
            wallet: wallet,
            chain: chain,
            rpcClient: rpc,
            mnemonicProvider: mnemonicProvider,
            sendGate: UniversalSendGate(policy: .production, remoteConfig: { Self.vetoConfig(solana: false) })
        )
        let transfer = Transfer(
            chainAsset: ChainAsset(chain: chain, asset: Self.solAsset),
            amount: BigUInt(1_000_000),
            receiver: Self.solanaRecipient,
            tip: nil,
            appId: nil
        )

        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Expected the vetoed Solana transfer to stop before signing")
        } catch TransferServiceError.solanaSendPaused {
            // Expected.
        }

        XCTAssertEqual(rpc.callCount, 0)
        XCTAssertEqual(mnemonicProvider.callCount, 0)
    }

    // MARK: - Helpers

    private func makeContainer(wallet: MetaAccountModel, remoteConfig: RemoteConfigBox) -> SendDepencyContainer {
        SendDepencyContainer(
            wallet: wallet,
            operationManager: fearless.OperationManagerFacade.sharedManager,
            tonSendReleasePolicy: .production,
            universalSendGate: UniversalSendGate(policy: .production, remoteConfig: { remoteConfig.config })
        )
    }

    private static func vetoConfig(bitcoin: Bool = true, solana: Bool = true) -> FeatureToggleConfig {
        var explicit: [RemoteKillSwitch: Bool] = [:]
        if !bitcoin {
            explicit[.bitcoinSend] = false
        }
        if !solana {
            explicit[.solanaSend] = false
        }
        return FeatureToggleConfig(
            pendulumCaseEnabled: false,
            nftEnabled: true,
            bitcoinSendEnabled: bitcoin,
            solanaSendEnabled: solana,
            explicitKillSwitches: explicit
        )
    }

    private static let mnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
    fileprivate static let bitcoinSource = "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu"
    fileprivate static let expectedBitcoinTxid = "94c9b9d5070f24e06725b1000d9b1a0d46473d07b59088aca35e3d3da345023d"
    private static let bitcoinRecipient = "bc1qslk39wvggqa0vl8nd6jckaz54dw3vk45c5w60m"
    private static let solanaRecipient = "9WzDXwBbmkg8ZTbNMqUxvQRAyrZzDsGYdLVL9zYtAWWM"
    private static let btcAsset = AssetModel(
        id: "BTC",
        name: "Bitcoin",
        symbol: "BTC",
        precision: 8,
        isUtility: true,
        isNative: true
    )
    private static let solAsset = AssetModel(
        id: "SOL",
        name: "Solana",
        symbol: "SOL",
        precision: 9,
        isUtility: true,
        isNative: true
    )

    private static func walletWithBitcoinAccount() throws -> MetaAccountModel {
        let account = try BitcoinKeyDerivation.deriveAccount(mnemonic: mnemonic, network: .mainnet)
        return AccountGenerator.generateMetaAccount(with: [
            ChainAccountModel(
                chainId: UniversalWalletRegistry.bitcoinMainnet.chainId,
                accountId: account.publicKey,
                publicKey: account.publicKey,
                cryptoType: CryptoType.ecdsa.rawValue,
                ethereumBased: false
            )
        ])
    }

    private static func bitcoinTransfer(chain: ChainModel) -> Transfer {
        Transfer(
            chainAsset: ChainAsset(chain: chain, asset: btcAsset),
            amount: BigUInt(50000),
            receiver: bitcoinRecipient,
            tip: nil,
            appId: nil
        )
    }

    private static func chainAsset(chainId: String, asset: AssetModel) -> ChainAsset {
        ChainAsset(chain: chain(chainId: chainId, asset: asset), asset: asset)
    }

    private static func chain(chainId: String, asset: AssetModel) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: chainId,
            parentId: nil,
            paraId: nil,
            name: asset.name,
            assets: [asset],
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
}

private final class RemoteConfigBox {
    var config: FeatureToggleConfig

    init(_ config: FeatureToggleConfig) {
        self.config = config
    }
}

private final class CountingMnemonicProvider: BitcoinMnemonicProviding {
    private let mnemonic: String?
    private(set) var callCount = 0

    init(mnemonic: String?) {
        self.mnemonic = mnemonic
    }

    func mnemonic(for _: MetaAccountModel, chain _: ChainModel) throws -> String? {
        callCount += 1
        return mnemonic
    }
}

private final class BitcoinIndexerClientSpy: BitcoinIndexerClientProtocol {
    private(set) var broadcastCallCount = 0

    func address(address: String, network _: BitcoinIndexerNetwork, baseURL _: String?) async throws -> BitcoinEsploraAddress {
        let isFunded = address.lowercased() == SendDependencyGateTests.bitcoinSource
        return BitcoinEsploraAddress(
            address: address,
            chainStats: BitcoinEsploraStats(
                fundedTxoCount: isFunded ? 1 : 0,
                fundedTxoSum: isFunded ? 100_000 : 0,
                spentTxoCount: 0,
                spentTxoSum: 0,
                txCount: isFunded ? 1 : 0
            ),
            mempoolStats: BitcoinEsploraStats(
                fundedTxoCount: 0,
                fundedTxoSum: 0,
                spentTxoCount: 0,
                spentTxoSum: 0,
                txCount: 0
            )
        )
    }

    func utxos(address: String, network _: BitcoinIndexerNetwork, baseURL _: String?) async throws -> [BitcoinEsploraUtxo] {
        guard address.lowercased() == SendDependencyGateTests.bitcoinSource else {
            return []
        }
        return [
            BitcoinEsploraUtxo(
                txid: String(repeating: "11", count: 32),
                vout: 1,
                value: 100_000,
                status: BitcoinEsploraTxStatus(confirmed: true, blockHash: nil, blockHeight: nil, blockTime: nil)
            )
        ]
    }

    func transactions(
        address _: String,
        network _: BitcoinIndexerNetwork,
        baseURL _: String?,
        lastSeenTxid _: String?,
        mempool _: Bool
    ) async throws -> [BitcoinEsploraTransaction] {
        []
    }

    func feeEstimates(network _: BitcoinIndexerNetwork, baseURL _: String?) async throws -> [String: Double] {
        ["2": 2]
    }

    func broadcastTransaction(txHex _: String, network _: BitcoinIndexerNetwork, baseURL _: String?) async throws -> String {
        broadcastCallCount += 1
        // RFC6979 signing makes the transaction for this fixed UTXO, amount and fee rate
        // deterministic (the same vector as BitcoinSendServiceTests).
        return SendDependencyGateTests.expectedBitcoinTxid
    }
}

private final class SolanaRpcClientSpy: SolanaRpcClientProtocol {
    private(set) var callCount = 0

    func latestBlockhash(commitment _: SolanaRpcCommitment, rpcURL _: String?) async throws -> SolanaLatestBlockhashResponse {
        callCount += 1
        throw SolanaRpcClientSpyError.unexpectedCall
    }

    func feeForMessage(
        _: String,
        commitment _: SolanaRpcCommitment,
        rpcURL _: String?
    ) async throws -> SolanaFeeForMessageResponse {
        callCount += 1
        throw SolanaRpcClientSpyError.unexpectedCall
    }

    func minimumBalanceForRentExemption(
        dataLength _: Int,
        commitment _: SolanaRpcCommitment,
        rpcURL _: String?
    ) async throws -> Int64 {
        callCount += 1
        throw SolanaRpcClientSpyError.unexpectedCall
    }

    func accountExists(address _: String, commitment _: SolanaRpcCommitment, rpcURL _: String?) async throws -> Bool {
        callCount += 1
        throw SolanaRpcClientSpyError.unexpectedCall
    }

    func simulateTransaction(
        _: String,
        options _: SolanaSimulationOptions,
        rpcURL _: String?
    ) async throws -> SolanaSimulationResponse {
        callCount += 1
        throw SolanaRpcClientSpyError.unexpectedCall
    }

    func sendRawTransaction(_: String, options _: SolanaBroadcastOptions, rpcURL _: String?) async throws -> String {
        callCount += 1
        throw SolanaRpcClientSpyError.unexpectedCall
    }
}

private enum SolanaRpcClientSpyError: Error {
    case unexpectedCall
}
