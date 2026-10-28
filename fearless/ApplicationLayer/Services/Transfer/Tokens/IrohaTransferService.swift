import Foundation
import SSFModels
import SSFExtrinsicKit
import SSFUtils
import BigInt
import TonSwift

protocol IrohaTransferSigning {
    func buildAndSignTransfer(_ request: IrohaTransferSigningRequest) async throws -> IrohaSignedTransfer
}

struct UnavailableIrohaTransferSigner: IrohaTransferSigning {
    func buildAndSignTransfer(_: IrohaTransferSigningRequest) async throws -> IrohaSignedTransfer {
        throw TransferServiceError.transferFailed(reason: "Iroha transfer signing codec is unavailable")
    }
}

enum IrohaWalletSmokeMetadataError: Error, Equatable {
    case invalidFieldSet
    case invalidEvidenceRole
    case invalidRouteGovernanceActionHash
    case invalidWalletPlatform
    case invalidWalletCommit
}

struct IrohaWalletSmokeTransactionMetadata: Equatable {
    static let evidenceRoleKey = "evidence_role"
    static let routeGovernanceActionHashKey = "route_governance_action_hash"
    static let walletPlatformKey = "wallet_platform"
    static let walletCommitKey = "wallet_commit"

    private static let expectedKeys: Set<String> = [
        evidenceRoleKey,
        routeGovernanceActionHashKey,
        walletPlatformKey,
        walletCommitKey
    ]
    private static let routeHashPrefix = "sha256:"

    private let snapshot: [String: String]

    static func validatedSnapshot(
        of untrustedMetadata: [String: String]
    ) throws -> IrohaWalletSmokeTransactionMetadata {
        guard untrustedMetadata.count == expectedKeys.count,
              Set(untrustedMetadata.keys) == expectedKeys
        else {
            throw IrohaWalletSmokeMetadataError.invalidFieldSet
        }

        guard untrustedMetadata[evidenceRoleKey] == "wallet-smoke" else {
            throw IrohaWalletSmokeMetadataError.invalidEvidenceRole
        }
        guard untrustedMetadata[walletPlatformKey] == "ios" else {
            throw IrohaWalletSmokeMetadataError.invalidWalletPlatform
        }

        guard let routeHash = untrustedMetadata[routeGovernanceActionHashKey],
              routeHash.hasPrefix(routeHashPrefix),
              routeHash.utf8.count == routeHashPrefix.utf8.count + 64,
              isLowercaseHex(routeHash.utf8.dropFirst(routeHashPrefix.utf8.count)),
              routeHash != routeHashPrefix + String(repeating: "0", count: 64)
        else {
            throw IrohaWalletSmokeMetadataError.invalidRouteGovernanceActionHash
        }

        guard let walletCommit = untrustedMetadata[walletCommitKey],
              walletCommit.utf8.count == 40,
              isLowercaseHex(walletCommit.utf8),
              walletCommit != String(repeating: "0", count: 40)
        else {
            throw IrohaWalletSmokeMetadataError.invalidWalletCommit
        }

        // Copy every String into a fresh dictionary before crossing the async signer
        // boundary. Later copy-on-write mutation of the operator input cannot alter it.
        return IrohaWalletSmokeTransactionMetadata(
            validatedSnapshot: Dictionary(uniqueKeysWithValues: untrustedMetadata.map { ($0.key, $0.value) })
        )
    }

    var values: [String: String] {
        snapshot
    }

    private init(validatedSnapshot: [String: String]) {
        snapshot = validatedSnapshot
    }

    private static func isLowercaseHex<C: Collection>(_ bytes: C) -> Bool where C.Element == UInt8 {
        !bytes.isEmpty && bytes.allSatisfy { byte in
            (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte)
                || (UInt8(ascii: "a") ... UInt8(ascii: "f")).contains(byte)
        }
    }
}

enum IrohaTransactionMetadata: Equatable {
    case none
    case walletSmoke(IrohaWalletSmokeTransactionMetadata)

    var values: [String: String] {
        switch self {
        case .none:
            return [:]
        case let .walletSmoke(metadata):
            return metadata.values
        }
    }
}

struct IrohaTransferSigningRequest: Equatable {
    let amount: String
    let assetDefinitionId: String
    let authority: String
    let chainId: String
    let derivationPath: String
    let destinationAccountId: String
    let metadata: IrohaTransactionMetadata
    let mnemonicOrSeed: String
    let network: String
    let signingPublicKeyHex: String
    let sourceAccountId: String
    let sourceAssetId: String
}

struct IrohaSignedTransfer: Equatable {
    let signedTransaction: Data
    let transactionHashHex: String?
}

