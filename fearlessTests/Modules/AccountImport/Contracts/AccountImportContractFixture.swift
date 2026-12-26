import Foundation
import IrohaCrypto
import SoraFoundation
import SSFModels
import UIKit
import XCTest
@testable import fearless

/// Public BIP39 test vector. The presenter parses it through the real mnemonic creator;
/// persistence, keychain writes and account derivation remain at the interactor boundary.
let accountImportContractPhrase =
    "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"

final class AccountImportContractInteractor: AccountImportInteractorInputProtocol {
    var setupCount = 0
    var metaRequests: [MetaAccountImportRequest] = []
    var chainRequests: [UniqueChainImportRequest] = []
    var keystoreTexts: [String] = []
    var parsedPhrases: [String] = []
    var rejectMnemonic = false
    func setup() {
        setupCount += 1
    }

    func importMetaAccount(request: MetaAccountImportRequest) {
        metaRequests.append(request)
    }

    func importUniqueChain(request: UniqueChainImportRequest) {
        chainRequests.append(request)
    }

    func deriveMetadataFromKeystore(_ keystore: String) {
        keystoreTexts.append(keystore)
    }

    func createMnemonicFromString(_ mnemonicString: String) -> IRMnemonicProtocol? {
        parsedPhrases.append(mnemonicString)
        return rejectMnemonic ? nil : (try? IRMnemonicCreator().mnemonic(fromList: mnemonicString))
    }
}

final class AccountImportContractWireframe: AccountImportWireframeProtocol {
    struct Selection<Value> {
        let options: [Value]
        let selected: Value
        let context: AnyObject?
    }

    var sheets: [SheetAlertPresentableViewModel] = []
    var errors: [Error] = []
    var handlesError = true
    var nextSteps: [AccountCreationStep.SubstrateStepData] = []
    var completedFlows: [AccountImportFlow] = []
    var sourceSelections: [Selection<AccountImportSource>] = []
    var cryptoSelections: [Selection<CryptoType>] = []
    var filePickerCount = 0
    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) {
        sheets.append(viewModel)
    }

    func present(error: Error, from _: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error)
        return handlesError
    }

    func showEthereumStep(from _: AccountImportViewProtocol?, with data: AccountCreationStep.SubstrateStepData) {
        nextSteps.append(data)
    }

    func proceed(from _: AccountImportViewProtocol?, flow: AccountImportFlow) {
        completedFlows.append(flow)
    }

    func presentSourceTypeSelection(
        from _: AccountImportViewProtocol?,
        availableSources: [AccountImportSource],
        selectedSource: AccountImportSource,
        delegate _: ModalPickerViewControllerDelegate?,
        context: AnyObject?
    ) {
        sourceSelections.append(Selection(options: availableSources, selected: selectedSource, context: context))
    }

    func presentCryptoTypeSelection(
        from _: AccountImportViewProtocol?,
        availableTypes: [CryptoType],
        selectedType: CryptoType,
        delegate _: ModalPickerViewControllerDelegate?,
        context: AnyObject?
    ) {
        cryptoSelections.append(Selection(options: availableTypes, selected: selectedType, context: context))
    }

    func presentSelectFilePicker(
        from _: ControllerBackedProtocol?,
        documentTypes _: [DocumentType],
        delegate _: UIDocumentPickerDelegate
    ) {
        filePickerCount += 1
    }
}

final class AccountImportContractView: AccountImportViewProtocol {
    struct SourceType {
        let source: AccountImportSource
        let chain: AccountCreateChainType
        let selectable: Bool
    }

    let controller = UIViewController()
    var isSetup = true
    var shownTypes: [AccountCreateChainType] = []
    var sourceTypes: [SourceType] = []
    var sourceModels: [InputViewModelProtocol] = []
    var nameVisibility: [Bool] = []
    var selectedCryptos: [SelectableViewModel<TitleWithSubtitleViewModel>] = []
    var substrateStatuses: [FieldStatus] = []
    var ethereumStatuses: [FieldStatus] = []
    var inputStates: [ErrorPresentableInputField.State] = []
    var sourceSelectionsCompleted = 0
    var cryptoSelectionsCompleted = 0
    func show(chainType: AccountCreateChainType) {
        shownTypes.append(chainType)
    }

