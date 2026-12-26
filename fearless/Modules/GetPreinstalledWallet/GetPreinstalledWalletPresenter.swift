import AVFoundation
import Foundation
import SoraFoundation
import SSFQRService

import SSFUtils

final class GetPreinstalledWalletPresenter: NSObject {
    // MARK: Private properties

    private weak var view: ScanQRViewInput?
    private let router: GetPreinstalledWalletRouterInput
    private let interactor: GetPreinstalledWalletInteractorInput
    private let logger: LoggerProtocol
    private var scanState: ScanState = .initializing(accessRequested: false)
    private enum ImportState: Equatable {
        case idle
        case validating(UUID)
        case importing(UUID)
        case closed
    }

    private var importState: ImportState = .idle
    private weak var importingView: ScanQRViewInput?

    // MARK: - Constructors

    init(
        interactor: GetPreinstalledWalletInteractorInput,
        router: GetPreinstalledWalletRouterInput,
        localizationManager: LocalizationManagerProtocol,
        logger: LoggerProtocol
    ) {
        self.interactor = interactor
        self.router = router
        self.logger = logger
        super.init()
        self.localizationManager = localizationManager
    }

    // MARK: - Private methods

    private func handle(qrString: String) {
        guard importState == .idle, let view = view else {
            return
        }

        let requestId = UUID()
        importState = .validating(requestId)
        importingView = view

        guard
            let mnemonicData = try? Data(hexStringSSF: qrString),
            let mnemonicString = mnemonicData.toUTF8String(),
            let mnemonic = interactor.createMnemonicFromString(mnemonicString)
        else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.importState == .validating(requestId) else {
                    return
                }
                self.didReceiveAccountImport(error: AccountCreateError.invalidMnemonicFormat)
            }

            return
        }
        guard importState == .validating(requestId) else {
            return
        }
        guard self.view === view else {
            importState = .idle
            importingView = nil
            return
        }
        let sourceData = MetaAccountImportRequestSource.MnemonicImportRequestData(
            mnemonic: mnemonic,
            substrateDerivationPath: "",
            ethereumDerivationPath: DerivationPathConstants.defaultEthereum
        )
        let source = MetaAccountImportRequestSource.mnemonic(data: sourceData)
        let request = MetaAccountImportRequest(
            source: source,
            username: "Pendulum Wallet",
            cryptoType: .sr25519,
            defaultChainId: "5d3c298622d5634ed019bf61ea4b71655030015bde9beb0d6a24743714462c86"
        )

        importState = .importing(requestId)
        interactor.importMetaAccount(request: request)
    }

    private func handleQRCaptureService(error: QRCaptureServiceError) {
        guard case let .initializing(alreadyAskedAccess) = scanState, !alreadyAskedAccess else {
            logger.warning("Requested to ask access but already done earlier")
            return
        }

        scanState = .initializing(accessRequested: true)

        switch error {
        case .deviceAccessRestricted:
            view?.present(message: L10n.InvoiceScan.Error.cameraRestricted, animated: true)
        case .deviceAccessDeniedPreviously:
            let message = L10n.InvoiceScan.Error.cameraRestrictedPreviously
            let title = L10n.InvoiceScan.Error.cameraTitle
            router.askOpenApplicationSettings(with: message, title: title, from: view)
        case .deviceAccessDeniedNow:
            break
        }
    }

    private func handleQRExtractionService() {
        view?.present(message: L10n.InvoiceScan.Error.noInfo, animated: true)
    }

    private func handleImageGallery(error: ImageGalleryError) {
        switch error {
        case .accessRestricted:
            view?.present(message: L10n.InvoiceScan.Error.galleryRestricted, animated: true)
        case .accessDeniedPreviously:
            let message = L10n.InvoiceScan.Error.galleryRestrictedPreviously
            let title = L10n.InvoiceScan.Error.galleryTitle
            router.askOpenApplicationSettings(with: message, title: title, from: view)
        case .accessDeniedNow, .unknownAuthorizationStatus:
            break
        }
    }

    private func handleReceived(captureSession: AVCaptureSession) {
        guard importState != .closed, view != nil else {
            return
        }
        if case .initializing = scanState {
            scanState = .active

            view?.didReceive(session: captureSession)
        }
    }

    private func handleFailedMatching(for code: String) {
        handle(qrString: code)
    }

    private func didCompleteImageSelection(with selectedImages: [UIImage]) {
        guard importState != .closed, view != nil else {
            return
        }
        if let image = selectedImages.first {
            interactor.extractQr(from: image)
        }
    }
}

// MARK: - GetPreinstalledWalletViewOutput

