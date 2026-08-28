import Foundation
import CoreGraphics

public enum RasterError: Error, CustomStringConvertible {
    case cannotRender
    case blank
    /// `cropMm` is the crop that was attempted (document mm) so callers can still offer "fit width".
    case tooWide(overflowMm: Double, widthMm: Double, usableMm: Double, cropMm: CGRect)
    public var description: String {
        switch self {
        case .cannotRender: return "cannot create render context"
        case .blank: return "nothing to print: document renders blank"
        case .tooWide(let o, let w, let u, _):
            return String(format: "printed area is %.1f mm across but only %.1f mm fit: %.1f mm too wide. Rotate, crop, scale down, or allow clipping.", w, u, o)
        }
    }
}

public struct RenderOptions {
    public enum Crop { case auto, none, rect(x: Double, y: Double, w: Double, h: Double) }   // mm, document space

    public var dotsPerMmX = 8.0          // device X (across head)
    public var dotsPerMmY = 8.0          // device Y (feed)
    public var rotate = 0                // clockwise degrees, multiple of 90
    public var crop: Crop = .auto
    public var threshold = 160           // luminance below → black (AA edges of thin lines survive)
    public var antialias = true
    public var dither = false
    public var clipToleranceMm = 3.0     // silently-with-warning clip up to this; refuse beyond unless forceClip
    public var forceClip = false
    public var align: Bitmap1.Align = .center
    public var scale = 1.0               // 1 = true size; 0.5 = half
    public var marginAcrossMm = 0.0      // blank border on both sides across the head (reduces usable width)
    public var marginFeedMm = 0.0        // blank lines before and after along the feed
    public init() {}

    /// Dots available across the head after margins.
    public var usableWidthDots: Int { max(8, Bitmap1.printerWidth - 2 * Int((marginAcrossMm * dotsPerMmX).rounded())) }
    public var usableWidthMm: Double { Double(usableWidthDots) / dotsPerMmX }
}

public struct RenderResult {
    public var bitmap: Bitmap1                  // 384 wide, ready for JobBuilder
    public var docInkMm: CGRect                 // ink bounding box in document mm
    public var cropMm: CGRect                   // crop actually used, document mm (after any clipping)
    public var printedMm: CGSize                // final area on paper (X across, Y along feed), margins excluded
    public var clippedMm: Double                // how much of the document was cut to fit
    public var warnings: [String]
}

public enum Rasterizer {
    public static func render(_ doc: Document, _ o: RenderOptions) throws -> RenderResult {
        var warnings = doc.warnings
        let swap = (o.rotate / 90) % 2 != 0
        // document-space scales so that after rotation each device axis gets its own dots/mm
        let sx = (swap ? o.dotsPerMmY : o.dotsPerMmX) * o.scale
        let sy = (swap ? o.dotsPerMmX : o.dotsPerMmY) * o.scale
        let wPx = max(1, Int((Double(doc.sizeMm.width) * sx).rounded(.up)))
        let hPx = max(1, Int((Double(doc.sizeMm.height) * sy).rounded(.up)))
        let mmPerDot = 1.0 / min(sx, sy)

        let lum = try rasterizeLuminance(width: wPx, height: hPx, antialias: o.antialias) { ctx in
            ctx.scaleBy(x: sx, y: sy)          // mm → dots
            doc.draw(ctx, mmPerDot)
        }
        var full = o.dither ? floydSteinberg(lum, wPx, hPx) : threshold(lum, wPx, hPx, o.threshold)
        guard let ink = full.inkBounds else { throw RasterError.blank }
        let docInkMm = CGRect(x: Double(ink.minX) / sx, y: Double(ink.minY) / sy,
                              width: Double(ink.maxX - ink.minX + 1) / sx, height: Double(ink.maxY - ink.minY + 1) / sy)

        // crop in document space
        var cx = 0, cy = 0, cw = wPx, ch = hPx
        switch o.crop {
        case .auto: cx = ink.minX; cy = ink.minY; cw = ink.maxX - ink.minX + 1; ch = ink.maxY - ink.minY + 1
        case .none: break
        case .rect(let x, let y, let w, let h):
            cx = Int((x * sx).rounded()); cy = Int((y * sy).rounded())
            cw = Int((w * sx).rounded()); ch = Int((h * sy).rounded())
        }

        // fit across the head; the document axis that ends up across the head is height when rotated
        let usable = o.usableWidthDots
        let acrossPx = swap ? ch : cw
        var clippedMm = 0.0
        if acrossPx > usable {
            let overflow = acrossPx - usable
            clippedMm = Double(overflow) / o.dotsPerMmX
            let widthMm = Double(acrossPx) / o.dotsPerMmX
            guard clippedMm <= o.clipToleranceMm || o.forceClip else {
                throw RasterError.tooWide(overflowMm: clippedMm, widthMm: widthMm, usableMm: o.usableWidthMm,
                                          cropMm: CGRect(x: Double(cx) / sx, y: Double(cy) / sy, width: Double(cw) / sx, height: Double(ch) / sy))
            }
            warnings.append(String(format: "clipped %.2f mm off the document's %@ edge to fit %.1f mm", clippedMm, swap ? "bottom" : "right", o.usableWidthMm))
            if swap { ch -= overflow } else { cw -= overflow }
        }
        let cropMm = CGRect(x: Double(cx) / sx, y: Double(cy) / sy, width: Double(cw) / sx, height: Double(ch) / sy)

        full = full.cropped(x: cx, y: cy, width: cw, height: ch).rotated(o.rotate)
        let printed = CGSize(width: Double(full.width) / o.dotsPerMmX, height: Double(full.height) / o.dotsPerMmY)
        let feedMargin = Int((o.marginFeedMm * o.dotsPerMmY).rounded())
        let placed = full.placed(width: usable, align: o.align)
            .placed(width: Bitmap1.printerWidth, align: .center)
            .paddedAlongFeed(feedMargin)
        return RenderResult(bitmap: placed, docInkMm: docInkMm, cropMm: cropMm, printedMm: printed, clippedMm: clippedMm, warnings: warnings)
    }