final class IrohaTransferService: TransferServiceProtocol {
    private let wallet: MetaAccountModel
    private let chain: ChainModel
    private let toriiClient: IrohaToriiClientProtocol
    private let signer: IrohaTransferSigning
    private let mnemonicProvider: UniversalWalletMnemonicProviding
    private var feeTask: Task<Void, Never>?

    init(
        wallet: MetaAccountModel,
        chain: ChainModel,
        toriiClient: IrohaToriiClientProtocol = IrohaToriiClient(),
        signer: IrohaTransferSigning = UnavailableIrohaTransferSigner(),
        mnemonicProvider: UniversalWalletMnemonicProviding = KeychainUniversalWalletMnemonicProvider()
    ) {
        self.wallet = wallet
        self.chain = chain
        self.toriiClient = toriiClient
        self.signer = signer
        self.mnemonicProvider = mnemonicProvider
    }

    func estimateFee(for transfer: Transfer) async throws -> BigUInt {
        _ = try resolveContext(
            for: transfer,
            failure: TransferServiceError.cannotEstimateFee(reason:)
        )

        return .zero
    }

    func submit(transfer: Transfer) async throws -> String {
        try await submitValidated(transfer: transfer, metadata: .none)
    }

    /// Operator evidence hook only. This does not install a signer, enable Nexus,
    /// or make the standard `TransferServiceProtocol` route metadata-capable.
    func submitNexusWalletSmokeEvidence(
        transfer: Transfer,
        untrustedMetadata: [String: String]
    ) async throws -> String {
        let metadata = try IrohaWalletSmokeTransactionMetadata.validatedSnapshot(
            of: untrustedMetadata
        )
        guard chain.chainId == UniversalWalletRegistry.nexus.chainId else {
            throw TransferServiceError.transferFailed(
                reason: "Iroha wallet-smoke evidence requires the exact canonical Nexus chain identity"
            )
        }
        let evidenceToriiBaseURL = try Self.toriiBaseURL(
            for: chain,
            network: UniversalWalletRegistry.nexus,
            failure: TransferServiceError.transferFailed(reason:)
        )
        guard evidenceToriiBaseURL == UniversalWalletRegistry.nexus.toriiBaseURL?.absoluteString else {
            throw TransferServiceError.transferFailed(
                reason: "Iroha wallet-smoke evidence requires the canonical Nexus Torii endpoint"
            )
        }

        return try await submitValidated(
            transfer: transfer,
            metadata: .walletSmoke(metadata)
        )
    }

    private func submitValidated(
        transfer: Transfer,
        metadata: IrohaTransactionMetadata
    ) async throws -> String {
        let context = try resolveContext(
            for: transfer,
            metadata: metadata,
            failure: TransferServiceError.transferFailed(reason:)
        )

        if case .walletSmoke = metadata {
            guard context.signingRequest.network == "nexus" else {
                throw TransferServiceError.transferFailed(
                    reason: "Iroha wallet-smoke evidence is restricted to Nexus"
                )
            }
            guard context.toriiBaseURL == UniversalWalletRegistry.nexus.toriiBaseURL?.absoluteString else {
                throw TransferServiceError.transferFailed(
                    reason: "Iroha wallet-smoke evidence requires the canonical Nexus Torii endpoint"
                )
            }
        }

        let signedTransfer = try await signer.buildAndSignTransfer(context.signingRequest)

        guard !signedTransfer.signedTransaction.isEmpty else {
            throw TransferServiceError.transferFailed(reason: "Iroha transfer signer returned an empty transaction")
        }

        let receipt = try await toriiClient.submitTransaction(
            noritoBytes: signedTransfer.signedTransaction,
            baseURL: context.toriiBaseURL
        )

        return signedTransfer.transactionHashHex
            ?? receipt.payload.signedTransactionHash
            ?? receipt.payload.txHash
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
        for transfer: Transfer,
        metadata: IrohaTransactionMetadata = .none,
        failure: (String) -> TransferServiceError
    ) throws -> IrohaTransferContext {
        let network = try Self.irohaNetwork(
            for: chain,
            failure: failure
        )
        let toriiBaseURL = try Self.toriiBaseURL(
            for: chain,
            network: network,
            failure: failure
        )

        guard let sourceAddress = UniversalWalletAccountAddressResolver.address(for: chain, wallet: wallet) else {
            throw failure("Iroha account address is unavailable for \(chain.chainId)")
        }

        let sourceDetails: IrohaAddressDetails
        do {
            sourceDetails = try IrohaAddressCodec.parse(
                sourceAddress,
                expectedDiscriminant: network.chainDiscriminant
            )
        } catch {
            throw failure("Iroha source address is invalid")
        }

        let destinationAddress: String
        do {
            destinationAddress = try IrohaAddressCodec.parse(
                transfer.receiver,
                expectedDiscriminant: network.chainDiscriminant
            ).i105
        } catch {
            throw failure("Iroha recipient address is invalid")
        }

        guard let mnemonic = try mnemonicProvider.mnemonic(for: wallet, chain: chain) else {
            throw failure("Iroha mnemonic root material is unavailable")
        }

        let derivedAddress: String
        do {
            derivedAddress = try IrohaKeyDerivation.deriveAddress(
                mnemonic: mnemonic,
                chainDiscriminant: network.chainDiscriminant
            ).i105
        } catch {
            throw failure("Iroha mnemonic root material is invalid")
        }

        guard derivedAddress == sourceDetails.i105 else {
            throw failure("Iroha mnemonic does not match selected wallet")
        }

        let assetDefinitionId = try Self.normalizeAssetDefinitionId(
            transfer.chainAsset.asset.id,
            failure: failure
        )
        let amount = try Self.normalizeAmount(
            rawAmount: transfer.amount,
            precision: Int(transfer.chainAsset.asset.precision),
            failure: failure
        )

        return IrohaTransferContext(
            toriiBaseURL: toriiBaseURL,
            signingRequest: IrohaTransferSigningRequest(
                amount: amount,
                assetDefinitionId: assetDefinitionId,
                authority: sourceDetails.i105,
                chainId: network.chainId,
                derivationPath: UniversalWalletDerivationPaths.irohaDefault,
                destinationAccountId: destinationAddress,
                metadata: metadata,
                mnemonicOrSeed: mnemonic,
                network: Self.networkKey(for: network),
                signingPublicKeyHex: sourceDetails.publicKeyHex,
                sourceAccountId: sourceDetails.i105,
                sourceAssetId: "\(assetDefinitionId)#\(sourceDetails.i105)"
            )
        )
    }