extension GetPreinstalledWalletPresenter: ScanQRViewOutput {
    func didLoad(view: ScanQRViewInput) {
        self.view = view
        interactor.setup(with: self)
    }

    func prepareAppearance() {
        guard importState != .closed, view != nil else {
            return
        }
        interactor.startScanning()
    }

    func handleAppearance() {
        if case .inactive = scanState {
            scanState = .active
        }
    }

    func prepareDismiss() {
        if case .initializing = scanState {
            return
        }

        if case let .processing(_, operation) = scanState {
            operation.cancel()
        }

        scanState = .inactive
    }

    func handleDismiss() {
        interactor.stopScanning()
    }

    func activateImport() {
        guard importState != .closed, view != nil else {
            return
        }
        router.presentImageGallery(
            from: view,
            delegate: self,
            pickerDelegate: self
        )
    }

    func didTapBackButton() {
        importState = .closed
        importingView = nil
        router.dismiss(view: view)
    }
}

// MARK: - GetPreinstalledWalletInteractorOutput

extension GetPreinstalledWalletPresenter: GetPreinstalledWalletInteractorOutput {
    func didReceiveAccountImport(error: Error) {
        switch importState {
        case .validating, .importing:
            break
        case .idle, .closed:
            return
        }
        let owner = importingView
        importState = .idle
        importingView = nil
        guard let owner = owner, view === owner else {
            return
        }
        let locale = localizationManager?.selectedLocale ?? Locale.current

        guard !router.present(error: error, from: owner, locale: locale),
              importState == .idle, view === owner
        else {
            return
        }

        _ = router.present(
            error: CommonError.undefined,
            from: owner,
            locale: locale
        )
    }

    func handleQRService(error: Error) {
        guard importState != .closed, view != nil else {
            return
        }
        if let captureError = error as? QRCaptureServiceError {
            handleQRCaptureService(error: captureError)
            return
        }

        if let imageGalleryError = error as? ImageGalleryError {
            handleImageGallery(error: imageGalleryError)
            return
        }

        handleQRExtractionService()

        logger.error("Unexpected qr service error \(error)")
    }

    func handleMatched(code: String) {
        handle(qrString: code)
    }

    func handleAddress(_ address: String) {
        handle(qrString: address)
    }

    func didCompleteAccountImport() {
        guard case .importing = importState else {
            return
        }
        let owner = importingView
        importState = .closed
        importingView = nil
        guard let owner = owner, view === owner else {
            importState = .idle
            return
        }
        router.proceed(from: owner)
    }
}

// MARK: - Localizable

extension GetPreinstalledWalletPresenter: Localizable {
    func applyLocalization() {}
}

extension GetPreinstalledWalletPresenter: GetPreinstalledWalletModuleInput {}

extension GetPreinstalledWalletPresenter: QRCaptureServiceDelegate {
    func qrCapture(service _: QRCaptureServiceProtocol, didSetup captureSession: AVCaptureSession) {
        let owner = view
        DispatchQueue.main.async { [weak self, weak owner] in
            guard let self = self, let owner = owner, self.view === owner else {
                return
            }
            self.handleReceived(captureSession: captureSession)
        }
    }

    func qrCapture(service _: QRCaptureServiceProtocol, didMatch code: String) {
        if Thread.isMainThread {
            handle(qrString: code)
        } else {
            let owner = view
            DispatchQueue.main.async { [weak self, weak owner] in
                guard let self = self, let owner = owner, self.view === owner else {
                    return
                }
                self.handle(qrString: code)
            }
        }
    }

    func qrCapture(service _: QRCaptureServiceProtocol, didReceive error: Error) {
        let owner = view
        DispatchQueue.main.async { [weak self, weak owner] in
            guard let self = self, let owner = owner, self.view === owner else {
                return
            }
            self.handleQRService(error: error)
        }
    }
}

extension GetPreinstalledWalletPresenter: ImageGalleryDelegate {
    func didCompleteImageSelection(
        from _: ImageGalleryPresentable,
        with selectedImages: [UIImage]
    ) {
        didCompleteImageSelection(with: selectedImages)
    }

    func didFail(in _: ImageGalleryPresentable, with error: Error) {
        handleQRService(error: error)
    }
}

extension GetPreinstalledWalletPresenter: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    @objc func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        picker.presentingViewController?.dismiss(animated: true, completion: nil)
        if let originalImage = info[UIImagePickerController.InfoKey.originalImage] as? UIImage {
            didCompleteImageSelection(with: [originalImage])
        } else {
            didCompleteImageSelection(with: [])
        }
    }

    @objc func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.presentingViewController?.dismiss(animated: true, completion: nil)
        didCompleteImageSelection(with: [])
    }
}