    func setSource(type: AccountImportSource, chainType: AccountCreateChainType, selectable: Bool) {
        sourceTypes.append(SourceType(source: type, chain: chainType, selectable: selectable))
    }

    func setSource(viewModel: InputViewModelProtocol) {
        sourceModels.append(viewModel)
    }

    func setName(viewModel _: InputViewModelProtocol, visible: Bool) {
        nameVisibility.append(visible)
    }

    func setPassword(viewModel _: InputViewModelProtocol) {}
    func setSelectedCrypto(model: SelectableViewModel<TitleWithSubtitleViewModel>) {
        selectedCryptos.append(model)
    }

    func bind(substrateViewModel _: InputViewModelProtocol) {}
    func bind(ethereumViewModel _: InputViewModelProtocol) {}
    func setUploadWarning(message _: String) {}
    func setUniqueChain(viewModel _: UniqueChainViewModel) {}
    func didChangeState(_ state: ErrorPresentableInputField.State) {
        inputStates.append(state)
    }

    func didCompleteSourceTypeSelection() {
        sourceSelectionsCompleted += 1
    }

    func didCompleteCryptoTypeSelection() {
        cryptoSelectionsCompleted += 1
    }

    func didValidateSubstrateDerivationPath(_ status: FieldStatus) {
        substrateStatuses.append(status)
    }

    func didValidateEthereumDerivationPath(_ status: FieldStatus) {
        ethereumStatuses.append(status)
    }
}

final class AccountImportContractFixture {
    let interactor = AccountImportContractInteractor()
    let wireframe = AccountImportContractWireframe()
    let view = AccountImportContractView()
    let presenter: AccountImportPresenter
    private let window: UIWindow?
    init(
        source: AccountImportSource = .mnemonic,
        crypto: CryptoType = .sr25519,
        flow: AccountImportFlow = .wallet(step: .substrate),
        deliverMetadata: Bool = true
    ) {
        presenter = AccountImportPresenter(wireframe: wireframe, interactor: interactor, flow: flow)
        window = try? CovJViewFixture.host(view.controller)
        presenter.view = view
        if deliverMetadata {
            presenter.didReceiveAccountImport(metadata: MetaAccountImportMetadata(
                availableSources: [.mnemonic, .seed, .keystore, .legacyTonMnemonic], defaultSource: source,
                availableCryptoTypes: [.sr25519, .ed25519, .ecdsa], defaultCryptoType: crypto
            ))
        }
    }

    deinit {
        window?.isHidden = true
    }

    func fill(
        source: String = accountImportContractPhrase,
        name: String = "Restored wallet",
        substrate: String = "//Alice",
        ethereum: String = "//44//60//0/0/1",
        password: String = "fixture password"
    ) {
        presenter.sourceViewModel?.inputHandler.changeValue(to: source)
        presenter.usernameViewModel?.inputHandler.changeValue(to: name)
        presenter.substrateDerivationPathViewModel?.inputHandler.changeValue(to: substrate)
        presenter.ethereumDerivationPathViewModel?.inputHandler.changeValue(to: ethereum)
        presenter.passwordViewModel?.inputHandler.changeValue(to: password)
    }

    func chooseAction(_ index: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        let sheet = try XCTUnwrap(wireframe.sheets.last, file: file, line: line)
        guard sheet.actions.indices.contains(index) else {
            XCTFail("Missing action at index \(index)", file: file, line: line)
            return
        }
        let action = try XCTUnwrap(sheet.actions[index].handler, file: file, line: line)
        action()
    }

    static func previous(source: AccountImportSource) -> AccountCreationStep.SubstrateStepData {
        AccountCreationStep.SubstrateStepData(
            sourceType: source,
            source: source == .seed ? String(repeating: "ab", count: 32) : "{\"substrate\":true}",
            username: "First step",
            password: "first password",
            cryptoType: .ed25519,
            derivationPath: "//Alice"
        )
    }
}
