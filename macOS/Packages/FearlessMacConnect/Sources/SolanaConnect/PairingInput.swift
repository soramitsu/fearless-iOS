import FearlessWalletConnect
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import Vision

public enum PairingInputError: LocalizedError {
    case link, image, missing, multiple, expired

    public var errorDescription: String? {
        switch self {
        case .link: "Use a WalletConnect v2 pairing link from the website’s Connect Wallet menu."
        case .image: "This image could not be opened."
        case .missing: "No WalletConnect QR code was found. Show the entire code or paste its pairing link."
        case .multiple: "There are multiple pairing codes. Choose an image with only the website you want to connect."
        case .expired: "This code expired. Open a new WalletConnect QR code on the website."
        }
    }
}

public enum PairingInput {
    /// A keyless link wakes the wallet to display a request in an existing session.
    public static func link(_ input: String, now: Date = Date()) throws -> String? {
        var raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= 8192 else { throw PairingInputError.link }
        if ["fearless://", "fearless://wc"].contains(raw.lowercased()) { return nil }
        if raw.lowercased().hasPrefix("fearless://wc?uri=") {
            guard let decoded = String(raw.dropFirst("fearless://wc?uri=".count)).removingPercentEncoding else {
                throw PairingInputError.link
            }
            raw = decoded
        }
        guard raw.prefix(3).lowercased() == "wc:" else { throw PairingInputError.link }
        raw = "wc:" + raw.dropFirst(3)
        let wake = raw.dropFirst(3).split(separator: "@", omittingEmptySubsequences: false)
        if wake.count == 2, wake[0].utf8.count == 64,
           wake[0].utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
           wake[1] == "2" { return nil }
        // Foundation's percentEncodedQuery setter requires valid percent escapes.
        guard raw.utf8.allSatisfy({ $0 >= 33 && $0 < 127 }), raw.removingPercentEncoding != nil,
              let parts = URLComponents(string: raw), parts.fragment == nil,
              let query = raw.firstIndex(of: "?"), parts.percentEncodedQuery == String(raw[raw.index(after: query)...]),
              let parsed = try? WalletConnectURI(uriString: raw) else { throw PairingInputError.link }
        if let expiry = parsed.expiryTimestamp, Double(expiry) <= now.timeIntervalSince1970 {
            throw PairingInputError.expired
        }
        return parsed.absoluteString
    }

    /// Read a single frame at native scale, capped for large Retina displays.
    public static func qr(from filter: SCContentFilter) async throws -> String {
        let config = SCStreamConfiguration()
        let width = filter.contentRect.width * CGFloat(filter.pointPixelScale)
        let height = filter.contentRect.height * CGFloat(filter.pointPixelScale)
        let scale = min(1, 4096 / max(width, height, 1))
        config.width = max(Int(width * scale), 1)
        config.height = max(Int(height * scale), 1)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try Task.checkCancellation()
        return try qr(in: image)
    }

    public static func qr(in image: CGImage) throws -> String {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        let values = request.results?.compactMap(\.payloadStringValue) ?? []
        var links = Set<String>()
        var failure = PairingInputError.missing
        for value in values {
            do {
                if let link = try link(value) { links.insert(link) }
            } catch PairingInputError.expired { failure = .expired }
            catch { continue }
        }
        guard !links.isEmpty else { throw failure }
        guard links.count == 1, let link = links.first else { throw PairingInputError.multiple }
        return link
    }

    public static func qr(file: URL) throws -> String {
        let accessed = file.startAccessingSecurityScopedResource()
        defer { if accessed { file.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 4096
              ] as CFDictionary) else { throw PairingInputError.image }
        return try qr(in: image)
    }
}
