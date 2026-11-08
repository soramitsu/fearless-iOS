import XCTest
import AVFoundation
import SoraFoundation
import SSFQRService
@testable import fearless

@MainActor
final class ScanQRPresenterContractTests: XCTestCase {
    private var previousLanguage: WalletLanguage?
    override func setUp() {
        super.setUp()
        previousLanguage = L10n.sharedLanguage
        L10n.sharedLanguage = .english
    }
    override func tearDown() {
        if let previousLanguage { L10n.sharedLanguage = previousLanguage }
        super.tearDown()
    }

    func testLoadingBindsTheExactPresenterWithoutStartingTheCamera() throws {
        let f = try ScanQRContractFixture()
        XCTAssertTrue(f.interactor.output === f.presenter)
        XCTAssertEqual(f.interactor.starts, 0)
        XCTAssertEqual(f.interactor.stops, 0)
    }

    func testAppearanceStartsAndDismissalStopsTheInjectedCaptureService() throws {
        let f = try ScanQRContractFixture()
        f.presenter.prepareAppearance()
        f.presenter.handleAppearance()
        XCTAssertEqual(f.interactor.starts, 1)
        f.presenter.prepareDismiss()
        f.presenter.handleDismiss()
        XCTAssertEqual(f.interactor.stops, 1)
        XCTAssertEqual(f.router.dismissed.count, 0)
    }

    func testBackDismissesTheExactViewWithoutInventingAMatch() throws {
        let f = try ScanQRContractFixture()
        f.presenter.didTapBackButton()
        XCTAssertTrue(f.router.dismissed.first === f.view)
        XCTAssertEqual(f.router.dismissed.count, 1)
        XCTAssertTrue(f.output.matches.isEmpty)
    }

    func testImportUsesPresenterAsBothGalleryDelegates() throws {
        let f = try ScanQRContractFixture()
        f.presenter.activateImport()
        XCTAssertTrue(f.router.galleryView === f.view)
        XCTAssertTrue(f.router.galleryDelegate === f.presenter)
        XCTAssertTrue(f.router.pickerDelegate === f.presenter)
        XCTAssertEqual(f.router.galleryCalls, 1)
        XCTAssertTrue(f.interactor.images.isEmpty)
    }

