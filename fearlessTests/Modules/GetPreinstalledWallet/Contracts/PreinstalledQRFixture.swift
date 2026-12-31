import AVFoundation
@testable import fearless
import IrohaCrypto
import SoraFoundation
import UIKit
import XCTest

@MainActor
final class PreinstalledQRFixture {
    static let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
    static let code = Data(phrase.utf8).map { String(format: "%02x", $0) }.joined()
    let input = PreinstalledQRInput()
    let router = PreinstalledQRRouter()
    let view = PreinstalledQRView()
    let service = PreinstalledQRCapture()
    let logger = PoolManageLogger()
    let presenter: GetPreinstalledWalletPresenter

    init(attach: Bool = true) throws {
        presenter = try GetPreinstalledWalletPresenter(
            interactor: input, router: router,
            localizationManager: XCTUnwrap(LocalizationManager(localization: "en")), logger: logger
        )
        if attach {
            presenter.didLoad(view: view)
        }
    }

    func assertRequest(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(input.requests.count, 1, file: file, line: line)
        let request = try XCTUnwrap(input.requests.first, file: file, line: line)
        XCTAssertEqual(request.username, "Pendulum Wallet", file: file, line: line)
        XCTAssertEqual(request.cryptoType, .sr25519, file: file, line: line)
        XCTAssertEqual(request.defaultChainId, "5d3c298622d5634ed019bf61ea4b71655030015bde9beb0d6a24743714462c86", file: file, line: line)
        guard case let .mnemonic(data) = request.source else {
            return XCTFail("QR import must use the reviewed mnemonic request", file: file, line: line)
        }
        XCTAssertEqual(data.mnemonic.toString(), Self.phrase, file: file, line: line)
        XCTAssertEqual(data.substrateDerivationPath, "", file: file, line: line)
        XCTAssertEqual(data.ethereumDerivationPath, DerivationPathConstants.defaultEthereum, file: file, line: line)
        XCTAssertEqual(input.phrases, [Self.phrase], file: file, line: line)
    }
}

final class PreinstalledQRInput: GetPreinstalledWalletInteractorInput {
    weak var output: GetPreinstalledWalletInteractorOutput?
    var setups = 0
    var starts = 0
    var stops = 0
    var images: [UIImage] = []
    var requests: [MetaAccountImportRequest] = []
    var phrases: [String] = []
    var rejectMnemonic = false
    var onCreate: (() -> Void)?
    var onImport: (() -> Void)?
    func setup(with output: GetPreinstalledWalletInteractorOutput) {
        self.output = output; setups += 1
    }

    func setup() {
        XCTFail("Expected typed QR output setup")
    }

    func extractQr(from image: UIImage) {
        images.append(image)
    }

    func startScanning() {
        starts += 1
    }

    func stopScanning() {
        stops += 1
    }

    func importMetaAccount(request: MetaAccountImportRequest) {
        requests.append(request); onImport?()
    }

    func importUniqueChain(request _: UniqueChainImportRequest) {
        XCTFail("Unexpected unique-chain import")
    }

    func deriveMetadataFromKeystore(_: String) {
        XCTFail("Unexpected keystore import")
    }

    func createMnemonicFromString(_ mnemonicString: String) -> IRMnemonicProtocol? {
        phrases.append(mnemonicString)
        onCreate?()
        return rejectMnemonic ? nil : try? IRMnemonicCreator().mnemonic(fromList: mnemonicString)
    }
}

final class PreinstalledQRView: UIViewController, ScanQRViewInput {
    var sessions: [AVCaptureSession] = []
    var messages: [(String, Bool)] = []
    func didReceive(session: AVCaptureSession) {
        sessions.append(session)
    }

    func present(message: String, animated: Bool) {
        messages.append((message, animated))
    }

    func didStartLoading() {}
    func didStopLoading() {}
}

final class PreinstalledQRRouter: GetPreinstalledWalletRouterInput {
    var dismissed: [ControllerBackedProtocol?] = []
    var proceeded: [ControllerBackedProtocol?] = []
    var errors: [Error] = []
    var errorViews: [ControllerBackedProtocol?] = []
    var handledErrors: [Bool] = []
    var settings: [(String, String?, ControllerBackedProtocol?)] = []
    var galleries: [ControllerBackedProtocol?] = []
    weak var galleryDelegate: ImageGalleryDelegate?
    weak var pickerDelegate: (UIImagePickerControllerDelegate & UINavigationControllerDelegate)?
    var onProceed: (() -> Void)?
    func dismiss(view: ControllerBackedProtocol?) {
        dismissed.append(view)
    }

    func proceed(from view: ControllerBackedProtocol?) {
        proceeded.append(view); onProceed?()
    }

    func present(error: Error, from view: ControllerBackedProtocol?, locale _: Locale?) -> Bool {
        errors.append(error); errorViews.append(view)
        return handledErrors.isEmpty ? true : handledErrors.removeFirst()
    }

    func askOpenApplicationSettings(with message: String, title: String?, from view: ControllerBackedProtocol?) {
        settings.append((message, title, view))
    }

    func presentImageGallery(from view: ControllerBackedProtocol?, delegate: ImageGalleryDelegate,
                             pickerDelegate: UIImagePickerControllerDelegate & UINavigationControllerDelegate)
    {
        galleries.append(view); galleryDelegate = delegate; self.pickerDelegate = pickerDelegate
    }
}

final class PreinstalledQRCapture: QRCaptureServiceProtocol {
    weak var delegate: QRCaptureServiceDelegate?
    var delegateQueue = DispatchQueue.main
    func start() {
        XCTFail("Presenter contracts must not start a real camera")
    }

    func stop() {
        XCTFail("Presenter contracts must use the interactor boundary")
    }
}

final class PreinstalledQRScreenOutput: ScanQRViewOutput {
    var events: [String] = []
    weak var loadedView: ScanQRViewInput?
    func didLoad(view: ScanQRViewInput) {
        loadedView = view; events.append("load")
    }

    func prepareDismiss() {
        events.append("willDisappear")
    }

    func prepareAppearance() {
        events.append("willAppear")
    }

    func handleDismiss() {
        events.append("didDisappear")
    }

    func handleAppearance() {
        events.append("didAppear")
    }

    func activateImport() {
        events.append("gallery")
    }

    func didTapBackButton() {
        events.append("back")
    }
}
