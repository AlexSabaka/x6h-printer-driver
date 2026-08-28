import Foundation

/// Scanline encoders. A line is `[UInt8]` of 0/1 per pixel, left→right, 1 = black.
public enum LineCodec {
    /// 0xA2 raw form: 8 pixels per byte, leftmost pixel in the least-significant bit.
    public static func packLSB<C: Collection>(_ px: C) -> [UInt8] where C.Element == UInt8 {
        var out = [UInt8](repeating: 0, count: (px.count + 7) / 8)
        for (i, p) in px.enumerated() where p != 0 {
            out[i >> 3] |= UInt8(1 << (i & 7))
        }
        return out
    }

    /// 0xBF form: run bytes `color<<7 | count`, count ≤ 127, runs split as needed.
    public static func rle<C: Collection>(_ px: C) -> [UInt8] where C.Element == UInt8 {
        var out: [UInt8] = []
        guard var prev = px.first else { return out }
        var count = 0
        func flush(_ color: UInt8, _ n: Int) {
            var n = n
            while n > 127 { out.append((color << 7) | 127); n -= 127 }
            if n > 0 { out.append((color << 7) | UInt8(n)) }
        }
        for p in px {
            let c: UInt8 = p != 0 ? 1 : 0
            if c == prev { count += 1 } else { flush(prev, count); prev = c; count = 1 }
        }
        flush(prev, count)
        return out
    }
}