    func testRestrictedCameraExplainsTheRestrictionWithoutOfferingSettings() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessRestricted)
        XCTAssertEqual(f.view.messages, ["Unfortunately, access to the camera is restricted."])
        XCTAssertEqual(f.view.animated, [true])
        XCTAssertTrue(f.router.settings.isEmpty)
    }

    func testPreviouslyDeniedCameraOffersSettingsWithAReadableTitle() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedPreviously)
        let prompt = try XCTUnwrap(f.router.settings.first)
        XCTAssertEqual(prompt.message, "Unfortunately, you denied access to camera previously. Would you like to allow access now?")
        XCTAssertEqual(prompt.title, "Camera Access")
        XCTAssertTrue(prompt.view === f.view)
        XCTAssertTrue(f.view.messages.isEmpty)
    }

    func testFreshCameraDenialDoesNotImmediatelyPromptAgain() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedNow)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertTrue(f.view.messages.isEmpty)
        XCTAssertEqual(f.interactor.starts, 0)
    }

    func testRepeatedCameraAccessErrorIsPresentedOnlyOnce() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessRestricted)
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedPreviously)
        XCTAssertEqual(f.view.messages.count, 1)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertEqual(f.logger.warnings.count, 1)
    }

    func testCaptureSetupStopsLoadingAndDeliversTheOriginalSessionOnce() async throws {
        let f = try ScanQRContractFixture()
        let first = AVCaptureSession(), second = AVCaptureSession()
        f.presenter.qrCapture(service: f.capture, didSetup: first)
        f.presenter.qrCapture(service: f.capture, didSetup: second)
        await flushMainQueue()
        XCTAssertEqual(f.view.loadingStops, 2)
        XCTAssertEqual(f.view.sessions.count, 1)
        XCTAssertTrue(f.view.sessions.first === first)
    }

    func testActiveCaptureDoesNotReopenAnAccessPrompt() async throws {
        let f = try ScanQRContractFixture()
        f.presenter.qrCapture(service: f.capture, didSetup: AVCaptureSession())
        await flushMainQueue()
        f.presenter.handleQRService(error: QRCaptureServiceError.deviceAccessDeniedPreviously)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertEqual(f.logger.warnings.count, 1)
    }

    func testDismissedCaptureDoesNotReplaceThePreviewSession() async throws {
        let f = try ScanQRContractFixture()
        let first = AVCaptureSession()
        f.presenter.qrCapture(service: f.capture, didSetup: first)
        await flushMainQueue()
        f.presenter.prepareDismiss()
        f.presenter.qrCapture(service: f.capture, didSetup: AVCaptureSession())
        await flushMainQueue()
        XCTAssertEqual(f.view.sessions.count, 1)
        XCTAssertTrue(f.view.sessions.first === first)
    }

    func testRestrictedPhotosExplainTheRestrictionWithoutOpeningSettings() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: ImageGalleryError.accessRestricted)
        XCTAssertEqual(f.view.messages, ["Unfortunately, access to the photos is restricted."])
        XCTAssertTrue(f.router.settings.isEmpty)
    }

    func testPreviouslyDeniedPhotosOfferThePhotosSettingsPrompt() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: ImageGalleryError.accessDeniedPreviously)
        let prompt = try XCTUnwrap(f.router.settings.first)
        XCTAssertEqual(prompt.message, "Unfortunately, you denied access to photos previously. Would you like to allow access now?")
        XCTAssertEqual(prompt.title, "Photos Access")
        XCTAssertTrue(prompt.view === f.view)
    }

    func testFreshPhotosDenialDoesNotPromptAgain() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: ImageGalleryError.accessDeniedNow)
        XCTAssertTrue(f.view.messages.isEmpty)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertTrue(f.router.alerts.isEmpty)
    }

    func testUnknownPhotosAuthorizationDoesNotInventAnAccessDecision() throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: ImageGalleryError.unknownAuthorizationStatus)
        XCTAssertTrue(f.view.messages.isEmpty)
        XCTAssertTrue(f.router.settings.isEmpty)
        XCTAssertTrue(f.router.alerts.isEmpty)
    }

    func testExtractionFailureShowsARecoverableAlertWithoutForwardingAMatch() async throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: ScanQRContractError.invalidImage)
        await flushMainQueue()
        let alert = try XCTUnwrap(f.router.alerts.first)
        XCTAssertFalse(alert.title.isEmpty)
        XCTAssertNil(alert.message)
        XCTAssertTrue(alert.actions.isEmpty)
        XCTAssertNotNil(alert.dismissCompletion)
        XCTAssertEqual(f.view.loadingStarts, 1)
        XCTAssertEqual(f.logger.errors.count, 1)
        XCTAssertTrue(f.output.matches.isEmpty)
    }

    func testDismissingExtractionFailureRestartsScanningAndAcceptsANewSession() async throws {
        let f = try ScanQRContractFixture()
        f.presenter.handleQRService(error: ScanQRContractError.invalidImage)
        await flushMainQueue()
        let alert = try XCTUnwrap(f.router.alerts.first)
        let restarted = expectation(description: "Scanning resumes after alert dismissal")
        f.interactor.onStart = { restarted.fulfill() }
        try XCTUnwrap(alert.dismissCompletion)()
        await fulfillment(of: [restarted], timeout: 2)
        XCTAssertEqual(f.interactor.starts, 1)
        let session = AVCaptureSession()
        f.presenter.qrCapture(service: f.capture, didSetup: session)
        await flushMainQueue()
        XCTAssertTrue(f.view.sessions.first === session)
    }

    func testDecodedMatcherReachesOutputOnlyAfterRouterFinishesClosing() async throws {
        let f = try ScanQRContractFixture()
        f.presenter.didReceive(matcher: .walletConnect("opaque-local-pairing"))
        await flushMainQueue()
        XCTAssertEqual(f.router.closeCompletions.count, 1)
        XCTAssertTrue(f.router.closeViews.first === f.view)
        XCTAssertTrue(f.output.matches.isEmpty)
        try XCTUnwrap(f.router.closeCompletions.first)()
        XCTAssertEqual(f.output.matches.compactMap(\.uri), ["opaque-local-pairing"])
    }

    func testOrdinaryCapturedCodeIsPassedUnmodifiedToMatcher() throws {
        let f = try ScanQRContractFixture()
        f.presenter.qrCapture(service: f.capture, didMatch: " opaque code:東京 ")
        XCTAssertEqual(f.interactor.codes, [" opaque code:東京 "])
        XCTAssertEqual(f.interactor.stops, 0)
        XCTAssertTrue(f.router.closeCompletions.isEmpty)
    }

    func testRejectedRawPairingCodeKeepsScannerOpenAndDoesNotInvokeMatcher() async throws {
        let f = try ScanQRContractFixture(raw: true)
        f.raw.accept = false
        f.presenter.qrCapture(service: f.capture, didMatch: "untrusted-opaque-code")
        await flushMainQueue()
        XCTAssertEqual(f.raw.checked, ["untrusted-opaque-code"])
        XCTAssertEqual(f.view.messages, ["This QR code is not a valid IrohaConnect pairing request."])
        XCTAssertTrue(f.raw.finished.isEmpty)
        XCTAssertTrue(f.interactor.codes.isEmpty)
        XCTAssertEqual(f.interactor.stops, 0)
        XCTAssertTrue(f.router.closeCompletions.isEmpty)
    }

    func testAcceptedRawCodeStopsScanningAndWaitsForCloseBeforeDelivery() async throws {
        let f = try ScanQRContractFixture(raw: true)
        f.raw.accept = true
        f.presenter.qrCapture(service: f.capture, didMatch: "accepted-opaque-code")
        XCTAssertEqual(f.interactor.stops, 1)
        XCTAssertTrue(f.raw.finished.isEmpty)
        await flushMainQueue()
        XCTAssertTrue(f.interactor.codes.isEmpty)
        XCTAssertEqual(f.router.closeCompletions.count, 1)
        try XCTUnwrap(f.router.closeCompletions.first)()
        XCTAssertEqual(f.raw.finished, ["accepted-opaque-code"])
        XCTAssertTrue(f.output.matches.isEmpty)
    }

    func testGalleryUsesOnlyTheFirstSelectedImage() throws {
        let f = try ScanQRContractFixture()
        let first = UIImage(), second = UIImage()
        f.presenter.didCompleteImageSelection(from: f.router, with: [first, second])
        XCTAssertEqual(f.interactor.images.count, 1)
        XCTAssertTrue(f.interactor.images.first === first)
    }

    func testEmptyGallerySelectionDoesNotTryToExtractAnImage() throws {
        let f = try ScanQRContractFixture()
        f.presenter.didCompleteImageSelection(from: f.router, with: [])
        XCTAssertTrue(f.interactor.images.isEmpty)
        XCTAssertTrue(f.router.alerts.isEmpty)
    }

    func testPickerPassesTheOriginalImageInsteadOfOtherMetadata() throws {
        let f = try ScanQRContractFixture()
        let original = UIImage(), edited = UIImage()
        f.presenter.imagePickerController(UIImagePickerController(), didFinishPickingMediaWithInfo: [.originalImage: original, .editedImage: edited])
        XCTAssertEqual(f.interactor.images.count, 1)
        XCTAssertTrue(f.interactor.images.first === original)
    }

    func testPickerCancellationAndMissingImageDoNotExtract() throws {
        let f = try ScanQRContractFixture()
        let picker = UIImagePickerController()
        f.presenter.imagePickerController(picker, didFinishPickingMediaWithInfo: [:])
        f.presenter.imagePickerControllerDidCancel(picker)
        XCTAssertTrue(f.interactor.images.isEmpty)
        XCTAssertTrue(f.output.matches.isEmpty)
    }

    func testGalleryFailureUsesTheSamePermissionRecoveryPath() throws {
        let f = try ScanQRContractFixture()
        f.presenter.didFail(in: f.router, with: ImageGalleryError.accessDeniedPreviously)
        XCTAssertEqual(f.router.settings.count, 1)
        XCTAssertTrue(f.router.settings.first?.view === f.view)
        XCTAssertTrue(f.output.matches.isEmpty)
    }

    func testCaptureErrorCallbackIsHandledOnTheMainQueue() async throws {
        let f = try ScanQRContractFixture()
        f.presenter.qrCapture(service: f.capture, didReceive: QRCaptureServiceError.deviceAccessRestricted)
        XCTAssertTrue(f.view.messages.isEmpty)
        await flushMainQueue()
        XCTAssertEqual(f.view.messages.count, 1)
        XCTAssertEqual(f.view.messageThreads, [true])
    }

    private func flushMainQueue() async {
        let drained = expectation(description: "Queued UI callback completes")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 2)
    }

    func testPermissionMessagesFallbackToEnglishForEverySupportedWalletLanguage() {
        for language in WalletLanguage.allCases {
            L10n.sharedLanguage = language
            XCTAssertEqual(L10n.InvoiceScan.Error.cameraRestricted, "Unfortunately, access to the camera is restricted.", language.rawValue)
            XCTAssertEqual(L10n.InvoiceScan.Error.cameraRestrictedPreviously, "Unfortunately, you denied access to camera previously. Would you like to allow access now?", language.rawValue)
            XCTAssertEqual(L10n.InvoiceScan.Error.cameraTitle, "Camera Access", language.rawValue)
            XCTAssertEqual(L10n.InvoiceScan.Error.galleryRestricted, "Unfortunately, access to the photos is restricted.", language.rawValue)
            XCTAssertEqual(L10n.InvoiceScan.Error.galleryRestrictedPreviously, "Unfortunately, you denied access to photos previously. Would you like to allow access now?", language.rawValue)
            XCTAssertEqual(L10n.InvoiceScan.Error.galleryTitle, "Photos Access", language.rawValue)
        }
    }

}

