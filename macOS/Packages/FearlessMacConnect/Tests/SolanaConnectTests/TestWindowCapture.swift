import AppKit
@preconcurrency import ScreenCaptureKit

enum TestWindowCapture {
    enum CaptureError: Error { case windowGeometryUnavailable }

    /// AppKit can display the test window before WindowServer publishes its capture geometry.
    /// Capture from a fresh snapshot of this process once it contains the requested window.
    @available(macOS 14.4, *)
    @MainActor
    static func image(of window: NSWindow) async throws -> CGImage {
        let id = CGWindowID(window.windowNumber)
        let deadline = ContinuousClock.now + .seconds(3)
        repeat {
            let content = try await SCShareableContent.currentProcess
            if let source = content.windows.first(where: { $0.windowID == id }) {
                let filter = SCContentFilter(desktopIndependentWindow: source)
                if !filter.contentRect.isEmpty {
                    let config = SCStreamConfiguration()
                    config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
                    config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
                    config.showsCursor = false
                    return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                }
            }
            try await Task.sleep(for: .milliseconds(40))
        } while ContinuousClock.now < deadline
        throw CaptureError.windowGeometryUnavailable
    }
}
