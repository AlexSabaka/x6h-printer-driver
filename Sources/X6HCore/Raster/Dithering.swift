import Foundation

public enum DitherMode: String, CaseIterable {
    case none, fs, bayer4, bayer8
    public var label: String {
        switch self {
        case .none: return "threshold"
        case .fs: return "floyd-steinberg"
        case .bayer4: return "bayer 4x4"
        case .bayer8: return "bayer 8x8"
        }
    }
}

/// 8-bit luminance → 1-bit ink. `gamma` is applied first (lum' = lum^gamma on 0…1):
/// < 1 lightens midtones (compensates thermal dot gain), > 1 darkens.
public enum Dithering {
    static let bayer4: [[Int]] = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
    static let bayer8: [[Int]] = [
        [0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26],
        [12, 44, 4, 36, 14, 46, 6, 38], [60, 28, 52, 20, 62, 30, 54, 22],
        [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25],
        [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21],
    ]

    public static func apply(_ lum: [UInt8], width w: Int, height h: Int, mode: DitherMode,
                             threshold: Int = 160, gamma: Double = 1) -> Bitmap1 {
        var out = Bitmap1(width: w, height: h)
        applyInto(&out, lum, width: w, rect: (0, 0, w, h), mode: mode, threshold: threshold, gamma: gamma)
        return out
    }

    /// Dither one rectangular region of `lum` into `out` (both `width` wide).
    public static func applyInto(_ out: inout Bitmap1, _ lum: [UInt8], width w: Int,
                                 rect: (x: Int, y: Int, w: Int, h: Int), mode: DitherMode,
                                 threshold: Int = 160, gamma: Double = 1) {
        let x0 = rect.x, y0 = rect.y, x1 = min(w, rect.x + rect.w), y1 = min(out.height, rect.y + rect.h)
        guard x1 > x0, y1 > y0 else { return }
        let lut: [Double] = (0 ..< 256).map { gamma == 1 ? Double($0) : 255 * pow(Double($0) / 255, gamma) }
        switch mode {
        case .none:
            for y in y0 ..< y1 { for x in x0 ..< x1 { out[x, y] = lut[Int(lum[y * w + x])] < Double(threshold) ? 1 : 0 } }
        case .bayer4, .bayer8:
            let m = mode == .bayer4 ? bayer4 : bayer8
            let n = m.count, cells = Double(n * n)
            for y in y0 ..< y1 {
                for x in x0 ..< x1 {
                    let t = (Double(m[y % n][x % n]) + 0.5) / cells * 255
                    out[x, y] = lut[Int(lum[y * w + x])] < t ? 1 : 0
                }
            }
        case .fs:
            let rw = x1 - x0, rh = y1 - y0
            var v = [Double](repeating: 0, count: rw * rh)
            for y in 0 ..< rh { for x in 0 ..< rw { v[y * rw + x] = lut[Int(lum[(y0 + y) * w + x0 + x])] } }
            for y in 0 ..< rh {
                for x in 0 ..< rw {
                    let i = y * rw + x
                    let old = v[i]
                    let new: Double = old < 128 ? 0 : 255
                    out[x0 + x, y0 + y] = new == 0 ? 1 : 0
                    let err = old - new
                    if x + 1 < rw { v[i + 1] += err * 7 / 16 }
                    if y + 1 < rh {
                        if x > 0 { v[i + rw - 1] += err * 3 / 16 }
                        v[i + rw] += err * 5 / 16
                        if x + 1 < rw { v[i + rw + 1] += err * 1 / 16 }
                    }
                }
            }
        }
    }
}