private enum ScanQRContractError: Error { case invalidImage }

private final class ScanQRContractFixture {
    let view = ScanQRContractView()
    let interactor = ScanQRContractInteractor()
    let router = ScanQRContractRouter()
    let logger = ScanQRContractLogger()
    let output = ScanQRContractOutput()
    let raw = ScanQRContractRawOutput()
    let capture = ScanQRContractCapture()
    let presenter: ScanQRPresenter
    init(raw usesRaw: Bool = false) throws {
        presenter = ScanQRPresenter(interactor: interactor, router: router, logger: logger,
            moduleOutput: output, rawCodeOutput: usesRaw ? raw : nil,
            localizationManager: try XCTUnwrap(LocalizationManager(localization: "en")))
        presenter.didLoad(view: view)
    }
}

private final class ScanQRContractView: ScanQRViewInput {
    let isSetup = true
    let controller = UIViewController()
    var loadableContentView: UIView { controller.view }
    let shouldDisableInteractionWhenLoading = true
    var messages: [String] = [], animated: [Bool] = [], messageThreads: [Bool] = []
    var sessions: [AVCaptureSession] = []
    var loadingStarts = 0, loadingStops = 0
    func didReceive(session: AVCaptureSession) { sessions.append(session) }
    func present(message: String, animated: Bool) { messages.append(message); self.animated.append(animated); messageThreads.append(Thread.isMainThread) }
    func didStartLoading() { loadingStarts += 1 }
    func didStopLoading() { loadingStops += 1 }
}

