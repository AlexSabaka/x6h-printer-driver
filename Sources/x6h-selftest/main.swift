import Foundation
import X6HCore

// Minimal assert harness — no XCTest in the Command Line Tools toolchain.
var failures = 0
var checks = 0
func check<T: Equatable>(_ a: T, _ b: T, _ what: String, file: String = #fileID, line: Int = #line) {
    checks += 1
    if a != b { failures += 1; print("FAIL \(what) @\(file):\(line)\n   got:      \(a)\n   expected: \(b)") }
}
func check(_ cond: Bool, _ what: String, file: String = #fileID, line: Int = #line) {
    checks += 1
    if !cond { failures += 1; print("FAIL \(what) @\(file):\(line)") }
}

// CRC8 against sniffed packets (parzivail)
check(CRC8.compute([0x35]), 0x8B, "crc8(35) — 51 78 A4 00 01 00 35 8B FF")
check(CRC8.compute([0x10]), 0x70, "crc8(10) — pause notification")
check(CRC8.compute([0x00]), 0x00, "crc8(00) — resume notification")

// Framing
check(Packet.make(.blackening, [0x35]), [0x51, 0x78, 0xA4, 0x00, 0x01, 0x00, 0x35, 0x8B, 0xFF], "blackening packet")
check(Commands.energy(5000), [0x51, 0x78, 0xAF, 0x00, 0x02, 0x00, 0x88, 0x13, CRC8.compute([0x88, 0x13]), 0xFF], "energy 5000")
check(Commands.feedTail(144).count, 11, "feedTail length")
check([UInt8](hex: "51 78 a3")!, [0x51, 0x78, 0xA3], "hex parsing")

// Parser: fragments, coalescing, garbage, bad CRC
do {
    var parser = PacketParser()
    let pause = [UInt8](hex: "5178AE0101001070FF")!
    let resume = [UInt8](hex: "5178AE0101000000FF")!
    check(parser.feed([0xDE, 0xAD] + Array(pause[0 ..< 4])).count, 0, "partial packet yields nothing")
    let got = parser.feed(Array(pause[4...]) + resume)
    check(got.count, 2, "two packets after completion")
    check(got.first?.cmd, 0xAE, "cmd AE")
    check(got.first?.direction, 1, "direction 1")
    check(got.first?.payload, [0x10], "pause payload")
    check(got.last?.payload, [0x00], "resume payload")
    var bad = pause; bad[7] = 0x00
    check(parser.feed(bad + resume).map { $0.payload }, [[0x00]], "bad CRC skipped, next packet decoded")
}

// Line codecs
check(LineCodec.packLSB([1, 0, 0, 0, 0, 0, 0, 0]), [0x01], "leftmost pixel = LSB")
check(LineCodec.packLSB([0, 0, 0, 0, 0, 0, 0, 1]), [0x80], "8th pixel = MSB")
check(LineCodec.packLSB([UInt8](repeating: 0, count: 384)).count, 48, "384 px → 48 bytes")
check(LineCodec.rle([UInt8](repeating: 0, count: 384)), [0x7F, 0x7F, 0x7F, 0x03], "rle white line")
check(LineCodec.rle([0, 0, 1, 1, 1, 0]), [0x02, 0x83, 0x01], "rle mixed")
check(LineCodec.rle((0 ..< 384).map { UInt8($0 & 1) }).count > 48, "alternating line exceeds raw size")

// Job sequence
do {
    var bmp = Bitmap1(width: 384, height: 3)
    for x in 0 ..< 384 { bmp[x, 1] = UInt8(x & 1) }
    let job = JobBuilder.build(bmp)
    check(job.map { $0[2] }, [0xA4, 0xAF, 0xBE, 0xBD, 0xBF, 0xBF, 0xA2, 0xBF, 0xA1, 0xA3], "job command order")
    let long = JobBuilder.build(Bitmap1(width: 384, height: 399))
    check(long.filter { $0[2] == 0xBD }.count, 3, "speed resent every 200 lines")
}

// Bitmap
do {
    var bmp = Bitmap1(width: 10, height: 5)
    bmp[3, 1] = 1; bmp[7, 4] = 1
    check(bmp.inkBounds.map { [$0.minX, $0.minY, $0.maxX, $0.maxY] }, [3, 1, 7, 4], "ink bounds")
    check(Bitmap1(width: 4, height: 4).inkBounds == nil, "blank bounds nil")
}

print(failures == 0 ? "OK — \(checks) checks passed" : "FAILED — \(failures)/\(checks) checks failed")
exit(failures == 0 ? 0 : 1)
