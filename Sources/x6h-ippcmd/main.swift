// ippeveprinter print command: `x6h-ippcmd <spool-file>` with the job in IPP_* env vars.
// Reads the URF / PWG raster macOS rendered at 203 dpi, fits it to the head, prints over BLE,
// and reports on stderr (STATE: / ERROR: / INFO: / ATTR:) — see `man ippeveprinter`.
import Foundation
import X6HCore

func emit(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }
func fail(_ message: String, state: String? = nil) -> Never {
    if let s = state { emit("STATE: +\(s)") }
    emit("ERROR: \(message)")
    exit(1)
}

let env = ProcessInfo.processInfo.environment
let debug = env["X6H_IPPCMD_DEBUG"] == "1"
if debug {
    for (k, v) in env.sorted(by: { $0.key < $1.key }) where k.hasPrefix("IPP_") || ["CONTENT_TYPE", "DEVICE_URI", "OUTPUT_TYPE"].contains(k) {
        emit("DEBUG: \(k)=\(v)")
    }
}
let job = IPPJob(env: env)

// The document: argv[1] from ippeveprinter; stdin as a fallback for hand testing.
var path: String
if CommandLine.arguments.count > 1 {
    path = CommandLine.arguments[1]
} else {
    path = NSTemporaryDirectory() + "x6h-ippcmd-\(getpid()).raster"
    guard FileManager.default.createFile(atPath: path, contents: FileHandle.standardInput.readDataToEndOfFile()) else { fail("cannot spool stdin") }
}

let cal = Calibration.load()
let defaults = PrintDefaults.load()
var policy = PagePolicy(calibration: cal, defaults: defaults)
policy.trimTrailing = job.mediaType != "labels"
emit(String(format: "INFO: x6h-ippcmd %@ %@ copies=%d cal X %.4f Y %.4f dots/mm %@ γ %.2f%@",
            job.jobName ?? "-", job.contentType, job.copies, cal.dotsPerMmX, cal.dotsPerMmY,
            defaults.ditherMode.label, defaults.gamma, policy.trimTrailing ? "" : " (labels: full length)"))

switch job.contentType {
case "image/urf", "image/pwg-raster", "application/octet-stream": break
default: fail("unsupported document format \(job.contentType) — the X6h queue accepts image/urf and image/pwg-raster")
}

var strips: [Bitmap1] = []
var pageCount = 0
do {
    try RasterInput.readPages(path: path) { page in
        pageCount += 1
        if debug { emit(String(format: "DEBUG: page %d: %d × %d px @ %.0f × %.0f dpi, %@, %d dark px", page.index, page.width, page.height, page.dpiX, page.dpiY, page.format, page.darkCount)) }
        if let (bmp, warnings) = try PageFit.bitmap(page, policy) {
            strips.append(bmp)
            for w in warnings { emit("INFO: page \(page.index): \(w)") }
            if debug { emit("DEBUG: page \(page.index): \(bmp.width) × \(bmp.height) dots after fit") }
        } else {
            emit("INFO: page \(page.index) is blank, skipped")
        }
    }
} catch RasterError.tooWide(_, let widthMm, let usableMm, _) {
    fail(String(format: "page is %.1f mm across; the head is %.1f mm — choose an X6h 48 mm paper size", widthMm, usableMm))
} catch {
    fail("cannot read \(job.contentType): \(error)")
}

if strips.isEmpty {
    emit(pageCount == 0 ? "INFO: nothing to print (empty document)" : "INFO: nothing to print (all pages blank)")
    exit(0)
}
if job.copies > 1 { emit("INFO: copies=\(job.copies) not supported yet, printing once") }

var jo = JobOptions()
jo.energy = UInt16(clamping: defaults.energy)
jo.speed = UInt8(clamping: defaults.speed)
jo.blackening = defaults.blackening
let blocks: [[[UInt8]]] = strips.enumerated().map { i, bmp in
    var o = jo
    o.tailFeed = i == strips.count - 1 ? UInt16(clamping: defaults.tailFeed) : 8
    return JobBuilder.build(bmp, o)
}
emit("ATTR: job-impressions=\(strips.count)")
emit("INFO: printing \(strips.count) page(s), \(strips.map { $0.height }.reduce(0, +)) lines")

let printer = BLEPrinter()
printer.log = { emit("DEBUG: [ble] \($0)") }
var lastPct = -1
do {
    try await PrintSession.run(blocks, target: nil, connectTimeout: 15, powerOnTimeout: 20, printer: printer,
                               log: { emit("INFO: \($0)") },
                               progress: { p in
                                   let pct = Int(p.fraction * 100)
                                   if pct / 25 != lastPct / 25 { emit("INFO: page \(p.block)/\(p.blocks) \(pct)%"); lastPct = pct }
                               },
                               completed: { n, _ in emit("ATTR: job-impressions-completed=\(n)") })
    emit("STATE: -media-needed,cover-open,other")
    exit(0)
} catch PrintSessionError.notReady(let st, _) {
    fail("printer not ready: \(st)", state: st.noPaper ? "media-needed" : st.coverOpen ? "cover-open" : "other")
} catch BLEError.unauthorized {
    fail("Bluetooth not authorized for x6h (System Settings › Privacy & Security › Bluetooth)", state: "other")
} catch {
    fail("printer not found — is it switched on and not held by the phone? (\(error))", state: "other")
}
