import Foundation

/// How a rendered gray page becomes a 384-dot strip. Mirrors `RenderOptions` where the two overlap.
public struct PagePolicy {
    public var dotsPerMmX = 8.0             // Calibration
    public var dotsPerMmY = 8.0
    public var dither: DitherMode = .none   // PrintDefaults
    public var gamma = 1.0
    public var threshold = 160
    public var align: Bitmap1.Align = .center
    public var clipToleranceMm = 3.0        // same semantics as RenderOptions: clip up to this with a warning, refuse beyond
    public var trimTrailing = true          // drop blank paper after the last ink row (media-type "continuous")
    public var tailMarginMm = 2.0           // blank kept after the last ink row when trimming

    public init() {}

    public init(calibration: Calibration, defaults: PrintDefaults) {
        dotsPerMmX = calibration.dotsPerMmX
        dotsPerMmY = calibration.dotsPerMmY
        dither = defaults.ditherMode
        gamma = defaults.gamma
        threshold = defaults.threshold
    }
}

public enum PageFit {
    /// Maps `count` input cells onto `round(count · f)` output cells as a partition (every input cell
    /// belongs to exactly one output cell). Skipped when |f − 1| ≤ 0.002.
    static func partition(_ count: Int, _ f: Double) -> [(Int, Int)]? {
        guard count > 0, abs(f - 1) > 0.002 else { return nil }
        let out = max(1, Int((Double(count) * f).rounded()))
        var spans: [(Int, Int)] = []
        spans.reserveCapacity(out)
        var prev = 0
        for j in 0 ..< out {
            let next = j == out - 1 ? count : min(count, Int((Double(j + 1) / f).rounded()))
            let i0 = min(prev, count - 1)
            let i1 = max(i0, min(count - 1, next - 1))
            spans.append((i0, i1))
            prev = max(prev, next)
        }
        return spans
    }

    /// Resample to the device pitch with min-merge: an output cell takes the darkest input cell it covers,
    /// so a one-dot hairline that lands on a dropped row merges into its neighbour instead of vanishing.
    public static func resample(_ lum: [UInt8], width: Int, height: Int, fx: Double, fy: Double) -> (lum: [UInt8], width: Int, height: Int) {
        var cur = lum, w = width, h = height
        if let rows = partition(h, fy) {
            var out = [UInt8](repeating: 255, count: w * rows.count)
            for (j, (i0, i1)) in rows.enumerated() {
                let dst = j * w
                for i in i0 ... i1 {
                    let src = i * w
                    if i == i0 { for x in 0 ..< w { out[dst + x] = cur[src + x] } }
                    else { for x in 0 ..< w where cur[src + x] < out[dst + x] { out[dst + x] = cur[src + x] } }
                }
            }
            cur = out; h = rows.count
        }
        if let cols = partition(w, fx) {
            var out = [UInt8](repeating: 255, count: cols.count * h)
            for y in 0 ..< h {
                let src = y * w, dst = y * cols.count
                for (j, (i0, i1)) in cols.enumerated() {
                    var v = cur[src + i0]
                    if i1 > i0 { for i in (i0 + 1) ... i1 where cur[src + i] < v { v = cur[src + i] } }
                    out[dst + j] = v
                }
            }
            cur = out; w = cols.count
        }
        return (cur, w, h)
    }

    /// Gray page at its dpi → 384-wide `Bitmap1` in printer dots. nil = the page is blank.
    public static func bitmap(_ page: GrayPage, _ p: PagePolicy) throws -> (bitmap: Bitmap1, warnings: [String])? {
        let fx = p.dotsPerMmX / (page.dpiX / 25.4)
        let fy = p.dotsPerMmY / (page.dpiY / 25.4)
        let (lum, w, h) = resample(page.lum, width: page.width, height: page.height, fx: fx, fy: fy)
        var bmp = Dithering.apply(lum, width: w, height: h, mode: p.dither, threshold: p.threshold, gamma: p.gamma)
        guard bmp.inkBounds != nil else { return nil }
        var warnings: [String] = []
        let head = Bitmap1.printerWidth
        if bmp.width > head {
            let overflowMm = Double(bmp.width - head) / p.dotsPerMmX
            guard overflowMm <= p.clipToleranceMm else {
                throw RasterError.tooWide(overflowMm: overflowMm, widthMm: Double(bmp.width) / p.dotsPerMmX,
                                          usableMm: Double(head) / p.dotsPerMmX, cropMm: .zero)
            }
            bmp = bmp.cropped(x: (bmp.width - head) / 2, y: 0, width: head, height: bmp.height)
            warnings.append(String(format: "clipped %.2f mm to fit the %.1f mm head", overflowMm, Double(head) / p.dotsPerMmX))
            guard bmp.inkBounds != nil else { return nil }
        } else if bmp.width < head {
            bmp = bmp.placed(width: head, align: p.align)
        }
        if p.trimTrailing { bmp = trimmed(bmp, tailMarginRows: Int((p.tailMarginMm * p.dotsPerMmY).rounded())) }
        return (bmp, warnings)
    }

    /// Drop the blank rows after the last ink row, keeping `tailMarginRows` of them. Leading rows stay.
    public static func trimmed(_ b: Bitmap1, tailMarginRows: Int) -> Bitmap1 {
        guard let ink = b.inkBounds else { return b }
        let keep = min(b.height, ink.maxY + 1 + max(0, tailMarginRows))
        return keep == b.height ? b : b.cropped(x: 0, y: 0, width: b.width, height: keep)
    }
}
