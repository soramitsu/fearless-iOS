import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum WebsiteQRCode {
    private static let maxFileDimension = 4096

    private static func detect(_ handler: VNImageRequestHandler) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try handler.perform([request])
        return request.results?.compactMap(\.payloadStringValue) ?? []
    }

    /// Inspect only QR codes and let the selected connection protocol validate their contents.
    public static func payloads(in image: CGImage) throws -> [String] {
        let codes = try detect(VNImageRequestHandler(cgImage: image))
        guard codes.isEmpty else { return codes }
        // Vision's encoded-image reader can resolve dense QR codes missed by its CGImage reader.
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return [] }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { return [] }
        return try detect(VNImageRequestHandler(data: data as Data))
    }

    public static func payloads(file: URL) throws -> [String] {
        let accessed = file.startAccessingSecurityScopedResource()
        defer { if accessed { file.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw CocoaError(.fileReadCorruptFile) }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        if let width = properties?[kCGImagePropertyPixelWidth] as? Int,
           let height = properties?[kCGImagePropertyPixelHeight] as? Int, max(width, height) <= maxFileDimension,
           let codes = try? detect(VNImageRequestHandler(url: file)), !codes.isEmpty {
            return codes
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxFileDimension
        ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return try payloads(in: image)
    }
}
