import Cuckoo
import SoraFoundation
import XCTest
@testable import fearless

final class ImportUIPickerBoundary {
    weak var delegate: ModalPickerViewControllerDelegate?
    var context: AnyObject?
    var sources: [AccountImportSource] = []
}

@MainActor
struct ImportUIPresenterFixture {
    let interactor: MockAccountImportInteractorInputProtocol
    let wireframe: MockAccountImportWireframeProtocol
    let presenter: AccountImportPresenter
    let view: AccountImportViewController
    let locale: LocalizationManager
    let picker: ImportUIPickerBoundary

    init(source: AccountImportSource) throws {
        let interactor = MockAccountImportInteractorInputProtocol()
        let wireframe = MockAccountImportWireframeProtocol()
        let picker = ImportUIPickerBoundary()
        stub(interactor) { stub in
            when(stub.setup()).thenDoNothing()
        }
        stub(wireframe) { stub in
            when(stub.presentSourceTypeSelection(
                from: any(), availableSources: any(), selectedSource: any(), delegate: any(), context: any()
            )).then { arguments in
                picker.sources = arguments.1
                picker.delegate = arguments.3
                picker.context = arguments.4
            }
        }
        let presenter = AccountImportPresenter(
            wireframe: wireframe,
            interactor: interactor,
            flow: .wallet(step: .substrate)
        )
        let view = AccountImportViewController(presenter: presenter)
        let locale = try XCTUnwrap(LocalizationManager(localization: "en"))
        self.interactor = interactor
        self.wireframe = wireframe
        self.presenter = presenter
        self.view = view
        self.locale = locale
        self.picker = picker
        presenter.view = view
        view.localizationManager = locale
        presenter.localizationManager = locale
        view.loadViewIfNeeded()
        presenter.didReceiveAccountImport(metadata: MetaAccountImportMetadata(
            availableSources: [.mnemonic, .legacyTonMnemonic, .seed, .keystore], defaultSource: source,
            availableCryptoTypes: [.sr25519, .ed25519, .ecdsa], defaultCryptoType: .sr25519
        ))
    }

    func select(_ source: AccountImportSource) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = view
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        view.rootView.sourceTypeView.actionControl.sendActions(for: .touchUpInside)
        let index = try XCTUnwrap(picker.sources.firstIndex(of: source))
        let delegate = try XCTUnwrap(picker.delegate)
        delegate.modalPickerDidSelectModelAtIndex(index, context: picker.context)
        XCTAssertFalse(view.rootView.sourceTypeView.actionControl.isActivated)
    }

    func enterSourceAndName() throws {
        let source = view.rootView.textView
        let input = "synthetic source words"
        XCTAssertTrue(view.textView(
            source,
            shouldChangeTextIn: NSRange(location: 0, length: 0),
            replacementText: input
        ))
        source.text = input
        view.textViewDidChange(source)
        let name = view.rootView.usernameTextField.animatedInputField
        XCTAssertTrue(view.animatedTextField(
            name,
            shouldChangeCharactersIn: NSRange(location: 0, length: 0),
            replacementString: "Fixture wallet"
        ))
        name.text = "Fixture wallet"
        name.sendActions(for: .editingChanged)
        XCTAssertEqual(try XCTUnwrap(presenter.sourceViewModel).inputHandler.normalizedValue, input)
        XCTAssertEqual(try XCTUnwrap(presenter.usernameViewModel).inputHandler.value, "Fixture wallet")
    }
}
