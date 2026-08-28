import Foundation
import CUPS

/// One page of a PWG / Apple (URF) raster stream as 8-bit luminance, 0 = black … 255 = white.
public struct GrayPage {
    public var width: Int
    public var height: Int
    public var lum: [UInt8]          // row-major, width × height, no padding
    public var dpiX: Double
    public var dpiY: Double
    public var index: Int            // 1-based page number in the stream
    public var format = ""           // as decoded, e.g. "8-bit sgray" — for logs

    /// Pixels darker than mid-gray, for a quick "is there anything on it" in logs.
    public var darkCount: Int { lum.reduce(0) { $0 + ($1 < 128 ? 1 : 0) } }

    public init(width: Int, height: Int, lum: [UInt8], dpiX: Double, dpiY: Double, index: Int = 1) {
        precondition(lum.count == width * height)
        self.width = width; self.height = height; self.lum = lum
        self.dpiX = dpiX; self.dpiY = dpiY; self.index = index
    }
}

public enum RasterInputError: Error, CustomStringConvertible {
    case open(String)
    case unsupported(String)
    case shortRead(page: Int, row: Int)
    case write(String)
    public var description: String {
        switch self {
        case .open(let s): return "cannot open raster stream: \(s)"
        case .unsupported(let s): return "unsupported raster format: \(s)"
        case .shortRead(let p, let r): return "truncated raster stream at page \(p), row \(r)"
        case .write(let s): return "cannot write raster stream: \(s)"
        }
    }
}

