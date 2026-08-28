import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum PNGWriter {
    /// Writes the bitmap as an 8-bit grayscale PNG (black ink on white), optionally magnified.
    public static func write(_ bmp: Bitmap1, to path: String, scale: Int = 1) throws {
        let w = bmp.width * scale, h = bmp.height * scale
        var bytes = [UInt8](repeating: 255, count: w * h)
        for y in 0 ..< h { for x in 0 ..< w where bmp[x / scale, y / scale] != 0 { bytes[y * w + x] = 0 } }
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RasterError.cannotRender
        }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw RasterError.cannotRender }
    }
}
