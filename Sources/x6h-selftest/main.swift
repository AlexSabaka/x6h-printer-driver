import Foundation
import CoreGraphics
import X6HCore

extension RenderOptions { init(rotate90: Bool) { self.init(); rotate = rotate90 ? 90 : 0 } }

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


// Geometry ops
do {
    var b = Bitmap1(width: 3, height: 2)         // row0: 1 0 0 / row1: 0 0 1
    b[0, 0] = 1; b[2, 1] = 1
    let r90 = b.rotated(90)                      // CW: 2 wide × 3 tall; old top-left → new top-right
    check([r90.width, r90.height], [2, 3], "rotate 90 dims")
    check(r90[1, 0], 1, "rotate 90 moves top-left to top-right")
    check(r90[0, 2], 1, "rotate 90 moves bottom-right to bottom-left")
    check(b.rotated(90).rotated(270).pixels, b.pixels, "rotate 90 then 270 is identity")
    check(b.rotated(180).rotated(180).pixels, b.pixels, "rotate 180 twice is identity")
    let c = b.cropped(x: 1, y: 0, width: 2, height: 2)
    check([c.width, c.height, Int(c[1, 1])], [2, 2, 1], "crop")
    let pl = Bitmap1(width: 4, height: 1, pixels: [1, 1, 1, 1]).placed(width: 10, align: .center)
    check(pl.pixels, [0, 0, 0, 1, 1, 1, 1, 0, 0, 0], "placed center")
}

// Ruler
do {
    let r = Ruler.bitmap(lengthLines: 800)
    check([r.width, r.height], [384, 800], "ruler dims")
    check([r[0, 0], r[383, 799], r[383, 0], r[0, 799]], [1, 1, 1, 1], "ruler frame corners")
    check(r[192, 400], 1, "ruler centre square")
    check(r[100, 400], 0, "ruler interior blank")
}

// DXF + rendering on the real test patterns (skipped if not run from the repo root)
let root = FileManager.default.currentDirectoryPath
let dxfPath = root + "/examples/ring-gasket.dxf"
let svgPath = root + "/examples/ring-drill-template.svg"
if FileManager.default.fileExists(atPath: dxfPath) {
    let dxf = try! DXFParser.parse(try! String(contentsOfFile: dxfPath, encoding: .utf8))
    check(dxf.counts["LINE"], 4, "dxf LINE count")
    check(dxf.counts["CIRCLE"], 52, "dxf CIRCLE count")
    check(dxf.bounds.map { [$0.minX, $0.minY, $0.width, $0.height] }, [0, 0, 100, 25], "dxf bounds 100 × 25 mm")
    let doc = dxf.document(strokeMm: 0.2)
    check([doc.sizeMm.width, doc.sizeMm.height], [102, 27], "dxf page = bounds + 1 mm margin")
    var o = RenderOptions(); o.rotate = 90
    let r = try! Rasterizer.render(doc, o)
    check(r.bitmap.width, 384, "dxf rotated fits 384")
    check(abs(r.printedMm.width - 25.2) < 0.4, "dxf printed width ≈ 25.2 mm (got \(r.printedMm.width))")
    check(abs(r.printedMm.height - 100.2) < 0.4, "dxf printed length ≈ 100.2 mm (got \(r.printedMm.height))")
    check(r.clippedMm, 0, "dxf nothing clipped")
    // unrotated: 100 mm across a 48 mm head must refuse
    var o0 = RenderOptions()
    check((try? Rasterizer.render(doc, o0)) == nil, "dxf unrotated refuses (too wide)")
    o0.forceClip = true
    check((try? Rasterizer.render(doc, o0))?.bitmap.width, 384, "dxf unrotated --clip forces fit")
    // unit scaling
    check((try? DXFParser.parse("0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n1\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n0\nLINE\n10\n0\n20\n0\n11\n1\n21\n0\n0\nENDSEC\n0\nEOF\n"))?.bounds?.width == 25.4, "dxf inches → mm")
} else { print("note: examples/ring-gasket.dxf not found (run from the repo root), DXF checks skipped") }

