import Foundation

/// Command IDs of the `51 78` cat-printer protocol as spoken by the X6h (TinyPrint family).
/// Sources: parzivail's BLE sniff, nazarovmi/tinyprint-x6h, Dejniel/TiMini-Print.
public enum Cmd: UInt8 {
    case retract    = 0xA0  // payload: u16le lines
    case feed       = 0xA1  // payload: u16le lines [+ 0x11 in TinyPrint tail feed]
    case rawLine    = 0xA2  // payload: 48 bytes, LSB = leftmost pixel, 1 = black
    case devState   = 0xA3  // payload: 00 → reply with status flags
    case blackening = 0xA4  // payload: 0x31..0x35
    case lattice    = 0xA6
    case devInfo    = 0xA8
    case update     = 0xA9
    case flow       = 0xAE  // printer→host: 0x10 pause, 0x00 resume
    case energy     = 0xAF  // payload: u16le
    case battery    = 0xBA
    case deviceID   = 0xBB
    case speed      = 0xBD  // payload: u8 divisor (smaller = faster)
    case printMode  = 0xBE  // payload: 0 image, 1 text
    case rleLine    = 0xBF  // payload: RLE runs (color<<7 | count≤127)
    case binLZO     = 0xCE
    case grayLZO    = 0xCF
}

/// CRC-8, polynomial 0x07, init 0, no reflection — computed over the payload only.
public enum CRC8 {
    public static let table: [UInt8] = (0..<256).map { i -> UInt8 in
        var c = UInt8(i)
        for _ in 0..<8 { c = (c & 0x80) != 0 ? (c << 1) ^ 0x07 : c << 1 }
        return c
    }

    public static func compute<S: Sequence>(_ bytes: S) -> UInt8 where S.Element == UInt8 {
        var crc: UInt8 = 0
        for b in bytes { crc = table[Int(crc ^ b)] }
        return crc
    }
}

/// `51 78 | CMD | DIR | LEN u16le | payload | CRC8(payload) | FF`
public struct Packet: Equatable, CustomStringConvertible {
    public static let magic: [UInt8] = [0x51, 0x78]

    public var cmd: UInt8
    public var direction: UInt8   // 0 = host→printer, 1 = printer→host
    public var payload: [UInt8]

    public init(cmd: UInt8, direction: UInt8 = 0, payload: [UInt8]) {
        self.cmd = cmd
        self.direction = direction
        self.payload = payload
    }

    public var bytes: [UInt8] {
        var out = Packet.magic
        out.append(cmd)
        out.append(direction)
        out.append(UInt8(payload.count & 0xFF))
        out.append(UInt8((payload.count >> 8) & 0xFF))
        out.append(contentsOf: payload)
        out.append(CRC8.compute(payload))
        out.append(0xFF)
        return out
    }

    public static func make(_ cmd: Cmd, _ payload: [UInt8]) -> [UInt8] {
        Packet(cmd: cmd.rawValue, payload: payload).bytes
    }

    public var name: String { Cmd(rawValue: cmd).map { "\($0)" } ?? String(format: "0x%02X", cmd) }

    public var description: String {
        "\(name) dir=\(direction) payload=\(payload.hexString)"
    }
}

/// Incremental parser for the printer→host notification byte stream.
/// Tolerates fragmentation and coalescing; resyncs on bad CRC/terminator.
public struct PacketParser {
    private var buf: [UInt8] = []

    public init() {}

    public mutating func feed<S: Sequence>(_ data: S) -> [Packet] where S.Element == UInt8 {
        buf.append(contentsOf: data)
        var out: [Packet] = []
        while true {
            guard let start = findMagic() else {
                // keep a possible trailing 0x51
                if let last = buf.last, last == Packet.magic[0] { buf = [last] } else { buf.removeAll() }
                break
            }
            if start > 0 { buf.removeFirst(start) }
            guard buf.count >= 6 else { break }
            let len = Int(buf[4]) | (Int(buf[5]) << 8)
            let total = 6 + len + 2
            guard buf.count >= total else { break }
            let payload = Array(buf[6 ..< 6 + len])
            let crcOK = CRC8.compute(payload) == buf[total - 2]
            let termOK = buf[total - 1] == 0xFF
            if crcOK && termOK {
                out.append(Packet(cmd: buf[2], direction: buf[3], payload: payload))
                buf.removeFirst(total)
            } else {
                buf.removeFirst(1)   // resync
            }
        }
        return out
    }

    private func findMagic() -> Int? {
        guard buf.count >= 2 else { return nil }
        for i in 0 ..< buf.count - 1 where buf[i] == Packet.magic[0] && buf[i + 1] == Packet.magic[1] {
            return i
        }
        return nil
    }
}

public extension Sequence where Element == UInt8 {
    var hexString: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}

public extension Array where Element == UInt8 {
    /// Parses "51 78 A3 00 …" / "5178a300…" / "0x51,0x78" style strings.
    init?(hex: String) {
        let cleaned = hex.replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
            .filter { $0.isHexDigit }
        guard cleaned.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2)
            guard let b = UInt8(cleaned[idx ..< next], radix: 16) else { return nil }
            out.append(b)
            idx = next
        }
        self = out
    }
}
