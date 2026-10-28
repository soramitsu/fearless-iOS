import UIKit
import SoraKeystore
import RobinHood
import IrohaCrypto
import SSFUtils
import SSFModels

enum ExportSeedInteractorError: Error {
    case missingSeed
    case missingAccount
}

final class ExportSeedInteractor {
    weak var presenter: ExportSeedInteractorOutputProtocol!

    private let keystore: KeystoreProtocol
    private let accountRepository: AnyDataProviderRepository<MetaAccountModel>
    private let chainRepository: AnyDataProviderRepository<ChainModel>
    private let operationManager: OperationManagerProtocol
    private let eventCenter: EventCenterProtocol

    init(
        keystore: KeystoreProtocol,
        accountRepository: AnyDataProviderRepository<MetaAccountModel>,
        operationManager: OperationManagerProtocol,
        chainRepository: AnyDataProviderRepository<ChainModel>,
        eventCenter: EventCenterProtocol
    ) {
        self.keystore = keystore
        self.accountRepository = accountRepository
        self.operationManager = operationManager
        self.chainRepository = chainRepository
        self.eventCenter = eventCenter
    }
}

extension ExportSeedInteractor: ExportSeedInteractorInputProtocol {
    func didBackupSeed(wallet: MetaAccountModel) {
        let backupedWallet = wallet.replacingIsBackuped(true)

        let saveOperation = accountRepository.saveOperation {
            [backupedWallet]
        } _: {
            []
        }

        saveOperation.completionBlock = { [weak self, weak saveOperation] in
            let result = saveOperation?.result
            DispatchQueue.main.async {
                do {
                    guard let result else { throw BaseOperationError.parentOperationCancelled }
                    try result.get()
                    self?.eventCenter.notify(with: MetaAccountModelChangedEvent(account: backupedWallet))
                } catch {
                    self?.presenter.didReceive(error: error)
                }
            }
        }

        operationManager.enqueue(operations: [saveOperation], in: .transient)
    }

    func fetchExportDataForWallet(_ wallet: MetaAccountModel, accounts: [ChainAccountInfo]) {
        do {
            guard !accounts.isEmpty, accounts.allSatisfy({ $0.matchesWallet(wallet) }) else {
                throw ExportSeedInteractorError.missingAccount
            }
            let seeds = try accounts.map { chainAccount in
                try readSeed(
                    metaId: wallet.metaId,
                    accountId: chainAccount.account.isChainAccount ? chainAccount.account.accountId : nil,
                    cryptoType: chainAccount.account.cryptoType,
                    chain: chainAccount.chain
                )
            }
            DispatchQueue.main.async { [weak self] in self?.presenter.didReceive(exportData: seeds) }
        } catch {
            DispatchQueue.main.async { [weak self] in self?.presenter.didReceive(error: error) }
        }
    }

    private func readSeed(
        metaId: String, accountId: AccountId?, cryptoType: CryptoType, chain: ChainModel
    ) throws -> ExportSeedData {
        let seedTag = chain.isEthereumBased
            ? KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaId, accountId: accountId)
            : KeystoreTagV2.substrateSeedTagForMetaId(metaId, accountId: accountId)
        var seed = try keystore.loadIfKeyExists(seedTag)
        if seed == nil, cryptoType.supportsSeedFromSecretKey {
            let keyTag = chain.isEthereumBased
                ? KeystoreTagV2.ethereumSecretKeyTagForMetaId(metaId, accountId: accountId)
                : KeystoreTagV2.substrateSecretKeyTagForMetaId(metaId, accountId: accountId)
            seed = try keystore.fetchKey(for: keyTag)
        }
        guard let seed else { throw ExportSeedInteractorError.missingSeed }
        let derivationPath = try chain.isEthereumBased ? nil : keystore.fetchDeriviationForAddress(
            KeystoreTagV2.substrateDerivationTagForMetaId(metaId, accountId: accountId)
        )
        return ExportSeedData(seed: seed, derivationPath: derivationPath, chain: chain, cryptoType: cryptoType)
    }

    func fetchExportDataForAddress(_ address: String, chain: ChainModel, wallet: MetaAccountModel) {
        fetchChainAccountFor(
            meta: wallet,
            chain: chain,
            address: address
        ) { [weak self] result in
            switch result {
            case let .success(chainRespone):
                guard let response = chainRespone else {
                    self?.presenter.didReceive(error: ExportSeedInteractorError.missingAccount)
                    return
                }
                self?.fetchExportData(
                    metaId: wallet.metaId,
                    accountId: response.isChainAccount ? response.accountId : nil,
                    cryptoType: response.cryptoType,
                    chain: chain
                )
            case .failure:
                self?.presenter.didReceive(error: ExportSeedInteractorError.missingAccount)
            }
        }
    }

    private func fetchExportData(
        metaId: String,
        accountId: AccountId?,
        cryptoType: CryptoType,
        chain: ChainModel
    ) {
        let exportOperation: BaseOperation<ExportSeedData> = ClosureOperation { [weak self] in
            guard let self else { throw ExportSeedInteractorError.missingSeed }
            return try self.readSeed(metaId: metaId, accountId: accountId, cryptoType: cryptoType, chain: chain)
        }

        exportOperation.completionBlock = { [weak self] in
            DispatchQueue.main.async {
                do {
                    let model = try exportOperation
                        .extractResultData(throwing: BaseOperationError.parentOperationCancelled)

                    self?.presenter.didReceive(exportData: [model])
                } catch {
                    self?.presenter.didReceive(error: error)
                }
            }
        }

        operationManager.enqueue(operations: [exportOperation], in: .transient)
    }
}

extension ExportSeedInteractor: AccountFetching {}
