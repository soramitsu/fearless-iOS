import Foundation
@preconcurrency import ScreenCaptureKit
import SolanaConnect

/// Take one frame of the display or window the person selects in the macOS sharing picker.
@MainActor
final class WebsiteQRScanner: NSObject, SCContentSharingPickerObserver {
    private var completion: ((Result<String, Error>?) -> Void)?
    private var capture: Task<Void, Never>?

    func chooseSource(completion: @escaping (Result<String, Error>?) -> Void) {
        cancel()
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

    private func finish(_ result: Result<String, Error>?) {
        guard let completion else { return }
        self.completion = nil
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
                    let value = try await PairingInput.qr(from: filter)
                    if !Task.isCancelled { self.finish(.success(value)) }
                } catch { if !Task.isCancelled { self.finish(.failure(error)) } }
            }
        }
    }
}
