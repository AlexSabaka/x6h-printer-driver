import Foundation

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
