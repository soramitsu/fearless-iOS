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

// MARK: - Local-chain end-to-end

/// Drives the real Bitcoin and Solana transfer services (planner, builder, signer, indexer and
/// RPC clients) against local private chains started by `scripts/test-local-chain-sends.sh`:
/// `bitcoind -regtest` behind an Esplora-compatible shim, and `solana-test-validator`. Skipped
/// when the runner's endpoints are absent; every request is confined to 127.0.0.1.
final class SendLocalChainE2ETests: XCTestCase {
    private var defaultsSuiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        // The release gate reads the process-wide remote config; give it an empty remembered
        // state so "enabled by default" is what the build ships, not a leftover veto.
        defaultsSuiteName = "SendLocalChainE2ETests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
        MultiChainFeaturePolicy.useKillSwitchStoreForTests(RemoteKillSwitchStore(defaults: defaults))
        MultiChainFeaturePolicy.update(.defaultConfig)
    }

    override func tearDown() {
        MultiChainFeaturePolicy.useKillSwitchStoreForTests(RemoteKillSwitchStore())
        MultiChainFeaturePolicy.update(.defaultConfig)
        defaults.removePersistentDomain(forName: defaultsSuiteName)
        defaults = nil
        super.tearDown()
    }

    func testBitcoinRegtestSend_whenEnabledByDefault_thenRecipientChangeAndFeeAreExactOnChain() async throws {
        let esplora = try LocalRegtestEsplora(baseURL: localEndpoint("FEARLESS_E2E_ESPLORA_URL"))
        let mnemonic = Self.bitcoinSenderMnemonic
        let sender = try BitcoinKeyDerivation.deriveAccount(mnemonic: mnemonic, network: .testnet)
        let recipient = try BitcoinKeyDerivation.deriveAccount(mnemonic: Self.recipientMnemonic, network: .testnet)
        let fundingTxid = try await esplora.fund(address: sender.firstReceiveAddress, sats: 1_000_000)
        let service = makeBitcoinService(mnemonic: mnemonic, publicKey: sender.publicKey, esplora: esplora)
        let transfer = Self.bitcoinTransfer(sats: 250_000, recipient: recipient.firstReceiveAddress)

        let quotedFee = try await service.estimateFee(for: transfer)
        let txid = try await service.submit(transfer: transfer)

        let mempool = try await esplora.mempool()
        XCTAssertTrue(mempool.contains(txid))
        _ = try await esplora.mine(blocks: 1)
        let transaction = try await esplora.transaction(txid)
        XCTAssertTrue(transaction.status.confirmed)
        XCTAssertEqual(transaction.vin.map(\.txid), [fundingTxid])
        XCTAssertEqual(transaction.fee, Int64(quotedFee))
        XCTAssertEqual(transaction.vout.count, 2)
        XCTAssertEqual(transaction.vout.first { $0.scriptpubkeyAddress == recipient.firstReceiveAddress }?.value, 250_000)
        XCTAssertEqual(
            transaction.vout.first { $0.scriptpubkeyAddress == sender.firstReceiveAddress }?.value,
            1_000_000 - 250_000 - Int64(quotedFee)
        )
        let remaining = try await esplora.utxos(address: sender.firstReceiveAddress)
        XCTAssertEqual(remaining.map(\.txid), [txid])
    }

    func testBitcoinRegtestSend_whenVetoArrivesAfterQuote_thenNothingIsBroadcast() async throws {
        let esplora = try LocalRegtestEsplora(baseURL: localEndpoint("FEARLESS_E2E_ESPLORA_URL"))
        let mnemonic = Self.bitcoinVetoedMnemonic
        let sender = try BitcoinKeyDerivation.deriveAccount(mnemonic: mnemonic, network: .testnet)
        let recipient = try BitcoinKeyDerivation.deriveAccount(mnemonic: Self.recipientMnemonic, network: .testnet)
        let fundingTxid = try await esplora.fund(address: sender.firstReceiveAddress, sats: 500_000)
        let service = makeBitcoinService(mnemonic: mnemonic, publicKey: sender.publicKey, esplora: esplora)
        let transfer = Self.bitcoinTransfer(sats: 100_000, recipient: recipient.firstReceiveAddress)
        _ = try await service.estimateFee(for: transfer)
        let mempoolBefore = try await esplora.mempool()

        // The emergency veto arrives through the real remote-config path after the review screen.
        try MultiChainFeaturePolicy.update(
            GithubJSONDecoder().decode(FeatureToggleConfig.self, from: Data(#"{"bitcoin_send_enabled":false}"#.utf8))
        )

        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Expected the vetoed transfer to stop before broadcast")
        } catch TransferServiceError.bitcoinSendPaused {
            // Expected.
        }

        let mempoolAfter = try await esplora.mempool()
        XCTAssertEqual(Set(mempoolAfter), Set(mempoolBefore))
        let utxos = try await esplora.utxos(address: sender.firstReceiveAddress)
        XCTAssertEqual(utxos.map(\.txid), [fundingTxid])
    }

    func testSolanaLocalValidatorSend_whenEnabledByDefault_thenTransferConfirmsWithExactAmounts() async throws {
        let validator = try LocalSolanaValidator(rpcURL: localEndpoint("FEARLESS_E2E_SOLANA_RPC_URL"))
        let mnemonic = Self.solanaSenderMnemonic
        let sender = try SolanaKeyDerivation.deriveAccount(mnemonic: mnemonic)
        let recipient = try SolanaKeyDerivation.deriveAccount(mnemonic: Self.recipientMnemonic)
        try await validator.airdrop(to: sender.address, lamports: 2_000_000_000)
        let service = try makeSolanaService(mnemonic: mnemonic, publicKey: sender.publicKey, validator: validator)
        let transfer = Self.solanaTransfer(lamports: 10_000_000, recipient: recipient.address, rpcURL: validator.rpcURL)
        let senderBefore = try await validator.balance(of: sender.address)
        let recipientBefore = try await validator.balance(of: recipient.address)

        let quotedFee = try await service.estimateFee(for: transfer)
        let signature = try await service.submit(transfer: transfer)
        try await validator.waitUntilConfirmed(signature)

        let senderAfter = try await validator.balance(of: sender.address)
        let recipientAfter = try await validator.balance(of: recipient.address)
        XCTAssertEqual(recipientAfter - recipientBefore, 10_000_000)
        XCTAssertEqual(senderBefore - senderAfter, 10_000_000 + Int64(quotedFee))
    }

    func testSolanaLocalValidatorSend_whenVetoed_thenNoSignatureReachesTheValidator() async throws {
        let validator = try LocalSolanaValidator(rpcURL: localEndpoint("FEARLESS_E2E_SOLANA_RPC_URL"))
        let mnemonic = Self.solanaVetoedMnemonic
        let sender = try SolanaKeyDerivation.deriveAccount(mnemonic: mnemonic)
        let recipient = try SolanaKeyDerivation.deriveAccount(mnemonic: Self.recipientMnemonic)
        try await validator.airdrop(to: sender.address, lamports: 1_000_000_000)
        let service = try makeSolanaService(mnemonic: mnemonic, publicKey: sender.publicKey, validator: validator)
        let transfer = Self.solanaTransfer(lamports: 5_000_000, recipient: recipient.address, rpcURL: validator.rpcURL)
        _ = try await service.estimateFee(for: transfer)
        let signaturesBefore = try await validator.signatureCount(for: sender.address)
        let balanceBefore = try await validator.balance(of: sender.address)

        try MultiChainFeaturePolicy.update(
            GithubJSONDecoder().decode(FeatureToggleConfig.self, from: Data(#"{"solana_send_enabled":false}"#.utf8))
        )

        do {
            _ = try await service.submit(transfer: transfer)
            XCTFail("Expected the vetoed transfer to stop before signing")
        } catch TransferServiceError.solanaSendPaused {
            // Expected.
        }

        let signaturesAfter = try await validator.signatureCount(for: sender.address)
        let balanceAfter = try await validator.balance(of: sender.address)
        XCTAssertEqual(signaturesAfter, signaturesBefore)
        XCTAssertEqual(balanceAfter, balanceBefore)
    }

    // MARK: - Builders

    private func localEndpoint(_ name: String) throws -> URL {
        guard let value = ProcessInfo.processInfo.environment[name], let url = URL(string: value) else {
            throw XCTSkip("\(name) is not set; run scripts/test-local-chain-sends.sh to start the local chains")
        }
        guard url.scheme == "http", ["127.0.0.1", "localhost"].contains(url.host ?? "") else {
            XCTFail("\(name) must point at a local chain on 127.0.0.1, got \(value)")
            throw LocalChainError.notLocal(value)
        }
        return url
    }

    private func makeBitcoinService(
        mnemonic: String,
        publicKey: Data,
        esplora: LocalRegtestEsplora
    ) -> BitcoinTransferService {
        let wallet = AccountGenerator.generateMetaAccount(with: [
            ChainAccountModel(
                chainId: UniversalWalletRegistry.bitcoinTestnet.chainId,
                accountId: publicKey,
                publicKey: publicKey,
                cryptoType: CryptoType.ecdsa.rawValue,
                ethereumBased: false
            )
        ])
        return BitcoinTransferService(
            wallet: wallet,
            chain: Self.bitcoinChain,
            client: BitcoinIndexerClient(transport: esplora.transport),
            mnemonicProvider: LocalChainMnemonicProvider(mnemonic: mnemonic),
            sendGate: .production
        )
    }

    private func makeSolanaService(
        mnemonic: String,
        publicKey: Data,
        validator: LocalSolanaValidator
    ) throws -> SolanaTransferService {
        let wallet = AccountGenerator.generateMetaAccount(with: [
            ChainAccountModel(
                chainId: UniversalWalletRegistry.solanaMainnet.chainId,
                accountId: publicKey,
                publicKey: publicKey,
                cryptoType: CryptoType.ed25519.rawValue,
                ethereumBased: false
            )
        ])
        return try SolanaTransferService(
            wallet: wallet,
            chain: Self.solanaChain(rpcURL: validator.rpcURL),
            balanceSync: validator,
            mnemonicProvider: LocalChainMnemonicProvider(mnemonic: mnemonic),
            sendGate: .production
        )
    }

    private static let bitcoinSenderMnemonic =
        "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
    private static let bitcoinVetoedMnemonic =
        "legal winner thank year wave sausage worth useful legal winner thank yellow"
    private static let solanaSenderMnemonic =
        "letter advice cage absurd amount doctor acoustic avoid letter advice cage above"
    private static let solanaVetoedMnemonic =
        "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong"
    private static let recipientMnemonic =
        "void come effort suffer camp survey warrior heavy shoot primary clutch crush open amazing screen patrol group space point ten exist slush involve unfold"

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

    private static let bitcoinChain = ChainModel(
        rank: nil,
        disabled: false,
        chainId: UniversalWalletRegistry.bitcoinTestnet.chainId,
        parentId: nil,
        paraId: nil,
        name: "Bitcoin Testnet",
        assets: [btcAsset],
        xcm: nil,
        nodes: [],
        addressPrefix: 0,
        types: nil,
        icon: nil,
        options: [.testnet],
        externalApi: nil,
        selectedNode: nil,
        customNodes: nil,
        iosMinAppVersion: nil,
        identityChain: nil
    )

    private static func solanaChain(rpcURL: URL) -> ChainModel {
        ChainModel(
            rank: nil,
            disabled: false,
            chainId: UniversalWalletRegistry.solanaMainnet.chainId,
            parentId: nil,
            paraId: nil,
            name: "Solana",
            assets: [solAsset],
            xcm: nil,
            nodes: [ChainNodeModel(url: rpcURL, name: "solana-test-validator", apikey: nil)],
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

    private static func bitcoinTransfer(sats: Int64, recipient: String) -> Transfer {
        Transfer(
            chainAsset: ChainAsset(chain: bitcoinChain, asset: btcAsset),
            amount: BigUInt(UInt64(sats)),
            receiver: recipient,
            tip: nil,
            appId: nil
        )
    }

    private static func solanaTransfer(lamports: Int64, recipient: String, rpcURL: URL) -> Transfer {
        Transfer(
            chainAsset: ChainAsset(chain: solanaChain(rpcURL: rpcURL), asset: solAsset),
            amount: BigUInt(UInt64(lamports)),
            receiver: recipient,
            tip: nil,
            appId: nil
        )
    }
}

private enum LocalChainError: Error {
    case notLocal(String)
    case unexpectedRequest(String)
    case rpc(String)
    case timeout(String)
}

private struct LocalChainMnemonicProvider: BitcoinMnemonicProviding {
    let mnemonic: String

    func mnemonic(for _: MetaAccountModel, chain _: ChainModel) throws -> String? {
        mnemonic
    }
}

/// Points the app's real `BitcoinIndexerClient` at the regtest shim. Only requests for the
/// testnet Esplora base the transfer service resolves are rewritten; anything else is refused,
/// so a test can never reach a public indexer.
private struct LocalEsploraTransport: UniversalWalletHTTPTransport {
    let localBaseURL: URL
    private let inner = URLSessionUniversalWalletHTTPTransport()

    func perform(_ request: URLRequest) async throws -> Data {
        let upstream = BitcoinIndexerNetwork.testnet.defaultBaseURL.absoluteString
        guard let url = request.url?.absoluteString, url.hasPrefix(upstream),
              let local = URL(string: localBaseURL.absoluteString + url.dropFirst(upstream.count))
        else {
            throw LocalChainError.unexpectedRequest(request.url?.absoluteString ?? "nil")
        }
        var redirected = request
        redirected.url = local
        return try await inner.perform(redirected)
    }
}

private struct LocalRegtestEsplora {
    struct Transaction: Decodable {
        struct Input: Decodable {
            let txid: String?
        }

        struct Output: Decodable {
            let scriptpubkeyAddress: String?
            let value: Int64

            private enum CodingKeys: String, CodingKey {
                case scriptpubkeyAddress = "scriptpubkey_address"
                case value
            }
        }

        let txid: String
        let fee: Int64?
        let vin: [Input]
        let vout: [Output]
        let status: BitcoinEsploraTxStatus
    }

    let baseURL: URL
    let transport: LocalEsploraTransport

    init(baseURL: URL) {
        self.baseURL = baseURL
        transport = LocalEsploraTransport(localBaseURL: baseURL)
    }

    func fund(address: String, sats: Int64) async throws -> String {
        struct Response: Decodable { let txid: String }
        let body = try JSONSerialization.data(withJSONObject: ["address": address, "sats": sats, "confirm": true])
        let response: Response = try await request("regtest/fund", method: "POST", body: body)
        return response.txid
    }

    func mine(blocks: Int) async throws -> [String] {
        let body = try JSONSerialization.data(withJSONObject: ["blocks": blocks])
        return try await request("regtest/mine", method: "POST", body: body)
    }

    func mempool() async throws -> [String] {
        try await request("regtest/mempool")
    }

    func transaction(_ txid: String) async throws -> Transaction {
        try await request("tx/\(txid)")
    }

    func utxos(address: String) async throws -> [BitcoinEsploraUtxo] {
        try await request("address/\(address)/utxo")
    }

    private func request<T: Decodable>(_ path: String, method: String = "GET", body: Data? = nil) async throws -> T {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data = try await URLSessionUniversalWalletHTTPTransport().perform(request)
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// JSON-RPC helpers for the local validator plus a balance source standing in for the Solana
/// indexer, which only serves public clusters. Transfers still use the app's own RPC client.
private final class LocalSolanaValidator: SolanaBalanceSyncing {
    let rpcURL: URL

    init(rpcURL: URL) {
        self.rpcURL = rpcURL
    }

    func airdrop(to address: String, lamports: Int64) async throws {
        let signature: String = try await call("requestAirdrop", [address, lamports])
        try await waitUntilConfirmed(signature)
    }

    func balance(of address: String) async throws -> Int64 {
        struct Balance: Decodable { let value: Int64 }
        let balance: Balance = try await call("getBalance", [address, ["commitment": "confirmed"]])
        return balance.value
    }

    func signatureCount(for address: String) async throws -> Int {
        struct Entry: Decodable { let signature: String }
        let entries: [Entry] = try await call("getSignaturesForAddress", [address, ["commitment": "confirmed"]])
        return entries.count
    }

    func waitUntilConfirmed(_ signature: String) async throws {
        struct Statuses: Decodable {
            struct Status: Decodable {
                let confirmationStatus: String?
                let err: LocalChainAnyJSON?
            }

            let value: [Status?]
        }
        for _ in 0 ..< 120 {
            let statuses: Statuses = try await call(
                "getSignatureStatuses",
                [[signature], ["searchTransactionHistory": true]]
            )
            if let status = statuses.value.first ?? nil,
               ["confirmed", "finalized"].contains(status.confirmationStatus ?? "") {
                guard status.err == nil else {
                    throw LocalChainError.rpc("transaction \(signature) failed")
                }
                return
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw LocalChainError.timeout(signature)
    }

    func balances(
        wallet: String,
        network: UniversalWalletRegistry.SolanaNetwork,
        baseURL _: String?,
        includeTokenMetadata _: Bool
    ) async throws -> SolanaBalanceSyncResult {
        let lamports = try await balance(of: wallet)
        let native = UniversalWalletIndexedAssetBalance(
            accountId: network.id,
            ecosystem: .solana,
            chainId: network.chainId,
            assetId: network.nativeAsset.id,
            amount: String(lamports),
            decimals: network.nativeAsset.decimals,
            isNative: true,
            symbol: network.nativeAsset.symbol,
            name: network.name,
            syncedAtMillis: Int64(Date().timeIntervalSince1970 * 1000)
        )
        return SolanaBalanceSyncResult(
            wallet: wallet,
            networkId: network.id,
            chainId: network.chainId,
            syncedAtMillis: native.syncedAtMillis,
            nativeBalance: native,
            tokenBalances: [],
            balances: [native]
        )
    }

    private func call<T: Decodable>(_ method: String, _ params: [Any]) async throws -> T {
        var request = URLRequest(url: rpcURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0",
            "id": 1,
            "method": method,
            "params": params
        ])
        let data = try await URLSessionUniversalWalletHTTPTransport().perform(request)
        let envelope = try JSONDecoder().decode(LocalSolanaRpcEnvelope<T>.self, from: data)
        guard let result = envelope.result else {
            throw LocalChainError.rpc("\(method): \(envelope.error?.message ?? "no result")")
        }
        return result
    }
}

private struct LocalSolanaRpcEnvelope<Result: Decodable>: Decodable {
    struct RpcError: Decodable {
        let message: String
    }

    let result: Result?
    let error: RpcError?
}

/// Accepts any JSON value; used only to tell a null `err` from a failure object.
private struct LocalChainAnyJSON: Decodable {
    init(from decoder: Decoder) throws {
        _ = try decoder.singleValueContainer()
    }
}
