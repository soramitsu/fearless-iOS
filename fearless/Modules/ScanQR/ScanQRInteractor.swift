import UIKit
import SSFQRService

final class ScanQRInteractor {
    // MARK: - Private properties

    private weak var output: ScanQRInteractorOutput?
    private let qrService: WalletQRService
    private var acceptsCameraResults = true
    private let qrScanService: QRCaptureServiceProtocol

    init(
        qrService: QRService,
        qrScanService: QRCaptureServiceProtocol
    ) {
        self.qrService = (qrService as? WalletQRService) ?? WalletQRService(standard: qrService)
        self.qrScanService = qrScanService
    }
}

// MARK: - ScanQRInteractorInput

extension ScanQRInteractor: ScanQRInteractorInput {
    func setup(with output: ScanQRInteractorOutput & QRCaptureServiceDelegate) {
        self.output = output
        qrScanService.delegate = output
    }

    func extractQr(from image: UIImage) {
        do {
            let matcher = try qrService.extractQrCode(from: image)
            output?.didReceive(matcher: matcher)
        } catch {
            output?.handleQRService(error: error)
        }
    }

    func lookingMatcher(for code: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.lookingMatcher(for: code) }
            return
        }
        guard acceptsCameraResults else { return }
        do {
            let matcher = try qrService.extractQrCode(from: code)
            stopScanning()
            output?.didReceive(matcher: matcher)
        } catch {
            output?.handleQRService(error: error)
        }
    }

    func startScanning() {
        acceptsCameraResults = true
        qrScanService.start()
    }

    func stopScanning() {
        acceptsCameraResults = false
        qrScanService.stop()
    }
}
