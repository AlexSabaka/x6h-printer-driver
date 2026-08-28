import Foundation

/// Calibration pattern, 384 dots across × `lengthLines` along the feed:
/// 2-dot frame, 1 mm ticks (8-dot pitch) along the leading edge, 10 %-of-length ticks along the
/// left edge, a square in the middle (80 dots × lengthLines/10), and a solid corner marking
/// the leading-left corner. Measure the frame's *outer* width and length with calipers.
public enum Ruler {
    public static let widthDots = Bitmap1.printerWidth

    public static func bitmap(lengthLines: Int) -> Bitmap1 {
        let w = widthDots, h = max(40, lengthLines)
        var b = Bitmap1(width: w, height: h)
        func fill(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
            for y in max(0, y0) ..< min(h, y1) { for x in max(0, x0) ..< min(w, x1) { b[x, y] = 1 } }
        }
        // frame
        fill(0, 0, w, 2); fill(0, h - 2, w, h); fill(0, 0, 2, h); fill(w - 2, 0, w, h)
        // across-head ticks every 8 dots (nominal 1 mm), longer at 5/10
        for k in 1 ..< 48 {
            let len = k % 10 == 0 ? 24 : (k % 5 == 0 ? 14 : 6)
            fill(k * 8, 0, k * 8 + 1, len)
            fill(k * 8, h - len, k * 8 + 1, h)
        }
        // along-feed ticks at every 10 % of the length (nominal 10 mm for a 100 mm ruler)
        for k in 1 ..< 10 {
            let y = Int((Double(h) * Double(k) / 10).rounded())
            let len = k == 5 ? 24 : 14
            fill(0, y, len, y + 1)
            fill(w - len, y, w, y + 1)
        }
        // centre square: 80 dots (nominal 10 mm) × 1/10 of the length
        let sq = h / 10
        fill(w / 2 - 40, h / 2 - sq / 2, w / 2 + 40, h / 2 - sq / 2 + sq)
        // orientation triangle at leading-left corner
        for i in 0 ..< 24 { fill(0, i, 24 - i, i + 1) }
        return b
    }
}
