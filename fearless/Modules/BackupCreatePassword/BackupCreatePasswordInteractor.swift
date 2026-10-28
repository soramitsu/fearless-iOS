import UIKit
import SSFCloudStorage
import RobinHood
import SoraKeystore
import IrohaCrypto
import SSFModels

protocol BackupCreatePasswordInteractorOutput: AnyObject {
    func didReceive(error: Error)
    func didComplete()
}

enum BackupCreatePasswordError: Error {
    case incompleteBackupMaterial
    case unavailableCloudStorage
    case cloudBackupReadbackMismatch
}

final class BackupCreatePasswordInteractor: BaseAccountConfirmInteractor {
    var cloudStorage: CloudStorageServiceProtocol?

    // MARK: - Private properties

    private weak var output: BackupCreatePasswordInteractorOutput?
    private let secretManager: SecretStoreManagerProtocol
    private let keystore: KeystoreProtocol
    private let exportJsonWrapper: KeystoreExportWrapperProtocol

    private let settings: SelectedWalletSettings
    private let eventCenter: EventCenterProtocol
    private var currentOperation: Operation?
    private let createPasswordFlow: BackupCreatePasswordFlow

    private var password: String?

    init(
        createPasswordFlow: BackupCreatePasswordFlow,
        accountOperationFactory: MetaAccountOperationFactoryProtocol,
        accountRepository: AnyDataProviderRepository<MetaAccountModel>,
        settings: SelectedWalletSettings,
        operationManager: OperationManagerProtocol,
        eventCenter: EventCenterProtocol,
        secretManager: SecretStoreManagerProtocol,
        keystore: KeystoreProtocol,
        exportJsonWrapper: KeystoreExportWrapperProtocol
    ) {
        self.settings = settings
        self.eventCenter = eventCenter
        self.createPasswordFlow = createPasswordFlow
        self.secretManager = secretManager
        self.keystore = keystore
        self.exportJsonWrapper = exportJsonWrapper

        var flow: AccountConfirmFlow?
        if let mnemonicRequest = createPasswordFlow.mnemonicRequest {
            flow = .wallet(mnemonicRequest)
        }

        super.init(
            flow: flow,
            accountOperationFactory: accountOperationFactory,
            accountRepository: accountRepository,
            operationManager: operationManager
        )
    }

    override func createAccountUsingOperation(_ importOperation: BaseOperation<MetaAccountModel>) {
        guard currentOperation == nil else {
            return
        }

        let saveOperation: ClosureOperation<MetaAccountModel> = ClosureOperation {
            try importOperation
                .extractResultData(throwing: BaseOperationError.parentOperationCancelled)
        }

        saveOperation.completionBlock = { [weak self, weak saveOperation] in
            let result = saveOperation?.result
            DispatchQueue.main.async {
                self?.currentOperation = nil
                self?.handleCreateAccountOperation(result: result)
            }
        }

        saveOperation.addDependency(importOperation)
        currentOperation = saveOperation

        operationManager.enqueue(
            operations: [importOperation, saveOperation],
            in: .transient
        )
    }

    // MARK: - Private methods

    /// create new wallet with google backup flow
    private func handleCreateAccountOperation(result: Result<MetaAccountModel, Error>?) {
        switch result {
        case let .success(wallet):
            settings.save(value: wallet, runningCompletionIn: .main) { result in
                switch result {
                case let .success(savedWallet):
                    self.eventCenter.notify(with: SelectedAccountChanged(account: savedWallet))
                    switch self.flow {
                    case let .wallet(request):
                        self.saveBackupAccount(wallet: savedWallet, requestType: .mnemonic(request))
                    default:
                        break
                    }
                case let .failure(error):
                    self.output?.didReceive(error: error)
                }
            }

        case let .failure(error):
            output?.didReceive(error: error)

        case .none:
            let error = BaseOperationError.parentOperationCancelled
            output?.didReceive(error: error)
        }
    }

