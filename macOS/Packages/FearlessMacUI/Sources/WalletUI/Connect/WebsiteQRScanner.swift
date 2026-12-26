import Foundation
@preconcurrency import ScreenCaptureKit
import WebsiteQR

/// Take one frame of the display or window the person selects in the macOS sharing picker.
@MainActor
final class WebsiteQRScanner: NSObject, SCContentSharingPickerObserver {
    private static weak var active: WebsiteQRScanner?
    private var completion: ((Result<[String], Error>?) -> Void)?
    private var capture: Task<Void, Never>?

    func chooseSource(completion: @escaping (Result<[String], Error>?) -> Void) {
        Self.active?.cancel()
        Self.active = self
        self.completion = completion
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleDisplay]
        if let bundle = Bundle.main.bundleIdentifier { configuration.excludedBundleIDs = [bundle] }
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func cancel() { finish(nil) }

    enum CaptureError: LocalizedError {
        case unavailableWindow

        var errorDescription: String? {
            "This window is unavailable for capture. Show the window containing the QR code and choose it again."
        }
    }

    static func captureDimensions(size: CGSize, pixelScale: CGFloat) throws -> (width: Int, height: Int) {
        let width = size.width * pixelScale
        let height = size.height * pixelScale
        guard pixelScale > 0, width.isFinite, height.isFinite, width >= 1, height >= 1 else {
            throw CaptureError.unavailableWindow
        }
        let scale = min(1, 4096 / max(width, height))
        return (max(Int(width * scale), 1), max(Int(height * scale), 1))
    }

    private func finish(_ result: Result<[String], Error>?) {
        guard let completion else { return }
        self.completion = nil
        Self.active = nil
        capture?.cancel()
        capture = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
        completion(result)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard self.completion != nil else { return }
            self.capture?.cancel()
            self.capture = Task {
                do {
                    let config = SCStreamConfiguration()
                    let dimensions = try Self.captureDimensions(size: filter.contentRect.size, pixelScale: CGFloat(filter.pointPixelScale))
                    config.width = dimensions.width
                    config.height = dimensions.height
                    config.showsCursor = false
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    let value = try await Task.detached { try WebsiteQRCode.payloads(in: image) }.value
                    if !Task.isCancelled { self.finish(.success(value)) }
                } catch { if !Task.isCancelled { self.finish(.failure(error)) } }
            }
        }
    }
}
