import Foundation

/// Persisted dots-per-mm for both device axes. X = across the head, Y = along the paper feed.
/// Nominal head pitch is 8 dots/mm (203.2 dpi); the feed axis is whatever the stepper does.
public struct Calibration: Codable, CustomStringConvertible {
    public var dotsPerMmX: Double = 8.0
    public var dotsPerMmY: Double = 8.0
    /// Geometry of the last printed ruler, so `--measured-*` can be evaluated later.
    public var rulerDotsX: Int?
    public var rulerLinesY: Int?
    public var updated: String?

    public init() {}

    public static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("x6h/calibration.json")
    }

    public static func load() -> Calibration {
        guard let data = try? Data(contentsOf: url),
              let c = try? JSONDecoder().decode(Calibration.self, from: data) else { return Calibration() }
        return c
    }

    public func save() throws {
        var c = self
        c.updated = ISO8601DateFormatter().string(from: Date())
        try FileManager.default.createDirectory(at: Calibration.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(c).write(to: Calibration.url)
    }

    public var description: String {
        String(format: "X %.4f dots/mm (%.1f dpi, 384 dots = %.2f mm) · Y %.4f dots/mm (%.1f dpi)%@",
               dotsPerMmX, dotsPerMmX * 25.4, 384 / dotsPerMmX, dotsPerMmY, dotsPerMmY * 25.4,
               updated.map { " · saved \($0)" } ?? " · defaults (never calibrated)")
    }
}