    /// On-screen rendering of a page: RGB, anti-aliased, `dotsPerMm` pixels per millimetre.
    public static func renderCGImage(_ doc: Document, dotsPerMm: Double) throws -> CGImage {
        let w = max(1, Int((Double(doc.sizeMm.width) * dotsPerMm).rounded(.up)))
        let h = max(1, Int((Double(doc.sizeMm.height) * dotsPerMm).rounded(.up)))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw RasterError.cannotRender }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: dotsPerMm, y: dotsPerMm)
        doc.draw(ctx, 1.0 / dotsPerMm)
        guard let img = ctx.makeImage() else { throw RasterError.cannotRender }
        return img
    }

    /// White RGBA context (Gray contexts silently fail for NSImage/SVG), flipped to y-down,
    /// returns 8-bit luminance per pixel.
    public static func rasterizeLuminance(width: Int, height: Int, antialias: Bool, draw: (CGContext) -> Void) throws -> [UInt8] {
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
        var lum = [UInt8](repeating: 255, count: width * height)
        let stride = ctx.bytesPerRow
        for y in 0 ..< height {
            for x in 0 ..< width {
                let p = data + y * stride + x * 4
                lum[y * width + x] = UInt8((Int(p[0]) * 299 + Int(p[1]) * 587 + Int(p[2]) * 114) / 1000)
            }
        }
        return lum
    }

    static func threshold(_ lum: [UInt8], _ w: Int, _ h: Int, _ t: Int) -> Bitmap1 {
        Bitmap1(width: w, height: h, pixels: lum.map { Int($0) < t ? 1 : 0 })
    }

    static func floydSteinberg(_ lum: [UInt8], _ w: Int, _ h: Int) -> Bitmap1 {
        var v = lum.map { Double($0) }
        var out = Bitmap1(width: w, height: h)
        for y in 0 ..< h {
            for x in 0 ..< w {
                let i = y * w + x
                let old = v[i]
                let new: Double = old < 128 ? 0 : 255
                out.pixels[i] = new == 0 ? 1 : 0
                let err = old - new
                if x + 1 < w { v[i + 1] += err * 7 / 16 }
                if y + 1 < h {
                    if x > 0 { v[i + w - 1] += err * 3 / 16 }
                    v[i + w] += err * 5 / 16
                    if x + 1 < w { v[i + w + 1] += err * 1 / 16 }
                }
            }
        }
        return out
    }
}
