import Foundation
import CoreGraphics

/// Row-major 1-bit bitmap, one byte per pixel (0 white, 1 black) for simplicity.
public struct Bitmap1 {
    public static let printerWidth = 384

    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, fill: UInt8 = 0) {
        self.width = width
        self.height = height
        self.pixels = [UInt8](repeating: fill, count: width * height)
    }

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height)
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public subscript(x: Int, y: Int) -> UInt8 {
        get { pixels[y * width + x] }
        set { pixels[y * width + x] = newValue }
    }

    public func row(_ y: Int) -> ArraySlice<UInt8> { pixels[y * width ..< (y + 1) * width] }

    public var inkCount: Int { pixels.reduce(0) { $0 + Int($1) } }

    /// Bounding box of black pixels, inclusive, or nil if blank.
    public var inkBounds: (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0 ..< height {
            let base = y * width
            for x in 0 ..< width where pixels[base + x] != 0 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        return maxX >= 0 ? (minX, minY, maxX, maxY) : nil
    }
}

// MARK: - Geometry ops (exact, integer)

public extension Bitmap1 {
    /// Rotate by 0/90/180/270 degrees clockwise.
    func rotated(_ degrees: Int) -> Bitmap1 {
        switch ((degrees % 360) + 360) % 360 {
        case 0: return self
        case 90:
            var out = Bitmap1(width: height, height: width)
            for y in 0 ..< out.height { for x in 0 ..< out.width { out[x, y] = self[y, height - 1 - x] } }
            return out
        case 180:
            var out = Bitmap1(width: width, height: height)
            for y in 0 ..< height { for x in 0 ..< width { out[x, y] = self[width - 1 - x, height - 1 - y] } }
            return out
        case 270:
            var out = Bitmap1(width: height, height: width)
            for y in 0 ..< out.height { for x in 0 ..< out.width { out[x, y] = self[width - 1 - y, x] } }
            return out
        default: preconditionFailure("rotation must be a multiple of 90")
        }
    }

    func cropped(x: Int, y: Int, width w: Int, height h: Int) -> Bitmap1 {
        let x0 = max(0, x), y0 = max(0, y)
        let x1 = min(width, x + w), y1 = min(height, y + h)
        var out = Bitmap1(width: max(0, x1 - x0), height: max(0, y1 - y0))
        for yy in y0 ..< y1 { for xx in x0 ..< x1 { out[xx - x0, yy - y0] = self[xx, yy] } }
        return out
    }

    enum Align { case left, center, right }

    /// Place into a canvas of `width` px (blank padding). Precondition: self.width ≤ width.
    func placed(width canvas: Int, align: Align = .center) -> Bitmap1 {
        precondition(width <= canvas)
        let offset: Int
        switch align {
        case .left: offset = 0
        case .center: offset = (canvas - width) / 2
        case .right: offset = canvas - width
        }
        var out = Bitmap1(width: canvas, height: height)
        for y in 0 ..< height { for x in 0 ..< width { out[x + offset, y] = self[x, y] } }
        return out
    }
}

public extension Bitmap1 {
    /// Blank lines added before and after (along the feed).
    func paddedAlongFeed(_ lines: Int) -> Bitmap1 {
        guard lines > 0 else { return self }
        var out = Bitmap1(width: width, height: height + 2 * lines)
        out.pixels.replaceSubrange(lines * width ..< lines * width + pixels.count, with: pixels)
        return out
    }

    /// 8-bit grayscale CGImage, black ink on white, magnified `scale`×.
    func cgImage(scale: Int = 1) -> CGImage? {
        let s = max(1, scale)
        let w = width * s, h = height * s
        var bytes = [UInt8](repeating: 255, count: w * h)
        for y in 0 ..< h { for x in 0 ..< w where self[x / s, y / s] != 0 { bytes[y * w + x] = 0 } }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