    private func saveBackupAccount(wallet: MetaAccountModel, requestType: BackupCreatePasswordFlow.RequestType) {
        guard let password = password else {
            output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
            return
        }

        do {
            let account = try BackupCreateMaterialFactory.makeAccount(wallet: wallet, requestType: requestType)
            saveBackupAccountToCloudStorage(account: account, password: password, wallet: wallet)
        } catch {
            output?.didReceive(error: error)
        }
    }

    private func saveBackupAccountToCloudStorage(
        account: OpenBackupAccount,
        password: String,
        wallet: MetaAccountModel
    ) {
        guard let cloudStorage = cloudStorage else {
            output?.didReceive(error: BackupCreatePasswordError.unavailableCloudStorage)
            return
        }
        Task {
            do {
                let downloaded = try await cloudStorage.saveBackupAndImport(
                    account: account, password: password
                )
                guard BackupCreateMaterialFactory.matchesReadback(downloaded, expected: account) else {
                    throw BackupCreatePasswordError.cloudBackupReadbackMismatch
                }
                didBackuped(wallet: wallet) { result in
                    DispatchQueue.main.async { [weak self] in
                        switch result {
                        case .success:
                            self?.output?.didComplete()
                        case let .failure(error):
                            self?.output?.didReceive(error: error)
                        }
                    }
                }
            } catch {
                await MainActor.run { self.output?.didReceive(error: error) }
            }
        }
    }

    private func didBackuped(wallet: MetaAccountModel, completion: @escaping (Result<Void, Error>) -> Void) {
        let updatedWallet = wallet.replacingIsBackuped(true)
        let saveOperation = accountRepository.saveOperation {
            [updatedWallet]
        } _: {
            []
        }
        saveOperation.completionBlock = { [weak saveOperation] in
            do {
                guard let saveOperation = saveOperation else {
                    throw BaseOperationError.parentOperationCancelled
                }
                _ = try saveOperation.extractNoCancellableResultData()
                completion(.success(()))
            } catch {
                completion(.failure(error))
            }
        }
        operationManager.enqueue(operations: [saveOperation], in: .transient)
    }

    private func saveMnemonic(
        wallet: MetaAccountModel,
        substrate: ChainAccountInfo,
        ethereum: ChainAccountInfo
    ) {
        do {
            let request = try BackupCreateMnemonicReader.request(
                wallet: wallet, substrate: substrate, ethereum: ethereum, keystore: keystore
            )
            saveBackupAccount(wallet: wallet, requestType: .mnemonic(request))
        } catch {
            output?.didReceive(error: error)
        }
    }

    private func saveKeystore(
        wallet: MetaAccountModel,
        accounts: [ChainAccountInfo],
        password: String
    ) {
        var jsons: [RestoreJson] = []

        for chainAccount in accounts {
            do {
                let address = try AddressFactory.address(
                    for: chainAccount.account.accountId, chain: chainAccount.chain
                )
                let data = try exportJsonWrapper.export(
                    chainAccount: chainAccount.account,
                    password: password,
                    address: address,
                    metaId: wallet.metaId,
                    accountId: chainAccount.account.isChainAccount ? chainAccount.account.accountId : nil,
                    genesisHash: nil
                )
                guard let result = String(data: data, encoding: .utf8) else {
                    throw BackupCreatePasswordError.incompleteBackupMaterial
                }
                let fileURL = URL(fileURLWithPath: NSTemporaryDirectory() + "/\(address).json")
                try result.write(to: fileURL, atomically: true, encoding: .utf8)
                jsons.append(RestoreJson(
                    data: result, chain: chainAccount.chain, cryptoType: nil, fileURL: fileURL
                ))
            } catch {
                output?.didReceive(error: error)
                return
            }
        }
        guard jsons.count == accounts.count, !jsons.isEmpty else {
            output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
            return
        }
        saveBackupAccount(wallet: wallet, requestType: .jsons(jsons))
    }