private final class ScanQRContractInteractor: ScanQRInteractorInput {
    weak var output: (ScanQRInteractorOutput & QRCaptureServiceDelegate)?
    private let lock = NSLock()
    private var startCount = 0
    var starts: Int { lock.lock(); defer { lock.unlock() }; return startCount }
    var stops = 0
    var images: [UIImage] = [], codes: [String] = []
    var onStart: (() -> Void)?
    func setup(with output: ScanQRInteractorOutput & QRCaptureServiceDelegate) { self.output = output }
    func extractQr(from image: UIImage) { images.append(image) }
    func startScanning() { lock.lock(); startCount += 1; let callback = onStart; lock.unlock(); callback?() }
    func stopScanning() { stops += 1 }
    func lookingMatcher(for code: String) { codes.append(code) }
}

private final class ScanQRContractRouter: ScanQRRouterInput {
    struct SettingsPrompt { let message: String; let title: String?; let view: ControllerBackedProtocol? }
    var settings: [SettingsPrompt] = []
    var dismissed: [ControllerBackedProtocol] = [], closeViews: [ControllerBackedProtocol] = []
    var closeCompletions: [() -> Void] = []
    var galleryCalls = 0
    weak var galleryView: ControllerBackedProtocol?
    weak var galleryDelegate: ImageGalleryDelegate?
    weak var pickerDelegate: (UIImagePickerControllerDelegate & UINavigationControllerDelegate)?
    var alerts: [SheetAlertPresentableViewModel] = []
    func close(view: ControllerBackedProtocol?, completion: @escaping () -> Void) { if let view { closeViews.append(view) }; closeCompletions.append(completion) }
    func dismiss(view: ControllerBackedProtocol?) { if let view { dismissed.append(view) } }
    func askOpenApplicationSettings(with message: String, title: String?, from view: ControllerBackedProtocol?) { settings.append(.init(message: message, title: title, view: view)) }
    func presentImageGallery(from view: ControllerBackedProtocol?, delegate: ImageGalleryDelegate, pickerDelegate: UIImagePickerControllerDelegate & UINavigationControllerDelegate) { galleryCalls += 1; galleryView = view; galleryDelegate = delegate; self.pickerDelegate = pickerDelegate }
    func present(viewModel: SheetAlertPresentableViewModel, from _: ControllerBackedProtocol?) { alerts.append(viewModel) }
}