if FileManager.default.fileExists(atPath: svgPath) {
    let doc = try! DocumentLoader.load(path: svgPath)
    check(abs(doc.sizeMm.width - 116) < 0.01 && abs(doc.sizeMm.height - 63) < 0.01, "svg page 116 × 63 mm (got \(doc.sizeMm))")
    var o = RenderOptions(); o.rotate = 90
    let r = try! Rasterizer.render(doc, o)
    check(r.docInkMm.width > 100.1 && r.docInkMm.maxX <= 116.0, "svg ink spans from the frame to the page edge (captions overflow the page) (got \(r.docInkMm))")
    check(abs(r.docInkMm.minX - 7.9) < 0.3, "svg ink starts at x ≈ 7.9 mm (got \(r.docInkMm.minX))")
    check(r.docInkMm.height > 49 && r.docInkMm.height < 51, "svg ink height ≈ 49.8 mm (got \(r.docInkMm.height))")
    check(r.bitmap.width, 384, "svg rotated → 384 wide")
    check(r.clippedMm > 1.0 && r.clippedMm < 3.0, "svg clips ~1.7 mm of captions (got \(r.clippedMm))")
    check(abs(r.printedMm.height - r.docInkMm.width) < 0.01, "svg ink width becomes feed length")
    // the 100 mm bar: a full-length run of black in the rotated bitmap at the bar's row
    var longestRun = 0
    for x in 0 ..< 384 {
        var run = 0, best = 0
        for y in 0 ..< r.bitmap.height { if r.bitmap[x, y] != 0 { run += 1; best = max(best, run) } else { run = 0 } }
        longestRun = max(longestRun, best)
    }
    check(abs(Double(longestRun) / 8.0 - 100.0) < 0.5, "100 mm bar is ≈ 800 dots long (got \(longestRun))")
    // 0.12 mm cross-hair lines must survive: ink count should be well above the bar+frame alone
    check(r.bitmap.inkCount > 6000, "hairlines survive (ink \(r.bitmap.inkCount))")
} else { print("note: examples/ring-drill-template.svg not found (run from the repo root), SVG checks skipped") }


// Scale, margins, cropMm, pageCount
if FileManager.default.fileExists(atPath: dxfPath) {
    let doc = try! DocumentLoader.load(path: dxfPath)
    var o = RenderOptions(); o.rotate = 90; o.scale = 0.5
    let half = try! Rasterizer.render(doc, o)
    check(abs(half.printedMm.width - 12.6) < 0.3 && abs(half.printedMm.height - 50.1) < 0.3, "scale 0.5 halves printed size (got \(half.printedMm))")
    check(abs(half.cropMm.width - 100.3) < 0.3, "cropMm stays in document mm under scale (got \(half.cropMm))")
    var m = RenderOptions(); m.rotate = 90; m.marginFeedMm = 5
    let padded = try! Rasterizer.render(doc, m)
    let plain = try! Rasterizer.render(doc, RenderOptions.init(rotate90: true))
    check(padded.bitmap.height, plain.bitmap.height + 80, "feed margin 5 mm adds 40 lines each side")
    check(padded.bitmap.row(0).allSatisfy { $0 == 0 } && padded.bitmap.row(padded.bitmap.height - 1).allSatisfy { $0 == 0 }, "feed margins are blank")
    var a = RenderOptions(); a.rotate = 90; a.marginAcrossMm = 12       // usable 24 mm < 25.2 mm ink → clip 1.2 mm
    let narrow = try! Rasterizer.render(doc, a)
    check(narrow.bitmap.width, 384, "across margin keeps the 384 canvas")
    check(abs(narrow.printedMm.width - 24.0) < 0.15 && narrow.clippedMm > 1.0 && narrow.clippedMm < 1.5, "across margin shrinks usable width and clips (got \(narrow.printedMm.width), clipped \(narrow.clippedMm))")
    check((0 ..< 96).allSatisfy { narrow.bitmap[$0, narrow.bitmap.height / 2] == 0 }, "left across-margin is blank")
    let auto = try! Rasterizer.render(doc, RenderOptions.init(rotate90: true))
    check(auto.cropMm == auto.docInkMm, "auto crop reports the ink bbox")
    check(doc.pageCount, 1, "dxf pageCount 1")
    check(narrow.bitmap.cgImage() != nil, "bitmap → CGImage")
}
do {
    // two-page PDF generated on the fly
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("x6h-selftest-\(getpid()).pdf")
    var box = CGRect(x: 0, y: 0, width: 200, height: 100)
    let ctx = CGContext(tmp as CFURL, mediaBox: &box, nil)!
    for _ in 0 ..< 2 { ctx.beginPDFPage(nil); ctx.setFillColor(CGColor(gray: 0, alpha: 1)); ctx.fill(CGRect(x: 10, y: 10, width: 50, height: 20)); ctx.endPDFPage() }
    ctx.closePDF()
    let d1 = try! DocumentLoader.load(path: tmp.path, page: 2)
    check(d1.pageCount, 2, "pdf pageCount 2")
    check(abs(d1.sizeMm.width - 70.56) < 0.01, "pdf 200 pt = 70.56 mm")
    let r = try! Rasterizer.render(d1, RenderOptions())
    check(abs(r.docInkMm.width - 17.64) < 0.2 && abs(r.docInkMm.minY - (100 - 30) * 25.4 / 72) < 0.2, "pdf y-up flipped correctly (ink \(r.docInkMm))")
    check((try? DocumentLoader.load(path: tmp.path, page: 3)) == nil, "pdf page 3 of 2 refused")
    check((try? Rasterizer.renderCGImage(d1, dotsPerMm: 4))?.width, 283, "renderCGImage size")
    try? FileManager.default.removeItem(at: tmp)
}