    private func saveSeed(
        wallet: MetaAccountModel,
        accounts: [ChainAccountInfo]
    ) {
        var seeds: [ExportSeedData] = []

        for chainAccount in accounts {
            let chain = chainAccount.chain
            let account = chainAccount.account
            let accountId = account.isChainAccount ? account.accountId : nil

            do {
                let seedTag = chain.isEthereumBased
                    ? KeystoreTagV2.ethereumSecretKeyTagForMetaId(wallet.metaId, accountId: accountId)
                    : KeystoreTagV2.substrateSeedTagForMetaId(wallet.metaId, accountId: accountId)

                var optionalSeed = try keystore.loadIfKeyExists(seedTag)

                let keyTag = chain.isEthereumBased
                    ? KeystoreTagV2.ethereumSecretKeyTagForMetaId(wallet.metaId, accountId: accountId)
                    : KeystoreTagV2.substrateSecretKeyTagForMetaId(wallet.metaId, accountId: accountId)

                if optionalSeed == nil, account.cryptoType.supportsSeedFromSecretKey {
                    optionalSeed = try keystore.fetchKey(for: keyTag)
                }

                guard let seed = optionalSeed else {
                    throw ExportSeedInteractorError.missingSeed
                }

                //  We shouldn't show derivation path for ethereum seed. So just provide nil to hide it
                let derivationPathTag = chain.isEthereumBased
                    ? nil : KeystoreTagV2.substrateDerivationTagForMetaId(wallet.metaId, accountId: accountId)

                var derivationPath: String?
                if let tag = derivationPathTag {
                    derivationPath = try keystore.fetchDeriviationForAddress(tag)
                }

                let seedData = ExportSeedData(
                    seed: seed,
                    derivationPath: derivationPath,
                    chain: chain,
                    cryptoType: account.cryptoType
                )

                seeds.append(seedData)
            } catch {
                output?.didReceive(error: error)
                return
            }
        }
        guard seeds.count == accounts.count, !seeds.isEmpty else {
            output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
            return
        }
        saveBackupAccount(wallet: wallet, requestType: .seeds(seeds))
    }
}

// MARK: - BackupCreatePasswordInteractorInput

extension BackupCreatePasswordInteractor: BackupCreatePasswordInteractorInput {
    func setup(with output: BackupCreatePasswordInteractorOutput) {
        self.output = output
    }

    func createAndBackupAccount(password: String) {
        self.password = password

        switch createPasswordFlow {
        case .createWallet:
            skipConfirmation()
        case let .backupWallet(flow, options):
            switch flow {
            case let .multiple(wallet, selectedAccounts):
                backupWallet(wallet, selectedAccounts: selectedAccounts, options: options, password: password)
            case .single:
                // not support chain account backup
                output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
            }
        }
    }

    private func backupWallet(
        _ wallet: MetaAccountModel, selectedAccounts: [ChainAccountInfo],
        options: [ExportOption], password: String
    ) {
        guard selectedAccounts.allSatisfy({ $0.matchesWallet(wallet) }) else {
            output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
            return
        }
        let ethereum = selectedAccounts.first(where: { $0.chain.isEthereumBased })
        guard let substrate = selectedAccounts.first(where: { !$0.chain.isEthereumBased }) else {
            output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
            return
        }
        let accounts = [substrate, ethereum].compactMap { $0 }
        guard accounts.count == selectedAccounts.count else {
            output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
            return
        }

        if options.contains(.mnemonic) {
            guard let ethereum = ethereum else {
                output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
                return
            }
            saveMnemonic(
                wallet: wallet,
                substrate: substrate,
                ethereum: ethereum
            )
        } else if options.contains(.seed) {
            saveSeed(wallet: wallet, accounts: accounts)
        } else if options.contains(.keystore) {
            saveKeystore(wallet: wallet, accounts: accounts, password: password)
        } else {
            output?.didReceive(error: BackupCreatePasswordError.incompleteBackupMaterial)
        }
    }

    func hasPincode() -> Bool {
        secretManager.checkSecret(for: KeystoreTag.pincode.rawValue)
    }
}