private final class ScanQRContractOutput: ScanQRModuleOutput {
    var matches: [QRMatcherType] = []
    func didFinishWith(scanType: QRMatcherType) { matches.append(scanType) }
}

private final class ScanQRContractRawOutput: ScanQRRawCodeOutput {
    var accept = false
    var checked: [String] = [], finished: [String] = []
    func shouldAccept(rawCode: String) -> Bool { checked.append(rawCode); return accept }
    func didFinishWith(rawCode: String) { finished.append(rawCode) }
}

private final class ScanQRContractCapture: QRCaptureServiceProtocol {
    weak var delegate: QRCaptureServiceDelegate?
    var delegateQueue = DispatchQueue.main
    func start() { XCTFail("Presenter must use its injected interactor, never real camera access") }
    func stop() { XCTFail("Presenter must use its injected interactor, never real camera access") }
}

private final class ScanQRContractLogger: fearless.LoggerProtocol {
    var warnings: [String] = [], errors: [String] = []
    func verbose(message _: String, file _: String, function _: String, line _: Int) {}
    func debug(message _: String, file _: String, function _: String, line _: Int) {}
    func info(message _: String, file _: String, function _: String, line _: Int) {}
    func warning(message: String, file _: String, function _: String, line _: Int) { warnings.append(message) }
    func error(message: String, file _: String, function _: String, line _: Int) { errors.append(message) }
    func customError(error: Error, file _: String, function _: String, line _: Int) { errors.append(String(describing: error)) }
}