// Dithering + test patterns
do {
    let w = 64, h = 64
    let mid = [UInt8](repeating: 128, count: w * h)
    for m in [DitherMode.fs, .bayer4, .bayer8] {
        let cov = Double(Dithering.apply(mid, width: w, height: h, mode: m).inkCount) / Double(w * h)
        check(abs(cov - 0.5) < 0.03, "\(m.rawValue) 50 % gray → ~50 % ink (got \(cov))")
    }
    check(Dithering.apply(mid, width: w, height: h, mode: .none, threshold: 128).inkCount, 0, "threshold 128 leaves lum 128 white")
    check(Dithering.apply(mid, width: w, height: h, mode: .none, threshold: 129).inkCount, w * h, "threshold 129 makes lum 128 black")
    let light = Double(Dithering.apply(mid, width: w, height: h, mode: .bayer8, gamma: 0.5).inkCount) / Double(w * h)
    check(light < 0.35, "gamma 0.5 lightens midtones (ink \(light))")
    let tone = TestPatterns.tone()
    check(tone.width, 384, "tone pattern width")
    check(tone.height > 900 && tone.inkCount > 50_000, "tone pattern has content (\(tone.height) lines, ink \(tone.inkCount))")
    let det = TestPatterns.detail(label: "E 5000 B 3")
    check([det.width, det.height], [384, 232], "detail block dims")
    check(det[40, 50], 1, "detail solid block is black")
    check(det[8, 98] == 1 && det[8, 99] == 0, "1-dot line is exactly one dot")
    check(det.inkCount > 8000 && det.inkCount < 60_000, "detail block ink plausible (\(det.inkCount))")
    check((0 ..< 384).contains { det[$0, 10] == 1 }, "label text rendered")
}


