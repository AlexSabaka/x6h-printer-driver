import Foundation

/// Ready-made host→printer packets.
public enum Commands {
    static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }

    /// 0xA4 — "quality"/blackening, 1 (lightest) … 5 (darkest); TinyPrint default 3.
    public static func blackening(_ level: Int) -> [UInt8] {
        Packet.make(.blackening, [UInt8(0x30 + max(1, min(5, level)))])
    }
    /// 0xAF — thermal head energy. X6h profile: 5000 image, 8000 text.
    public static func energy(_ e: UInt16) -> [UInt8] { Packet.make(.energy, le16(e)) }
    /// 0xBE — 0 image, 1 text.
    public static func printMode(text: Bool) -> [UInt8] { Packet.make(.printMode, [text ? 1 : 0]) }
    /// 0xBD — feed speed divisor; X6h profile 10.
    public static func speed(_ s: UInt8) -> [UInt8] { Packet.make(.speed, [s]) }
    /// 0xA1 — feed N dot-lines (plain form documented by parzivail).
    public static func feed(_ lines: UInt16) -> [UInt8] { Packet.make(.feed, le16(lines)) }
    /// 0xA1 with the trailing 0x11 TinyPrint appends on the post-print tail feed.
    public static func feedTail(_ lines: UInt16) -> [UInt8] { Packet.make(.feed, le16(lines) + [0x11]) }
    /// 0xA0 — retract N dot-lines.
    public static func retract(_ lines: UInt16) -> [UInt8] { Packet.make(.retract, le16(lines)) }
    public static func devState() -> [UInt8] { Packet.make(.devState, [0x00]) }
    public static func devInfo() -> [UInt8] { Packet.make(.devInfo, [0x00]) }
    public static func battery() -> [UInt8] { Packet.make(.battery, [0x00]) }
    public static func deviceID() -> [UInt8] { Packet.make(.deviceID, [0x00]) }
    public static func rawLine(_ packed: [UInt8]) -> [UInt8] { Packet.make(.rawLine, packed) }
    public static func rleLine(_ runs: [UInt8]) -> [UInt8] { Packet.make(.rleLine, runs) }
}

/// Decoded 0xA3 reply (bit meanings from fulda1's cat-printer wiki; unverified on X6h).
public struct DeviceState: CustomStringConvertible {
    public let raw: [UInt8]
    public init(raw: [UInt8]) { self.raw = raw }
    public var flags: UInt8 { raw.first ?? 0 }
    public var noPaper: Bool { flags & 0x01 != 0 }
    public var coverOpen: Bool { flags & 0x02 != 0 }
    public var overheat: Bool { flags & 0x04 != 0 }
    public var lowBattery: Bool { flags & 0x08 != 0 }
    public var busy: Bool { flags & 0x80 != 0 }
    public var ok: Bool { flags & 0x0F == 0 }

    public var description: String {
        var parts: [String] = []
        if noPaper { parts.append("NO PAPER") }
        if coverOpen { parts.append("COVER OPEN") }
        if overheat { parts.append("OVERHEAT") }
        if lowBattery { parts.append("LOW BATTERY") }
        if busy { parts.append("busy") }
        if parts.isEmpty { parts.append("ok") }
        return "\(parts.joined(separator: ", ")) (raw \(raw.hexString))"
    }
}
