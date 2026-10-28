import Foundation
import SSFModels
import SSFExtrinsicKit
import SSFUtils
import BigInt
import TonSwift

final class SolanaTransferService: TransferServiceProtocol {
    private let wallet: MetaAccountModel
    private let chain: ChainModel
    private let rpcClient: SolanaRpcClientProtocol
    private let sendService: SolanaSendService
    private let balanceSync: SolanaBalanceSyncing
    private let mnemonicProvider: UniversalWalletMnemonicProviding
    private var feeTask: Task<Void, Never>?

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        rpcClient: SolanaRpcClientProtocol? = nil,
        balanceSync: SolanaBalanceSyncing = SolanaBalanceSync(client: SolanaIndexerClient()),
        mnemonicProvider: UniversalWalletMnemonicProviding = KeychainUniversalWalletMnemonicProvider()
    ) throws {
        self.wallet = wallet
        self.chain = chain
        if let rpcClient {
            self.rpcClient = rpcClient
        } else {
            self.rpcClient = try SolanaRpcClient()
        }
        self.balanceSync = balanceSync
        self.mnemonicProvider = mnemonicProvider
        let network = try Self.solanaNetwork(for: chain)
        sendService = SolanaSendService(
            rpcClient: self.rpcClient,
            balanceProvider: SolanaTransferBalanceProvider(
                balanceSync: balanceSync,
                network: network,
                baseURL: chain.externalApi?.history?.url.absoluteString
            )
        )
    }

    func estimateFee(for transfer: Transfer) async throws -> BigUInt {
        let context = try resolveContext(
            for: transfer,
            failure: TransferServiceError.cannotEstimateFee(reason:)
        )
        if isNativeSolAsset(transfer.chainAsset.asset, network: context.network) {
            return try await estimateNativeFee(for: transfer, context: context)
        }

        return try await estimateTokenFee(for: transfer, context: context)
    }

    private func estimateNativeFee(
        for transfer: Transfer,
        context: SolanaTransferContext
    ) async throws -> BigUInt {
        let lamports = try resolveLamports(
            transfer.amount,
            failure: TransferServiceError.cannotEstimateFee(reason:)
        )

        let blockhash = try await rpcClient.latestBlockhash(
            commitment: .confirmed,
            rpcURL: context.rpcURL
        )
        let unsigned = try SolanaTransferTransactionBuilder.buildNativeTransfer(
            senderAddress: context.sourceAddress,
            recipientAddress: transfer.receiver,
            lamports: lamports,
            recentBlockhash: blockhash.value.blockhash
        )
        let fee = try await rpcClient.feeForMessage(
            unsigned.messageBase64,
            commitment: .confirmed,
            rpcURL: context.rpcURL
        ).value

        guard let fee else {
            throw TransferServiceError.cannotEstimateFee(reason: "Solana transfer fee is unavailable")
        }

        return BigUInt(UInt64(fee))
    }

    private func estimateTokenFee(
        for transfer: Transfer,
        context: SolanaTransferContext
    ) async throws -> BigUInt {
        let token = try await resolveTokenTransferContext(
            for: transfer,
            context: context,
            failure: TransferServiceError.cannotEstimateFee(reason:)
        )
        let destinationTokenAccount = try SolanaTransferTransactionBuilder.deriveAssociatedTokenAccountAddress(
            walletAddress: transfer.receiver,
            mintAddress: token.mintAddress,
            tokenProgram: .splToken
        )
        let destinationTokenAccountExists = try await rpcClient.accountExists(
            address: destinationTokenAccount,
            commitment: .confirmed,
            rpcURL: context.rpcURL
        )
        let blockhash = try await rpcClient.latestBlockhash(
            commitment: .confirmed,
            rpcURL: context.rpcURL
        )
        let unsigned = try SolanaTransferTransactionBuilder.buildTokenSendChecked(
            ownerAddress: context.sourceAddress,
            sourceTokenAccount: token.sourceTokenAccount,
            destinationTokenAccount: destinationTokenAccountExists ? destinationTokenAccount : nil,
            mintAddress: token.mintAddress,
            rawAmount: token.rawAmount,
            decimals: token.decimals,
            recentBlockhash: blockhash.value.blockhash,
            tokenProgram: .splToken,
            destinationWalletAddress: destinationTokenAccountExists ? nil : transfer.receiver
        )
        let fee = try await rpcClient.feeForMessage(
            unsigned.messageBase64,
            commitment: .confirmed,
            rpcURL: context.rpcURL
        ).value

        guard let fee else {
            throw TransferServiceError.cannotEstimateFee(reason: "Solana token transfer fee is unavailable")
        }

        return BigUInt(UInt64(fee))
    }

    func submit(transfer: Transfer) async throws -> String {
        let context = try resolveContext(
            for: transfer,
            failure: TransferServiceError.transferFailed(reason:)
        )

        guard let mnemonic = try mnemonicProvider.mnemonic(for: wallet, chain: chain) else {
            throw TransferServiceError.transferFailed(reason: "Solana mnemonic root material is unavailable")
        }

        let derivedAddress: String
        do {
            derivedAddress = try SolanaKeyDerivation.deriveAccount(mnemonic: mnemonic).address
        } catch {
            throw TransferServiceError.transferFailed(reason: "Solana mnemonic root material is invalid")
        }

        guard derivedAddress == context.sourceAddress else {
            throw TransferServiceError.transferFailed(reason: "Solana mnemonic does not match selected wallet")
        }

        if isNativeSolAsset(transfer.chainAsset.asset, network: context.network) {
            return try await submitNative(transfer: transfer, context: context, mnemonic: mnemonic)
        }

        return try await submitToken(transfer: transfer, context: context, mnemonic: mnemonic)
    }

    private func submitNative(
        transfer: Transfer,
        context: SolanaTransferContext,
        mnemonic: String
    ) async throws -> String {
        let lamports = try resolveLamports(
            transfer.amount,
            failure: TransferServiceError.transferFailed(reason:)
        )
        let result = try await sendService.send(
            SolanaSendRequest(
                mnemonic: mnemonic,
                recipientAddress: transfer.receiver,
                lamports: lamports,
                rpcURL: context.rpcURL
            )
        )

        return result.signature
    }

    private func submitToken(
        transfer: Transfer,
        context: SolanaTransferContext,
        mnemonic: String
    ) async throws -> String {
        let token = try await resolveTokenTransferContext(
            for: transfer,
            context: context,
            failure: TransferServiceError.transferFailed(reason:)
        )
        let result = try await sendService.sendTokenTransfer(
            SolanaTokenSendRequest(
                mnemonic: mnemonic,
                sourceTokenAccount: token.sourceTokenAccount,
                mintAddress: token.mintAddress,
                rawAmount: token.rawAmount,
                decimals: token.decimals,
                rpcURL: context.rpcURL,
                tokenProgram: .splToken,
                destinationWalletAddress: transfer.receiver
            )
        )

        return result.signature
    }

    func subscribeForFee(transfer: Transfer, listener: TransferFeeEstimationListener) {
        feeTask?.cancel()
        feeTask = Task { [weak self, weak listener] in
            guard let self else {
                return
            }

            do {
                let fee = try await self.estimateFee(for: transfer)
                guard !Task.isCancelled else {
                    return
                }

                listener?.didReceiveFee(fee: fee)
            } catch {
                guard !Task.isCancelled else {
                    return
                }

                listener?.didReceiveFeeError(feeError: error)
            }
        }
    }

    func unsubscribe() {
        feeTask?.cancel()
        feeTask = nil
    }

    private func resolveContext(
        for _: Transfer,
        failure: (String) -> TransferServiceError
    ) throws -> SolanaTransferContext {
        let network = try Self.solanaNetwork(for: chain)

        guard let sourceAddress = UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet) else {
            throw failure("Solana account address is unavailable for \(chain.chainId)")
        }

        let normalizedSourceAddress: String
        do {
            normalizedSourceAddress = try SolanaRpcRoutes.normalizePublicKey(sourceAddress)
        } catch {
            throw failure("Solana source address is invalid")
        }

        return SolanaTransferContext(
            sourceAddress: normalizedSourceAddress,
            network: network,
            indexerBaseURL: chain.externalApi?.history?.url.absoluteString,
            rpcURL: rpcURL(for: network)
        )
    }

    private static func solanaNetwork(for chain: ChainModel) throws -> UniversalWalletRegistry.SolanaNetwork {
        switch chain.chainId.lowercased() {
        case UniversalWalletRegistry.solanaMainnet.chainId, UniversalWalletRegistry.solanaMainnet.id:
            return UniversalWalletRegistry.solanaMainnet
        case UniversalWalletRegistry.solanaDevnet.chainId, UniversalWalletRegistry.solanaDevnet.id:
            return UniversalWalletRegistry.solanaDevnet
        default:
            throw TransferServiceError.transferFailed(reason: "Unsupported Solana chain: \(chain.chainId)")
        }
    }

    private func isNativeSolAsset(
        _ asset: AssetModel,
        network: UniversalWalletRegistry.SolanaNetwork
    ) -> Bool {
        asset.isNative &&
            asset.id.uppercased() == network.nativeAsset.id &&
            asset.symbol.uppercased() == network.nativeAsset.symbol &&
            asset.precision == UInt16(network.nativeAsset.decimals)
    }

    private func resolveLamports(
        _ amount: BigUInt,
        failure: (String) -> TransferServiceError
    ) throws -> Int64 {
        guard amount > .zero else {
            throw failure("Solana transfer amount must be positive")
        }

        guard
            amount <= BigUInt(UInt64(Int64.max)),
            let lamports = Int64(amount.description)
        else {
            throw failure("Solana transfer amount is too large")
        }

        return lamports
    }

    private func resolveRawAmount(
        _ amount: BigUInt,
        unitName: String,
        failure: (String) -> TransferServiceError
    ) throws -> Int64 {
        guard amount > .zero else {
            throw failure("Solana \(unitName) amount must be positive")
        }

        guard
            amount <= BigUInt(UInt64(Int64.max)),
            let rawAmount = Int64(amount.description)
        else {
            throw failure("Solana \(unitName) amount is too large")
        }

        return rawAmount
    }

    private func resolveTokenTransferContext(
        for transfer: Transfer,
        context: SolanaTransferContext,
        failure: (String) -> TransferServiceError
    ) async throws -> SolanaTokenTransferContext {
        let rawAmount = try resolveRawAmount(
            transfer.amount,
            unitName: "token raw",
            failure: failure
        )
        let balances = try await balanceSync.balances(
            wallet: context.sourceAddress,
            network: context.network,
            baseURL: context.indexerBaseURL,
            includeTokenMetadata: false
        )
        guard let balance = balances.tokenBalances.first(where: { matchesTokenBalance($0, asset: transfer.chainAsset.asset) }) else {
            throw failure("Solana token balance is unavailable for \(transfer.chainAsset.asset.symbol)")
        }

        guard balance.tokenProgram == Self.splTokenProgramName else {
            throw failure("Solana token transfers currently support only SPL Token assets")
        }

        guard let sourceTokenAccount = balance.tokenAccountId?.nonEmpty else {
            throw failure("Solana token source account is unavailable for \(transfer.chainAsset.asset.symbol)")
        }

        guard let mintAddress = balance.contractAddress?.nonEmpty ?? balance.assetId.nonEmpty else {
            throw failure("Solana token mint is unavailable for \(transfer.chainAsset.asset.symbol)")
        }

        return SolanaTokenTransferContext(
            sourceTokenAccount: sourceTokenAccount,
            mintAddress: mintAddress,
            decimals: balance.decimals,
            rawAmount: rawAmount
        )
    }

    private func matchesTokenBalance(
        _ balance: UniversalWalletIndexedAssetBalance,
        asset: AssetModel
    ) -> Bool {
        guard !balance.isNative, balance.decimals == Int(asset.precision) else {
            return false
        }

        let identifiers = [asset.id, asset.currencyId].compactMap { $0?.nonEmpty }
        return identifiers.contains { $0 == balance.assetId || $0 == balance.contractAddress }
    }

    private func rpcURL(for network: UniversalWalletRegistry.SolanaNetwork) -> String {
        if let selectedNode = chain.selectedNode?.url.absoluteString {
            return selectedNode
        }

        return chain.nodes
            .sorted { $0.url.absoluteString < $1.url.absoluteString }
            .first?
            .url
            .absoluteString ?? network.rpcURL.absoluteString
    }

    private static let splTokenProgramName = "spl-token"
}

private struct SolanaTransferContext {
    let sourceAddress: String
    let network: UniversalWalletRegistry.SolanaNetwork
    let indexerBaseURL: String?
    let rpcURL: String
}

private struct SolanaTokenTransferContext {
    let sourceTokenAccount: String
    let mintAddress: String
    let decimals: Int
    let rawAmount: Int64
}

private final class SolanaTransferBalanceProvider: SolanaSendBalanceProvider {
    private let balanceSync: SolanaBalanceSyncing
    private let network: UniversalWalletRegistry.SolanaNetwork
    private let baseURL: String?

    init(
        balanceSync: SolanaBalanceSyncing,
        network: UniversalWalletRegistry.SolanaNetwork,
        baseURL: String?
    ) {
        self.balanceSync = balanceSync
        self.network = network
        self.baseURL = baseURL
    }

    func balances(wallet: String) async throws -> SolanaBalanceSyncResult {
        try await balanceSync.balances(
            wallet: wallet,
            network: network,
            baseURL: baseURL,
            includeTokenMetadata: false
        )
    }
}
