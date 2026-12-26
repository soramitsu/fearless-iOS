import CoreGraphics
import CoreImage
import Foundation

/// The dark and light modules of one QR code, without a quiet zone.
struct WalletQRCodeMatrix: Equatable {
    /// Modules along one side.
    let count: Int
    private let dark: [Bool]

    /// Level M restores about 15 % of the code and the badge takes about 5 %. Its modules are larger than those
    /// of level Q, so the long SORA codes read from further away.
    init(payload: Data, correctionLevel: String = "M") throws {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else {
            throw WalletQRCodeRenderer.RenderingError.generatorUnavailable
        }
        filter.setValue(payload, forKey: "inputMessage")
        filter.setValue(correctionLevel, forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else {
            throw WalletQRCodeRenderer.RenderingError.payloadNotEncodable
        }

        // The generator draws one pixel per module. Its own margin is cut off here, whatever its width.
        let width = Int(output.extent.width)
        let height = Int(output.extent.height)
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        CIContext(options: [.useSoftwareRenderer: true]).render(
            output,
            toBitmap: &pixels,
            rowBytes: width * 4,
            bounds: output.extent,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        let isDark = { (column: Int, row: Int) in pixels[(row * width + column) * 4] < 128 }
        let rows = (0 ..< height).filter { row in (0 ..< width).contains { isDark($0, row) } }
        let columns = (0 ..< width).filter { column in (0 ..< height).contains { isDark(column, $0) } }
        guard let top = rows.first, let bottom = rows.last, let left = columns.first, let right = columns.last,
              bottom - top == right - left, bottom - top + 1 >= 21 else {
            throw WalletQRCodeRenderer.RenderingError.payloadNotEncodable
        }
        count = bottom - top + 1
        dark = (top ... bottom).flatMap { row in (left ... right).map { isDark($0, row) } }
    }

    /// Outside the code everything is light, as in the quiet zone.
    func isDark(_ column: Int, _ row: Int) -> Bool {
        guard (0 ..< count).contains(column), (0 ..< count).contains(row) else { return false }
        return dark[row * count + column]
    }

    /// The three 7×7 corner squares that scanners look for first.
    func isFinder(_ column: Int, _ row: Int) -> Bool {
        let nearLeft = column < 7, nearTop = row < 7
        return (nearLeft && nearTop) || (nearLeft && row >= count - 7) || (nearTop && column >= count - 7)
    }
}

/// Draws the wallet's QR codes: dark modules joined into round shapes on a white field, lit from the brand
/// badge in the middle. Scanners read the centre of each module and the contrast to the field, so every module
/// keeps its place and size, every colour is far darker than the field, and the quiet zone is part of the image.
struct WalletQRCodeRenderer {
    enum RenderingError: Error {
        case generatorUnavailable
        case payloadNotEncodable
        case bitmapCreationFailed
    }

    enum Layout {
        /// Light modules around the code, the width the QR standard asks for.
        static let quietZone = 4
        /// The badge's diameter as a part of the code's side.
        static let badgeDiameter: CGFloat = 0.18
        /// White between the badge and the nearest module, in modules.
        static let badgeGap: CGFloat = 0.6
        /// A free corner of a module. Half a module would make full circles, which lose more ink and scan worse.
        static let moduleRadius: CGFloat = 0.35
        /// The corner eyes from the outside in, each shape one module inside the last: ring, hole, pupil.
        static let finderRadii: [CGFloat] = [2, 1.2, 0.9]
    }

    /// The glow, from the badge to the corners.
    struct GlowStop {
        let location: CGFloat
        let color: CGColor
    }

    let glow: [GlowStop]
    let field: CGColor

    /// True for modules left out so that the badge has a round clearing of its own.
    static func isCleared(_ column: Int, _ row: Int, count: Int) -> Bool {
        let middle = CGFloat(count) / 2
        let radius = CGFloat(count) * Layout.badgeDiameter / 2 + Layout.badgeGap
        // The nearest point of the module's square, so that no module reaches into the clearing.
        let across = min(max(middle, CGFloat(column)), CGFloat(column + 1)) - middle
        let down = min(max(middle, CGFloat(row)), CGFloat(row + 1)) - middle
        return across * across + down * down < radius * radius
    }

    /// - Parameters:
    ///   - side: the image's side in pixels.
    ///   - badge: a square, round-masked picture. Without one the code is drawn whole.
    func image(for matrix: WalletQRCodeMatrix, side: Int, badge: CGImage?) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ),
              let gradient = CGGradient(
                  colorsSpace: space, colors: glow.map(\.color) as CFArray, locations: glow.map(\.location)
              )
        else {
            throw RenderingError.bitmapCreationFailed
        }
        context.setFillColor(field)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .high

        // One unit is one module, with the origin at the code's top left corner.
        let unit = CGFloat(side) / CGFloat(matrix.count + 2 * Layout.quietZone)
        context.translateBy(x: 0, y: CGFloat(side))
        context.scaleBy(x: unit, y: -unit)
        context.translateBy(x: CGFloat(Layout.quietZone), y: CGFloat(Layout.quietZone))

        let extent = CGFloat(matrix.count)
        let center = CGPoint(x: extent / 2, y: extent / 2)
        context.saveGState()
        context.addPath(Self.path(for: matrix, clearing: badge != nil))
        context.clip(using: .evenOdd)
        context.drawRadialGradient(
            gradient, startCenter: center, startRadius: 0, endCenter: center,
            endRadius: extent / 2 * CGFloat(2).squareRoot(),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        context.restoreGState()

        if let badge {
            let diameter = extent * Layout.badgeDiameter
            context.translateBy(x: center.x, y: center.y)
            context.scaleBy(x: 1, y: -1)
            context.draw(badge, in: CGRect(x: -diameter / 2, y: -diameter / 2, width: diameter, height: diameter))
        }
        guard let image = context.makeImage() else { throw RenderingError.bitmapCreationFailed }
        return image
    }

    /// All dark shapes as one path, so that touching modules join without a seam.
    private static func path(for matrix: WalletQRCodeMatrix, clearing: Bool) -> CGPath {
        let path = CGMutablePath()
        let isDrawn = { (column: Int, row: Int) in
            matrix.isDark(column, row) && !matrix.isFinder(column, row)
                && !(clearing && isCleared(column, row, count: matrix.count))
        }
        for row in 0 ..< matrix.count {
            for column in 0 ..< matrix.count where isDrawn(column, row) {
                addModule(to: path, column: column, row: row, isDrawn: isDrawn)
            }
        }
        let far = CGFloat(matrix.count - 7)
        for origin in [CGPoint(x: 0, y: 0), CGPoint(x: far, y: 0), CGPoint(x: 0, y: far)] {
            let eye = CGRect(origin: origin, size: CGSize(width: 7, height: 7))
            for (inset, radius) in Layout.finderRadii.enumerated() {
                let shape = eye.insetBy(dx: CGFloat(inset), dy: CGFloat(inset))
                path.addRoundedRect(in: shape, cornerWidth: radius, cornerHeight: radius)
            }
        }
        return path
    }

    /// One module's square, with a round corner wherever neither side of that corner touches another module.
    private static func addModule(
        to path: CGMutablePath, column: Int, row: Int, isDrawn: (Int, Int) -> Bool
    ) {
        let above = isDrawn(column, row - 1), below = isDrawn(column, row + 1)
        let left = isDrawn(column - 1, row), right = isDrawn(column + 1, row)
        let square = CGRect(x: column, y: row, width: 1, height: 1)
        let radius = { (isJoined: Bool) in isJoined ? 0 : Layout.moduleRadius }
        let corners = [
            (CGPoint(x: square.maxX, y: square.minY), radius(above || right)),
            (CGPoint(x: square.maxX, y: square.maxY), radius(below || right)),
            (CGPoint(x: square.minX, y: square.maxY), radius(below || left)),
            (CGPoint(x: square.minX, y: square.minY), radius(above || left))
        ]
        path.move(to: CGPoint(x: square.midX, y: square.minY))
        for (index, corner) in corners.enumerated() {
            let next = corners[(index + 1) % corners.count].0
            path.addArc(tangent1End: corner.0, tangent2End: next, radius: corner.1)
        }
        path.closeSubpath()
    }
}
