import Foundation
import AppKit
import CoreGraphics

public enum RasterError: Error, CustomStringConvertible {
    case cannotLoad(String)
    case cannotRender
    public var description: String {
        switch self {
        case .cannotLoad(let p): return "cannot load image: \(p)"
        case .cannotRender: return "cannot create render context"
        }
    }
}

/// Phase A loader: any NSImage-readable raster (PNG/JPG/…) → 384-wide 1-bit bitmap.
/// Scales to 384 px wide (nearest-neighbour), thresholds luminance. Phase B replaces this
/// with the mm-accurate pipeline.
public enum Rasterizer {
    public static func loadBitmap(path: String, threshold: Int = 128, invert: Bool = false) throws -> Bitmap1 {
        guard let img = NSImage(contentsOfFile: path) else { throw RasterError.cannotLoad(path) }
        var proposed = NSRect(origin: .zero, size: img.size)
        guard let cg = img.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            throw RasterError.cannotLoad(path)
        }
        let w = Bitmap1.printerWidth
        let h = max(1, Int((Double(cg.height) * Double(w) / Double(cg.width)).rounded()))
        return try rasterize(width: w, height: h, threshold: threshold, invert: invert) { ctx in
            ctx.interpolationQuality = .none
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    /// Draws into a white RGBA context (Gray contexts silently fail for NSImage/SVG) and thresholds.
    /// Context is flipped so `draw` sees y-down coordinates (row 0 = top = printed first).
    public static func rasterize(width: Int, height: Int, threshold: Int = 128, invert: Bool = false,
                                 antialias: Bool = false, draw: (CGContext) -> Void) throws -> Bitmap1 {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw RasterError.cannotRender
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setShouldAntialias(antialias)
        ctx.setAllowsAntialiasing(antialias)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx)
        guard let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw RasterError.cannotRender }
        var bmp = Bitmap1(width: width, height: height)
        let stride = ctx.bytesPerRow
        for y in 0 ..< height {
            for x in 0 ..< width {
                let p = data + y * stride + x * 4
                let lum = (Int(p[0]) * 299 + Int(p[1]) * 587 + Int(p[2]) * 114) / 1000
                let black = lum < threshold
                bmp[x, y] = (black != invert) ? 1 : 0
            }
        }
        return bmp
    }
}
