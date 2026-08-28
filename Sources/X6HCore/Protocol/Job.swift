import Foundation

public struct JobOptions {
    public var energy: UInt16 = 5000        // X6h profile (TinyPrint): 5000 image / 8000 text
    public var speed: UInt8 = 10
    public var blackening: Int = 3
    public var tailFeed: UInt16 = 144       // TinyPrint line_eight tail: (post_print_feed_count+1)*48
    public var textMode = false
    public var forceRaw = false             // always 0xA2, never 0xBF
    public var leadingBlankLines = 1        // firmware wants a white first row (parzivail, nazarovmi)
    public init() {}
}

/// Mirrors TinyPrint's `line_eight` job for the X6h:
/// A4 → AF → BE → BD → lines (BF if RLE ≤ 48 B else A2; BD every 200 lines) → A1+11 → A3.
public enum JobBuilder {
    public static func build(_ bmp: Bitmap1, _ o: JobOptions = JobOptions()) -> [[UInt8]] {
        precondition(bmp.width == Bitmap1.printerWidth, "bitmap must be exactly 384 px wide")
        var out: [[UInt8]] = []
        out.append(Commands.blackening(o.blackening))
        out.append(Commands.energy(o.energy))
        out.append(Commands.printMode(text: o.textMode))
        out.append(Commands.speed(o.speed))

        let widthBytes = bmp.width / 8
        var row = 0
        func emit<C: Collection>(_ px: C) where C.Element == UInt8 {
            let runs = o.forceRaw ? [] : LineCodec.rle(px)
            if !o.forceRaw && runs.count <= widthBytes {
                out.append(Commands.rleLine(runs))
            } else {
                out.append(Commands.rawLine(LineCodec.packLSB(px)))
            }
            row += 1
            if row % 200 == 0 { out.append(Commands.speed(o.speed)) }
        }
        let blank = [UInt8](repeating: 0, count: bmp.width)
        for _ in 0 ..< o.leadingBlankLines { emit(blank) }
        for y in 0 ..< bmp.height { emit(bmp.row(y)) }

        out.append(Commands.feedTail(o.tailFeed))
        out.append(Commands.devState())
        return out
    }

    public static func byteCount(_ packets: [[UInt8]]) -> Int { packets.reduce(0) { $0 + $1.count } }
}