    private static func irohaNetwork(
        for chain: ChainModel,
        failure: (String) -> TransferServiceError
    ) throws -> UniversalWalletRegistry.IrohaNetwork {
        switch chain.chainId.lowercased() {
        case UniversalWalletRegistry.taira.chainId, UniversalWalletRegistry.taira.id:
            return UniversalWalletRegistry.taira
        case UniversalWalletRegistry.nexus.chainId, UniversalWalletRegistry.nexus.id:
            return UniversalWalletRegistry.nexus
        default:
            throw failure("Unsupported Iroha chain: \(chain.chainId)")
        }
    }

    private static func toriiBaseURL(
        for chain: ChainModel,
        network: UniversalWalletRegistry.IrohaNetwork,
        failure: (String) -> TransferServiceError
    ) throws -> String {
        if network == UniversalWalletRegistry.taira,
           let url = network.toriiBaseURL?.absoluteString.nonEmpty {
            return url
        }

        if let url = chain.externalApi?.history?.url.absoluteString.nonEmpty {
            return url
        }

        guard let url = network.toriiBaseURL?.absoluteString.nonEmpty else {
            throw failure("Iroha Torii endpoint is not configured for \(chain.chainId)")
        }

        return url
    }

    private static func normalizeAmount(
        rawAmount: BigUInt,
        precision: Int,
        failure: (String) -> TransferServiceError
    ) throws -> String {
        guard rawAmount > .zero else {
            throw failure("Iroha transfer amount must be positive")
        }

        guard precision >= 0, precision <= 28 else {
            throw failure("Iroha asset precision is unsupported")
        }

        let raw = rawAmount.description
        guard precision > 0 else {
            return raw
        }

        let padded = raw.count <= precision
            ? String(repeating: "0", count: precision - raw.count + 1) + raw
            : raw
        let splitIndex = padded.index(padded.endIndex, offsetBy: -precision)
        let whole = String(padded[..<splitIndex])
        var fraction = String(padded[splitIndex...])
        while fraction.last == "0" {
            fraction.removeLast()
        }

        return fraction.isEmpty ? whole : "\(whole).\(fraction)"
    }

    private static func normalizeAssetDefinitionId(
        _ assetDefinitionId: String,
        failure: (String) -> TransferServiceError
    ) throws -> String {
        let pattern = #"^[^\s%/?:#]+#[^\s%/?:#]+$"#
        guard assetDefinitionId.range(of: pattern, options: .regularExpression) != nil else {
            throw failure("Iroha asset definition id is invalid")
        }

        return assetDefinitionId
    }

    private static func networkKey(for network: UniversalWalletRegistry.IrohaNetwork) -> String {
        if network == UniversalWalletRegistry.taira {
            return "taira"
        }

        if network == UniversalWalletRegistry.nexus {
            return "nexus"
        }

        return network.id
    }
}

private struct IrohaTransferContext {
    let toriiBaseURL: String
    let signingRequest: IrohaTransferSigningRequest
}