/// Reads what macOS sends a driverless printer: `image/urf` (UNIRAST) or `image/pwg-raster` (RaS2).
/// libcups detects the sync word and presents both as `cups_page_header2_t`.
public enum RasterInput {
    public static func readPages(path: String, onPage: (GrayPage) throws -> Void) throws {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else { throw RasterInputError.open("\(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        try readPages(fd: fd, onPage: onPage)
    }

    public static func readPages(fd: Int32, onPage: (GrayPage) throws -> Void) throws {
        guard let r = cupsRasterOpen(fd, CUPS_RASTER_READ) else {
            throw RasterInputError.open("not a PWG or Apple raster stream")
        }
        defer { cupsRasterClose(r) }
        var hdr = cups_page_header2_t()
        var index = 0
        while cupsRasterReadHeader2(r, &hdr) != 0 {
            index += 1
            let w = Int(hdr.cupsWidth), h = Int(hdr.cupsHeight)
            let bpl = Int(hdr.cupsBytesPerLine), bpp = Int(hdr.cupsBitsPerPixel)
            let cs = hdr.cupsColorSpace
            let gray = cs == CUPS_CSPACE_W || cs == CUPS_CSPACE_SW      // 0 = black
            let ink = cs == CUPS_CSPACE_K                                // 0 = no ink
            let rgb = (cs == CUPS_CSPACE_RGB || cs == CUPS_CSPACE_SRGB || cs == CUPS_CSPACE_ADOBERGB) && bpp == 24
            guard w > 0, h > 0, bpl > 0,
                  (bpp == 8 && (gray || ink)) || (bpp == 1 && (gray || ink)) || rgb else {
                throw RasterInputError.unsupported("cupsBitsPerPixel=\(bpp) cupsColorSpace=\(cs.rawValue)")
            }
            var lum = [UInt8](repeating: 255, count: w * h)
            var row = [UInt8](repeating: 0, count: bpl)
            for y in 0 ..< h {
                let got = row.withUnsafeMutableBufferPointer { cupsRasterReadPixels(r, $0.baseAddress, UInt32(bpl)) }
                guard got == UInt32(bpl) else { throw RasterInputError.shortRead(page: index, row: y) }
                let base = y * w
                switch (bpp, ink) {
                case (8, false): for x in 0 ..< w { lum[base + x] = row[x] }
                case (8, true):  for x in 0 ..< w { lum[base + x] = 255 - row[x] }
                case (1, _):
                    for x in 0 ..< w {
                        let bit = (row[x >> 3] >> (7 - UInt8(x & 7))) & 1
                        lum[base + x] = (bit == 1) == ink ? 0 : 255      // K: 1 = black; W: 1 = white
                    }
                default:
                    for x in 0 ..< w {
                        let p = x * 3
                        lum[base + x] = UInt8((299 * Int(row[p]) + 587 * Int(row[p + 1]) + 114 * Int(row[p + 2])) / 1000)
                    }
                }
            }
            // PWG cross-feed / feed transforms (-1 = mirrored); cgpdftoraster is not expected to set them.
            if hdr.cupsInteger.1 == 0xFFFF_FFFF {
                for y in 0 ..< h { lum[y * w ..< (y + 1) * w].reverse() }
            }
            if hdr.cupsInteger.2 == 0xFFFF_FFFF {
                var flipped = [UInt8](repeating: 255, count: w * h)
                for y in 0 ..< h { flipped.replaceSubrange((h - 1 - y) * w ..< (h - y) * w, with: lum[y * w ..< (y + 1) * w]) }
                lum = flipped
            }
            var page = GrayPage(width: w, height: h, lum: lum,
                                dpiX: Double(hdr.HWResolution.0), dpiY: Double(hdr.HWResolution.1), index: index)
            page.format = "\(bpp)-bit \(rgb ? "rgb" : ink ? "black" : "gray") (cspace \(cs.rawValue))"
            try onPage(page)
        }
    }

    /// Test helper: write pages as a PWG raster stream, `sgray_8` by default, `black_1` for the page
    /// indices in `oneBitK` (lum < 128 → ink).
    public static func writePWG(_ pages: [GrayPage], to path: String, oneBitK: Set<Int> = []) throws {
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw RasterInputError.write("\(path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        guard let r = cupsRasterOpen(fd, CUPS_RASTER_WRITE_PWG) else { throw RasterInputError.write("cupsRasterOpen failed") }
        defer { cupsRasterClose(r) }
        for (i, page) in pages.enumerated() {
            let k1 = oneBitK.contains(i)
            var hdr = cups_page_header2_t()
            hdr.cupsWidth = UInt32(page.width)
            hdr.cupsHeight = UInt32(page.height)
            hdr.cupsBitsPerColor = k1 ? 1 : 8
            hdr.cupsBitsPerPixel = k1 ? 1 : 8
            hdr.cupsNumColors = 1
            hdr.cupsColorOrder = CUPS_ORDER_CHUNKED
            hdr.cupsColorSpace = k1 ? CUPS_CSPACE_K : CUPS_CSPACE_SW
            hdr.cupsBytesPerLine = UInt32(k1 ? (page.width + 7) / 8 : page.width)
            hdr.HWResolution = (UInt32(page.dpiX.rounded()), UInt32(page.dpiY.rounded()))
            hdr.PageSize = (UInt32(Double(page.width) * 72 / page.dpiX), UInt32(Double(page.height) * 72 / page.dpiY))
            hdr.cupsInteger.0 = UInt32(pages.count)
            guard cupsRasterWriteHeader2(r, &hdr) != 0 else { throw RasterInputError.write("header, page \(i + 1)") }
            var row = [UInt8](repeating: 0, count: Int(hdr.cupsBytesPerLine))
            for y in 0 ..< page.height {
                if k1 {
                    for b in row.indices { row[b] = 0 }
                    for x in 0 ..< page.width where page.lum[y * page.width + x] < 128 { row[x >> 3] |= 0x80 >> UInt8(x & 7) }
                } else {
                    for x in 0 ..< page.width { row[x] = page.lum[y * page.width + x] }
                }
                let n = row.withUnsafeMutableBufferPointer { cupsRasterWritePixels(r, $0.baseAddress, hdr.cupsBytesPerLine) }
                guard n == hdr.cupsBytesPerLine else { throw RasterInputError.write("row \(y), page \(i + 1)") }
            }
        }
    }
}
