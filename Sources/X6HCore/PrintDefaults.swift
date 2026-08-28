import Foundation

/// Preferred print settings, shared by the CLI (flag defaults) and the app (initial values).
/// Lives next to calibration.json; chosen from `x6h test tone` / `x6h test energy`.
public struct PrintDefaults: Codable, CustomStringConvertible {
    public var energy = 5000
    public var blackening = 3
    public var speed = 10
    public var tailFeed = 144
    public var dither = "none"          // DitherMode raw value
    public var gamma = 1.0
    public var threshold = 160
    /// System printer: drop the blank paper after the last ink row (nil = yes). Optional so older
    /// settings.json files still decode.
    public var trimTail: Bool?
    public var updated: String?

    public var trimsTail: Bool { trimTail ?? true }

    public init() {}

    public var ditherMode: DitherMode {
        get { DitherMode(rawValue: dither) ?? .none }
        set { dither = newValue.rawValue }
    }

    public static var url: URL { Calibration.url.deletingLastPathComponent().appendingPathComponent("settings.json") }

    public static func load() -> PrintDefaults {
        guard let data = try? Data(contentsOf: url),
              let d = try? JSONDecoder().decode(PrintDefaults.self, from: data) else { return PrintDefaults() }
        return d
    }

    public func save() throws {
        var d = self
        d.updated = ISO8601DateFormatter().string(from: Date())
        try FileManager.default.createDirectory(at: PrintDefaults.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(d).write(to: PrintDefaults.url)
    }

    public var description: String {
        String(format: "energy %d · blackening %d · speed %d · tail feed %d · dither %@ · gamma %.2f · threshold %d · trim %@%@",
               energy, blackening, speed, tailFeed, ditherMode.label, gamma, threshold, trimsTail ? "on" : "off",
               updated.map { " · saved \($0)" } ?? " · built-in defaults")
    }
}
