import Foundation
import RobinHood
import SSFChainConnection
import SSFChainRegistry
import SSFCrypto
import SSFExtrinsicKit
import SSFModels
import SSFNetwork
import SSFRuntimeCodingService
import SSFSigner
import SSFUtils

final class SubstrateTransferAssembly {
    func createSubstrateService(
        wallet: MetaAccountModel,
        chain: ChainModel,
        secretKeyData: Data
    ) async throws -> SubstrateTransferService {
        guard let accountResponse = wallet.fetch(for: chain.accountRequest()) else {
            throw TransferServiceError.accountNotExists
        }

        let chainRegistry = ChainRegistryAssembly.createDefaultRegistry()
        let connection = try await chainRegistry.getSubstrateConnection(for: chain)

        let runtimeService = try await chainRegistry.getRuntimeProvider(
            chainId: chain.chainId,
            usedRuntimePaths: [:],
            runtimeItem: nil
        )

        let extrinsicService = makeExtrinsicService(
            accountId: accountResponse.accountId,
            cryptoType: accountResponse.cryptoType,
            chain: chain,
            runtimeService: runtimeService,
            connection: connection,
            operationManager: OperationManagerFacade.sharedManager
        )

        let callFactory = SubstrateTransferCallFactoryDefault(runtimeService: runtimeService)
        let signer = SubstrateTransactionSigner(
            publicKeyData: accountResponse.publicKey,
            secretKeyData: secretKeyData,
            cryptoType: accountResponse.cryptoType
        )
        return SubstrateTransferServiceDefault(
            extrinsicService: extrinsicService,
            callFactory: callFactory,
            signer: signer
        )
    }

    /// Extrinsics are signed against the catalog id of `chain`. The node behind `connection` is
    /// only compared with it, so a node that serves another network cannot get a signature.
    func makeExtrinsicService(
        accountId: AccountId,
        cryptoType: CryptoType,
        chain: ChainModel,
        runtimeService: RuntimeCodingServiceProtocol,
        connection: JSONRPCEngine,
        operationManager: OperationManagerProtocol
    ) -> SSFExtrinsicKit.ExtrinsicServiceProtocol {
        SSFExtrinsicKit.ExtrinsicService(
            accountId: accountId,
            chainFormat: chain.chainFormat,
            cryptoType: cryptoType,
            runtimeRegistry: runtimeService,
            engine: connection,
            expectedGenesisHash: chain.chainId,
            operationManager: operationManager
        )
    }
}
