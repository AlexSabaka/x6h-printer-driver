import Foundation
import CoreGraphics
import CoreText

/// Print-quality patterns generated directly in printer dots (384 wide) — independent of the
/// geometry calibration, so what you see is dot-for-dot what the head does.
public enum TestPatterns {
    public static let width = Bitmap1.printerWidth

    // MARK: tone / dithering

    /// For each gamma: label, then per dither mode a 0→100 % gradient bar and eleven patches (0…100 %).
    public static func tone(gammas: [Double] = [1.0, 0.7, 0.5], modes: [DitherMode] = DitherMode.allCases) -> Bitmap1 {
        let labelH = 18, barH = 36, patchH = 26, gap = 6
        let bandH = labelH + barH + 2 + patchH + gap
        let sectionH = 22 + modes.count * bandH + 8
        let h = gammas.count * sectionH
        let w = width
        // luminance canvas: gradient bars and patches are gray, labels are black (drawn later)
        var lum = [UInt8](repeating: 255, count: w * h)
        var out = Bitmap1(width: w, height: h)
        var y = 0
        var labels: [(String, Int, Int, CGFloat)] = []      // text, x, y, px
        for g in gammas {
            labels.append((String(format: "gamma %.2f  (lum^g: <1 lighter, >1 darker)", g), 8, y + 3, 14))
            y += 22
            for m in modes {
                labels.append((m.label, 8, y + 2, 12))
                let barY = y + labelH
                for yy in barY ..< barY + barH {
                    for x in 8 ..< w - 8 { lum[yy * w + x] = UInt8(255 - Int(Double(x - 8) / Double(w - 17) * 255)) }
                }
                let patchY = barY + barH + 2
                let pw = (w - 16) / 11
                for i in 0 ..< 11 {
                    let v = UInt8(255 - i * 255 / 10)
                    for yy in patchY ..< patchY + patchH { for x in (8 + i * pw) ..< (8 + (i + 1) * pw - 1) { lum[yy * w + x] = v } }
                }
                Dithering.applyInto(&out, lum, width: w, rect: (0, barY, w, barH + 2 + patchH), mode: m, threshold: 128, gamma: g)
                y += bandH
            }
            y += 8
        }
        // labels: crisp, thresholded, never dithered
        let text = try? Rasterizer.rasterizeLuminance(width: w, height: h, antialias: false) { ctx in
            for (s, x, ty, px) in labels { drawText(s, x: CGFloat(x), y: CGFloat(ty), px: px, ctx) }
        }
        if let text { for i in 0 ..< w * h where text[i] < 128 { out.pixels[i] = 1 } }
        // frame + rule between gamma sections
        for x in 0 ..< w { out[x, 0] = 1; out[x, h - 1] = 1 }
        return out
    }

    // MARK: energy / blackening detail block

    /// One block: label, solid + 25/50/75 % (Bayer 8) patches + 1-px checker, line ladders in both
    /// directions (1,2,3,4,6,8 dots), checkerboards 1/2/4 px, circles, Menlo text 8–16 px.
    public static func detail(label: String) -> Bitmap1 {
        let w = width, h = 232
        var out = Bitmap1(width: w, height: h)
        func fill(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) {
            for y in max(0, y0) ..< min(h, y1) { for x in max(0, x0) ..< min(w, x1) { out[x, y] = 1 } }
        }
        // row 1 (y 26…86): solid, 25/50/75 % bayer, 1-px checker
        fill(8, 26, 80, 86)
        var lum = [UInt8](repeating: 255, count: w * h)
        for (i, v) in [191, 128, 64].enumerated() {
            for y in 26 ..< 86 { for x in (88 + i * 44) ..< (88 + (i + 1) * 44 - 2) { lum[y * w + x] = UInt8(v) } }
        }
        Dithering.applyInto(&out, lum, width: w, rect: (88, 26, 132, 60), mode: .bayer8, threshold: 128)
        for y in 26 ..< 86 { for x in 224 ..< 280 where (x + y) & 1 == 0 { out[x, y] = 1 } }          // 1-px checker
        for y in 26 ..< 86 { for x in 288 ..< 332 where ((x >> 1) + (y >> 1)) & 1 == 0 { out[x, y] = 1 } }   // 2-px
        for y in 26 ..< 86 { for x in 340 ..< 376 where ((x >> 2) + (y >> 2)) & 1 == 0 { out[x, y] = 1 } }   // 4-px
        // row 2 (y 96…150): horizontal lines (across the head) 1,2,3,4,6,8 dots thick; vertical lines (along feed)
        let widths = [1, 2, 3, 4, 6, 8]
        var yy = 98
        for t in widths { fill(8, yy, 168, yy + t); yy += t + 7 }
        var xx = 184
        for t in widths { fill(xx, 96, xx + t, 150); xx += t + 12 }
        // circles Ø48 dots, 1- and 2-dot strokes
        for (cx, s) in [(312, 1), (352, 2)] {
            let cy = 123, r = 22
            for y in (cy - r - 2) ... (cy + r + 2) {
                for x in (cx - r - 2) ... (cx + r + 2) {
                    let d = (Double(x - cx) * Double(x - cx) + Double(y - cy) * Double(y - cy)).squareRoot()
                    if abs(d - Double(r)) < Double(s) / 2 + 0.01 { out[x, y] = 1 }
                }
            }
            out[cx, cy] = 1
        }
        // text sizes (y 156…228)
        let text = try? Rasterizer.rasterizeLuminance(width: w, height: h, antialias: false) { ctx in
            drawText(label, x: 8, y: 2, px: 20, ctx)
            drawText("1 2 3 4 6 8 dots →", x: 184, y: 150, px: 9, ctx)
            var y: CGFloat = 163
            for px in [8, 10, 12, 16] as [CGFloat] {
                drawText("Menlo \(Int(px))px  The quick brown fox 0123456789", x: 8, y: y, px: px, ctx)
                y += px + 5
            }
        }
        if let text { for i in 0 ..< w * h where text[i] < 128 { out.pixels[i] = 1 } }
        // frame
        fill(0, 0, w, 1); fill(0, h - 1, w, h); fill(0, 0, 1, h); fill(w - 1, 0, w, h)
        return out
    }

    // MARK: text helper (CoreText, y-down context)

    static func drawText(_ s: String, x: CGFloat, y: CGFloat, px: CGFloat, _ ctx: CGContext) {
        let font = CTFontCreateWithName("Menlo" as CFString, px, nil)
        let attr = NSAttributedString(string: s, attributes: [
            kCTFontAttributeName as NSAttributedString.Key: font,
            kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0, alpha: 1),
        ])
        let line = CTLineCreateWithAttributedString(attr)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: x, y: y + CTFontGetAscent(font))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldSmoothFonts(false)
        ctx.setShouldAntialias(false)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
