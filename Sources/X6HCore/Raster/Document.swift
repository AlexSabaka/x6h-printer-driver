import Foundation
import AppKit
import CoreGraphics

/// A page that can draw itself into a CGContext whose user space is **millimetres, y-down,
/// origin at the page's top-left**. `mmPerDot` is the device pixel size, for minimum line widths.
public struct Document {
    public let kind: String
    public let sizeMm: CGSize
    public let pageCount: Int
    public let warnings: [String]
    public let draw: (CGContext, _ mmPerDot: Double) -> Void

    public init(kind: String, sizeMm: CGSize, pageCount: Int = 1, warnings: [String] = [], draw: @escaping (CGContext, Double) -> Void) {
        self.kind = kind; self.sizeMm = sizeMm; self.pageCount = pageCount; self.warnings = warnings; self.draw = draw
    }
}

public enum DocumentError: Error, CustomStringConvertible {
    case unreadable(String)
    case badPage(Int)
    public var description: String {
        switch self {
        case .unreadable(let p): return "cannot read \(p)"
        case .badPage(let n): return "no such page \(n)"
        }
    }
}

public enum DocumentLoader {
    static let mmPerPt = 25.4 / 72.0

    /// - widthMm: overrides the physical width for raster inputs (else DPI metadata, 72 dpi fallback).
    /// - strokeMm: line width for DXF (which has no line widths of its own).
    public static func load(path: String, page: Int = 1, widthMm: Double? = nil, strokeMm: Double = 0.2) throws -> Document {
        switch (path as NSString).pathExtension.lowercased() {
        case "pdf": return try loadPDF(path: path, page: page)
        case "dxf": return try loadDXF(path: path, strokeMm: strokeMm)
        default: return try loadNSImage(path: path, widthMm: widthMm)
        }
    }

    /// SVG (CoreSVG), PNG, JPEG, TIFF, HEIC… Vector formats stay vector until rasterized.
    public static func loadNSImage(path: String, widthMm: Double?) throws -> Document {
        guard let img = NSImage(contentsOfFile: path), img.size.width > 0, img.size.height > 0 else {
            throw DocumentError.unreadable(path)
        }
        let isVector = img.representations.contains { !($0 is NSBitmapImageRep) }
        var w = Double(img.size.width) * mmPerPt   // NSImage.size is in points (DPI-aware for bitmaps)
        var h = Double(img.size.height) * mmPerPt
        var warnings: [String] = []
        if let wmm = widthMm {
            h = wmm * h / w; w = wmm
        } else if !isVector {
            let rep = img.representations.first as? NSBitmapImageRep
            let dpi = rep.map { Double($0.pixelsWide) / (Double($0.size.width) / 72.0) } ?? 72
            warnings.append(String(format: "raster input: %.0f dpi metadata → %.1f × %.1f mm (override with --width-mm)", dpi, w, h))
        }
        let kind = isVector ? "vector (\((path as NSString).pathExtension))" : "raster"
        return Document(kind: kind, sizeMm: CGSize(width: w, height: h), warnings: warnings) { ctx, _ in
            let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            img.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .sourceOver,
                     fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none])
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    public static func loadPDF(path: String, page: Int) throws -> Document {
        guard let doc = CGPDFDocument(URL(fileURLWithPath: path) as CFURL) else { throw DocumentError.unreadable(path) }
        guard let pg = doc.page(at: page) else { throw DocumentError.badPage(page) }
        let box = pg.getBoxRect(.cropBox)
        let w = Double(box.width) * mmPerPt, h = Double(box.height) * mmPerPt
        return Document(kind: "pdf page \(page)/\(doc.numberOfPages)", sizeMm: CGSize(width: w, height: h), pageCount: doc.numberOfPages) { ctx, _ in
            ctx.saveGState()
            ctx.scaleBy(x: mmPerPt, y: mmPerPt)            // pt → mm
            ctx.translateBy(x: 0, y: box.height)           // PDF is y-up
            ctx.scaleBy(x: 1, y: -1)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            ctx.drawPDFPage(pg)
            ctx.restoreGState()
        }
    }

    public static let supportedExtensions = ["pdf", "svg", "dxf", "png", "jpg", "jpeg", "tif", "tiff", "gif", "bmp", "heic", "webp"]

    public static func loadDXF(path: String, strokeMm: Double) throws -> Document {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) ?? String(contentsOfFile: path, encoding: .isoLatin1) else {
            throw DocumentError.unreadable(path)
        }
        let dxf = try DXFParser.parse(text)
        return dxf.document(strokeMm: strokeMm)
    }
}