do {
    var d = PrintDefaults()
    d.ditherMode = .bayer4; d.gamma = 0.6
    let data = try! JSONEncoder().encode(d)
    let back = try! JSONDecoder().decode(PrintDefaults.self, from: data)
    check(back.ditherMode == .bayer4 && back.gamma == 0.6 && back.energy == 5000, "PrintDefaults JSON round trip")
    check(PrintDefaults.url.lastPathComponent, "settings.json", "settings live next to calibration.json")
    let legacy = try! JSONDecoder().decode(PrintDefaults.self, from: Data("{\"energy\":8000,\"blackening\":3,\"speed\":10,\"tailFeed\":144,\"dither\":\"fs\",\"gamma\":0.6,\"threshold\":160}".utf8))
    check(legacy.trimTail == nil && legacy.trimsTail && legacy.energy == 8000, "settings.json without trimTail still decodes, trim defaults on")
    var t = PrintDefaults(); t.trimTail = false
    check(try! JSONDecoder().decode(PrintDefaults.self, from: try! JSONEncoder().encode(t)).trimsTail == false, "trimTail false round-trips")
    check(PrintDefaults.url.deletingLastPathComponent(), Calibration.url.deletingLastPathComponent(), "same directory as calibration")
}


// System-printer path: raster in → 384-dot strip (PageFit), PWG/URF decoding (RasterInput), IPP env (IPPJob)
do {
    // resample: 384 × 400, one black row at y = 200; fy 0.995 drops 2 rows but keeps the hairline (min-merge)
    let w = 384, h = 400
    var lum = [UInt8](repeating: 255, count: w * h)
    for x in 0 ..< w { lum[200 * w + x] = 0 }
    let r = PageFit.resample(lum, width: w, height: h, fx: 1, fy: 0.995)
    check([r.width, r.height], [384, 398], "resample fy 0.995: 400 → 398 rows")
    let blackRows = (0 ..< r.height).filter { y in (0 ..< r.width).allSatisfy { r.lum[y * r.width + $0] == 0 } }
    check(blackRows.count, 1, "hairline survives row dropping (rows \(blackRows))")
    check(r.lum.filter { $0 == 0 }.count, 384, "no extra ink after resampling")
    let same = PageFit.resample(lum, width: w, height: h, fx: 1, fy: 1)
    check(same.lum == lum && same.height == h, "fy 1 is identity")
    let wide = PageFit.resample(lum, width: w, height: h, fx: 1.0062, fy: 1)
    check(wide.width, 386, "fx 1.0062: 384 → 386 columns")
    check(wide.lum.filter { $0 == 0 }.count, 386, "widened hairline row stays a full row")

    // fit: dpi equal to the head pitch → no resampling; placement / clipping / refusal / blank / trim
    var pol = PagePolicy()
    pol.dotsPerMmX = 203 / 25.4; pol.dotsPerMmY = 203 / 25.4; pol.trimTrailing = false
    func page(_ pw: Int, _ ph: Int, ink: [(Int, Int)]) -> GrayPage {
        var l = [UInt8](repeating: 255, count: pw * ph)
        for (x, y) in ink { l[y * pw + x] = 0 }
        return GrayPage(width: pw, height: ph, lum: l, dpiX: 203, dpiY: 203)
    }
    let narrow = try! PageFit.bitmap(page(200, 10, ink: [(0, 0)]), pol)!
    check([narrow.bitmap.width, narrow.bitmap.height, Int(narrow.bitmap[92, 0])], [384, 10, 1], "200-px page centered at x = 92")
    let slightly = try! PageFit.bitmap(page(400, 10, ink: [(8, 0), (391, 0)]), pol)!
    check([slightly.bitmap.width, slightly.warnings.count, Int(slightly.bitmap[0, 0]), Int(slightly.bitmap[383, 0])], [384, 1, 1, 1], "400-px page clipped symmetrically with one warning")
    check((try? PageFit.bitmap(page(1678, 10, ink: [(0, 0)]), pol)) == nil, "A4-wide raster (1678 px) refused")
    check(try! PageFit.bitmap(page(384, 10, ink: []), pol) == nil, "blank page → nil")
    pol.trimTrailing = true
    let long = try! PageFit.bitmap(page(384, 800, ink: (0 ..< 240).map { (5, $0) }), pol)!
    check(long.bitmap.height, 240 + Int((2 * pol.dotsPerMmY).rounded()), "trailing blank trimmed to last ink + 2 mm (got \(long.bitmap.height))")
    check(try! PageFit.bitmap(page(384, 800, ink: [(5, 100)]), pol)!.bitmap.height, 101 + Int((2 * pol.dotsPerMmY).rounded()), "leading blank rows are kept")

    // PWG round trip through libcups: sgray_8 page + black_1 page
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("x6h-selftest-\(getpid()).pwg").path
    let p1 = page(10, 4, ink: [(3, 1)])
    let p2 = page(16, 2, ink: [(9, 1)])
    try! RasterInput.writePWG([p1, p2], to: tmp, oneBitK: [1])
    var pages: [GrayPage] = []
    try! RasterInput.readPages(path: tmp) { pages.append($0) }
    check(pages.count, 2, "pwg: two pages read back")
    check(pages.map { [$0.width, $0.height, Int($0.dpiX), Int($0.dpiY), $0.index] }, [[10, 4, 203, 203, 1], [16, 2, 203, 203, 2]], "pwg: page geometry")
    check(pages.first?.lum == p1.lum, "pwg: sgray_8 page identical")
    check(pages.last?.lum == p2.lum, "pwg: black_1 page decoded with 1 = ink, MSB first")
    try? FileManager.default.removeItem(atPath: tmp)
    check((try? RasterInput.readPages(path: svgPath) { _ in }) == nil, "non-raster file refused")

    // IPPJob from the environment ippeveprinter builds
    let j = IPPJob(env: ["CONTENT_TYPE": "image/urf", "IPP_COPIES": "250",
                         "IPP_MEDIA_COL": "{media-size={x-dimension=4800 y-dimension=10000} media-type=labels media-source=main}"])
    check([j.contentType, j.mediaType ?? "-", String(j.copies), String(j.collated)], ["image/urf", "labels", "99", "true"], "IPPJob parses type, media-type, clamps copies")
    let j2 = IPPJob(env: ["IPP_MULTIPLE_DOCUMENT_HANDLING": "separate-documents-uncollated-copies"])
    check([j2.copies, j2.collated ? 1 : 0, j2.mediaType == nil ? 1 : 0], [1, 0, 1], "IPPJob defaults")
    check(IPPJob.member("media-type", in: "{media-size-name=custom_x6h-100mm_48x100mm media-type=continuous}"), "continuous", "member after a hyphenated value")
    check(IPPJob(env: ["IPP_MEDIA_TYPE": "labels"]).mediaType, "labels", "IPP_MEDIA_TYPE wins when present")
    let c3 = IPPJob(env: ["IPP_COPIES": "3"])
    check(c3.sequence(pages: 2), [0, 1, 0, 1, 0, 1], "collated copies: document repeated")
    let u2 = IPPJob(env: ["IPP_COPIES": "2", "IPP_MULTIPLE_DOCUMENT_HANDLING": "separate-documents-uncollated-copies"])
    check(u2.sequence(pages: 3), [0, 0, 1, 1, 2, 2], "uncollated copies: each page repeated")
    check(IPPJob(env: [:]).sequence(pages: 0), [], "no pages → no blocks")

    // the attribute file: every fixed size appears in all three media attributes, ranges present
    let conf = IPPDriver.conf
    for mm in IPPDriver.fixedLengthsMm {
        check(conf.components(separatedBy: "custom_x6h-\(mm)mm_48x\(mm)mm").count - 1 >= 2, "conf lists 48x\(mm) in media-supported and media-col-database")
    }
    check(conf.contains("rangeOfInteger y-dimension 2000-100000") && conf.contains("media-default custom_x6h-100mm_48x100mm"), "conf has the custom range and the 100 mm default")
    check(IPPDriver.arguments(conf: "c", command: "k").contains("-D") && !IPPDriver.arguments(conf: "c", command: "k").contains("-f"), "ippeveprinter args: -D set, no -f with -a")
}

print(failures == 0 ? "OK — \(checks) checks passed" : "FAILED — \(failures)/\(checks) checks failed")
exit(failures == 0 ? 0 : 1)
