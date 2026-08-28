import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum PNGWriter {
    /// Writes the bitmap as an 8-bit grayscale PNG (black ink on white), optionally magnified.
    public static func write(_ bmp: Bitmap1, to path: String, scale: Int = 1) throws {
        guard let img = bmp.cgImage(scale: scale),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw RasterError.cannotRender
        }
        CGImageDestinationAddImage(dest, img, nil)
        guard CGImageDestinationFinalize(dest) else { throw RasterError.cannotRender }
    }
}
