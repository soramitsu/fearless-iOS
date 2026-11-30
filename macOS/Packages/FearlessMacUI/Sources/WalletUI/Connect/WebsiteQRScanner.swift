import Foundation
@preconcurrency import ScreenCaptureKit
import SolanaConnect

/// Take one frame of the window the person selects in the macOS sharing picker.
@MainActor
final class WebsiteQRScanner: NSObject, SCContentSharingPickerObserver {
    private static weak var active: WebsiteQRScanner?
    private var decode: @Sendable (CGImage) throws -> String = { try PairingInput.qr(in: $0) }
    private var completion: ((Result<String, Error>?) -> Void)?
    private var capture: Task<Void, Never>?

    func chooseWindow(decode: @escaping @Sendable (CGImage) throws -> String = { try PairingInput.qr(in: $0) },
                      completion: @escaping (Result<String, Error>?) -> Void) {
        Self.active?.cancel()
        Self.active = self
        self.decode = decode
        self.completion = completion
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow]
        if let bundle = Bundle.main.bundleIdentifier { configuration.excludedBundleIDs = [bundle] }
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        picker.present(using: .window)
    }

    func cancel() { finish(nil) }

    private func finish(_ result: Result<String, Error>?) {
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
            self.capture = Task {
                do {
                    let config = SCStreamConfiguration()
                    let width = filter.contentRect.width * CGFloat(filter.pointPixelScale)
                    let height = filter.contentRect.height * CGFloat(filter.pointPixelScale)
                    let scale = min(1, 4096 / max(width, height, 1))
                    config.width = max(Int(width * scale), 1)
                    config.height = max(Int(height * scale), 1)
                    config.showsCursor = false
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    let decode = self.decode
                    let value = try await Task.detached { try decode(image) }.value
                    if !Task.isCancelled { self.finish(.success(value)) }
                } catch { if !Task.isCancelled { self.finish(.failure(error)) } }
            }
        }
    }
}
