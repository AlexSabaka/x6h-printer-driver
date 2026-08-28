import Foundation

/// What ippeveprinter tells the print command through the environment (`IPP_<ATTR>` per job attribute,
/// collections serialised as `{name=value name={…}}`).
public struct IPPJob {
    public var contentType: String
    public var copies: Int               // 1…99
    public var collated: Bool
    public var media: String?
    public var mediaType: String?        // "continuous" (trim) / "labels" (full length)
    public var jobName: String?
    public var printQuality: String?

    public init(env: [String: String]) {
        contentType = env["CONTENT_TYPE"] ?? "application/octet-stream"
        copies = min(99, max(1, Int(env["IPP_COPIES"] ?? "") ?? 1))
        collated = env["IPP_MULTIPLE_DOCUMENT_HANDLING"] != "separate-documents-uncollated-copies"
        media = env["IPP_MEDIA"]
        jobName = env["IPP_JOB_NAME"]
        printQuality = env["IPP_PRINT_QUALITY"]
        mediaType = env["IPP_MEDIA_TYPE"] ?? IPPJob.member("media-type", in: env["IPP_MEDIA_COL"])
    }

    /// Page indices in print order for `pages` pages: collated = whole document `copies` times,
    /// uncollated = each page `copies` times.
    public func sequence(pages: Int) -> [Int] {
        guard pages > 0 else { return [] }
        return collated ? (0 ..< copies).flatMap { _ in Array(0 ..< pages) }
                        : (0 ..< pages).flatMap { Array(repeating: $0, count: copies) }
    }

    /// Value of a scalar member inside a serialised collection.
    public static func member(_ name: String, in collection: String?) -> String? {
        guard let s = collection,
              let re = try? NSRegularExpression(pattern: "(?:^|[{ ])" + NSRegularExpression.escapedPattern(for: name) + "=([A-Za-z0-9_.-]+)"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }
}
