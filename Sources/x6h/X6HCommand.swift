import Foundation
import ArgumentParser
import X6HCore

func eprint(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

struct DeviceOptions: ParsableArguments {
    @Option(name: [.short, .long], help: "Printer name prefix or UUID (default: first X6h-* found).")
    var device: String?
    @Option(name: .long, help: "Seconds to look for / connect to the printer.")
    var timeout: Double = 10
    @Flag(name: [.short, .long], help: "Log BLE events to stderr.")
    var verbose = false

    func makePrinter() -> BLEPrinter {
        let p = BLEPrinter()
        if verbose { p.log = { eprint("[ble] \($0)") } }
        return p
    }

    func connected() async throws -> BLEPrinter {
        let p = makePrinter()
        try await p.connect(target: device, timeout: timeout)
        return p
    }
}

@main
struct X6H: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "x6h",
        abstract: "Native macOS driver for the X6h BLE thermal printer (384-dot, '51 78' protocol).",
        subcommands: [Scan.self, Status.self, Feed.self, Print.self, Calibrate.self, Test.self, Defaults.self, Raw.self]
    )
}

struct Scan: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List nearby printers.")
    @Option(help: "Scan duration in seconds.") var seconds: Double = 5
    @Flag(help: "Show every BLE peripheral, not only X6h-looking ones.") var all = false
    @Flag(name: [.short, .long]) var verbose = false

    func run() async throws {
        let p = BLEPrinter()
        if verbose { p.log = { eprint("[ble] \($0)") } }
        eprint("scanning \(Int(seconds)) s…")
        let list = try await p.scan(duration: seconds, all: all)
        if list.isEmpty { print("no printers found (is it powered on? not connected to the phone?)") }
        for d in list { print(d) }
    }
}

struct Status: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Query device state / info / battery.")
    @OptionGroup var dev: DeviceOptions

    func run() async throws {
        let p = try await dev.connected()
        defer { p.disconnect() }
        let st = try await p.query(Commands.devState())
        print("state:   \(DeviceState(raw: st.payload))")
        for (label, pkt) in [("info:    ", Commands.devInfo()), ("battery: ", Commands.battery()), ("id:      ", Commands.deviceID())] {
            do {
                let r = try await p.query(pkt, timeout: 1.5)
                let text = String(bytes: r.payload, encoding: .ascii).flatMap { s in
                    s.allSatisfy { $0.isASCII && !$0.isNewline && $0 != "\0" } ? " \"\(s)\"" : nil
                } ?? ""
                print("\(label)\(r.payload.hexString)\(text)")
            } catch {
                print("\(label)(no reply)")
            }
        }
    }
}

struct Feed: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Feed (or retract, if negative) N dot-lines (nominal 8 lines = 1 mm).")
    @OptionGroup var dev: DeviceOptions
    @Argument(help: "Lines to feed; negative retracts.") var lines: Int

    func run() async throws {
        let p = try await dev.connected()
        defer { p.disconnect() }
        let n = UInt16(clamping: abs(lines))
        try await p.send([lines < 0 ? Commands.retract(n) : Commands.feed(n)])
        _ = try? await p.waitIdle(timeout: 10)
    }
}

struct PrintOptions: ParsableArguments {
    @Option(help: "Head energy (0xAF). Default from `x6h defaults`.") var energy: Int?
    @Option(help: "Feed speed divisor (0xBD), smaller = faster.") var speed: Int?
    @Option(help: "Blackening 1…5 (0xA4).") var blackening: Int?
    @Option(help: "Tail feed in dot-lines after the image.") var feed: Int?
    @Flag(help: "Use text mode (0xBE 01).") var text = false
    @Flag(help: "Send every line as raw 0xA2 (no RLE).") var rawLines = false
    @Flag(help: "Build the job but do not connect; print a summary.") var dryRun = false
    @Flag(help: "With --dry-run: dump all packets as hex.") var hex = false

    let defaults = PrintDefaults.load()
    var resolvedEnergy: Int { energy ?? defaults.energy }
    var resolvedSpeed: Int { speed ?? defaults.speed }
    var resolvedBlackening: Int { blackening ?? defaults.blackening }
    var resolvedFeed: Int { feed ?? defaults.tailFeed }

    var jobOptions: JobOptions {
        var o = JobOptions()
        o.energy = UInt16(clamping: resolvedEnergy)
        o.speed = UInt8(clamping: resolvedSpeed)
        o.blackening = resolvedBlackening
        o.tailFeed = UInt16(clamping: resolvedFeed)
        o.textMode = text
        o.forceRaw = rawLines
        return o
    }
}

struct RenderFlags: ParsableArguments {
    @Option(help: "Rotate clockwise: 0, 90, 180, 270.") var rotate: Int = 0
    @Option(help: "'auto' (ink bounding box), 'none' (whole page), or 'x,y,w,h' in mm (document space).") var crop: String = "auto"
    @Option(name: .customLong("width-mm"), help: "Physical width for raster inputs (else DPI metadata).") var widthMm: Double?
    @Option(help: "PDF page number.") var page: Int = 1
    @Option(name: .customLong("stroke-mm"), help: "Line width for DXF input.") var strokeMm: Double = 0.2
    @Option(help: "Luminance below this is black (0…255). Default from `x6h defaults`.") var threshold: Int?
    @Flag(name: .customLong("no-antialias"), help: "Render without anti-aliasing.") var noAntialias = false
    @Option(help: "none (threshold), fs (Floyd–Steinberg), bayer4, bayer8. Default from `x6h defaults`.") var dither: String?
    @Option(help: "Gamma before threshold/dither: < 1 lighter midtones (dot gain), > 1 darker. Default from `x6h defaults`.") var gamma: Double?
    @Flag(help: "Allow clipping more than 3 mm to fit the 48 mm head.") var clip = false
    @Option(help: "left, center, right — placement across the paper.") var align: String = "center"
    @Option(help: "Scale factor: 1 = true size, 0.5 = half.") var scale: Double = 1.0
    @Option(name: .customLong("margin-across"), help: "Blank border on both sides across the head, mm.") var marginAcross: Double = 0
    @Option(name: .customLong("margin-feed"), help: "Blank lines before and after along the feed, mm.") var marginFeed: Double = 0
    @Option(name: .customLong("dpmm-x"), help: "Override calibration: dots per mm across the head.") var dpmmX: Double?
    @Option(name: .customLong("dpmm-y"), help: "Override calibration: dots per mm along the feed.") var dpmmY: Double?
    @Option(name: .customLong("dpi-x"), help: "Same as --dpmm-x, in dpi.") var dpiX: Double?
    @Option(name: .customLong("dpi-y"), help: "Same as --dpmm-y, in dpi.") var dpiY: Double?
    @Option(help: "Write the final 384-wide bitmap as PNG (works with --dry-run).") var preview: String?
    @Option(name: .customLong("preview-scale"), help: "Magnify the preview N×.") var previewScale: Int = 1

    func renderOptions(_ cal: Calibration, _ d: PrintDefaults = PrintDefaults.load()) throws -> RenderOptions {
        var o = RenderOptions()
        o.dotsPerMmX = dpmmX ?? dpiX.map { $0 / 25.4 } ?? cal.dotsPerMmX
        o.dotsPerMmY = dpmmY ?? dpiY.map { $0 / 25.4 } ?? cal.dotsPerMmY
        guard rotate % 90 == 0 else { throw ValidationError("--rotate must be a multiple of 90") }
        o.rotate = rotate
        switch crop.lowercased() {
        case "auto": o.crop = .auto
        case "none": o.crop = .none
        default:
            let v = crop.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard v.count == 4 else { throw ValidationError("--crop must be auto, none, or x,y,w,h (mm)") }
            o.crop = .rect(x: v[0], y: v[1], w: v[2], h: v[3])
        }
        o.threshold = threshold ?? d.threshold
        o.antialias = !noAntialias
        guard let mode = DitherMode(rawValue: (dither ?? d.dither).lowercased()) else { throw ValidationError("--dither must be none, fs, bayer4 or bayer8") }
        o.dither = mode
        let g = gamma ?? d.gamma
        guard g > 0 else { throw ValidationError("--gamma must be positive") }
        o.gamma = g
        o.forceClip = clip
        guard scale > 0 else { throw ValidationError("--scale must be positive") }
        o.scale = scale
        o.marginAcrossMm = max(0, marginAcross)
        o.marginFeedMm = max(0, marginFeed)
        switch align.lowercased() {
        case "left": o.align = .left
        case "right": o.align = .right
        case "center", "centre": o.align = .center
        default: throw ValidationError("--align must be left, center or right")
        }
        return o
    }
}

struct Print: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print SVG / PDF / DXF / PNG at true 100 % scale (uses stored calibration).")
    @OptionGroup var dev: DeviceOptions
    @OptionGroup var opts: PrintOptions
    @OptionGroup var render: RenderFlags
    @Argument(help: "File to print.") var file: String

    func run() async throws {
        let cal = Calibration.load()
        let ro = try render.renderOptions(cal)
        let doc = try DocumentLoader.load(path: file, page: render.page, widthMm: render.widthMm, strokeMm: render.strokeMm)
        let r = try Rasterizer.render(doc, ro)
        let job = JobBuilder.build(r.bitmap, opts.jobOptions)

        eprint(String(format: "source:  %@  %@  %.1f × %.1f mm", (file as NSString).lastPathComponent, doc.kind, doc.sizeMm.width, doc.sizeMm.height))
        eprint(String(format: "ink:     x %.1f–%.1f  y %.1f–%.1f mm  (%.1f × %.1f mm)", r.docInkMm.minX, r.docInkMm.maxX, r.docInkMm.minY, r.docInkMm.maxY, r.docInkMm.width, r.docInkMm.height))
        eprint(String(format: "scale:   X %.4f  Y %.4f dots/mm%@", ro.dotsPerMmX, ro.dotsPerMmY, cal.updated == nil && render.dpmmX == nil && render.dpmmY == nil && render.dpiX == nil && render.dpiY == nil ? "  (defaults — run `x6h calibrate`)" : ""))
        eprint(String(format: "output:  %d × %d dots → %.2f × %.2f mm on paper (scale %.3g), rotate %d, tail feed %d lines", r.bitmap.width, r.bitmap.height, r.printedMm.width, r.printedMm.height, ro.scale, ro.rotate, opts.resolvedFeed))
        eprint(String(format: "tone:    %@, gamma %.2f, threshold %d · energy %d, blackening %d, speed %d", ro.dither.label, ro.gamma, ro.threshold, opts.resolvedEnergy, opts.resolvedBlackening, opts.resolvedSpeed))
        eprint("job:     \(job.count) packets, \(JobBuilder.byteCount(job)) bytes")
        for w in r.warnings { eprint("warning: \(w)") }
        if let p = render.preview {
            try PNGWriter.write(r.bitmap, to: p, scale: max(1, render.previewScale))
            eprint("preview: \(p)")
        }
        try await sendJob(job, dev: dev, opts: opts)
    }
}

struct Calibrate: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print a ruler, then store measured dots/mm for both axes.", discussion: """
    1. `x6h calibrate` prints a frame 384 dots across × 100 mm nominal along the feed.
    2. Measure the frame's OUTER width and length with calipers.
    3. `x6h calibrate --measured-x 47.9 --measured-y 152.3` stores the corrected dots/mm.
    Repeat once to confirm. `--show` prints the current values, `--reset` restores 8.0/8.0.
    """)
    @OptionGroup var dev: DeviceOptions
    @OptionGroup var opts: PrintOptions
    @Option(name: .customLong("length-mm"), help: "Nominal ruler length along the feed.") var lengthMm: Double = 100
    @Option(name: .customLong("measured-x"), help: "Measured outer width of the last ruler, mm.") var measuredX: Double?
    @Option(name: .customLong("measured-y"), help: "Measured outer length of the last ruler, mm.") var measuredY: Double?
    @Option(name: .customLong("ruler-lines"), help: "Line count of the ruler you measured (default: the last one printed).") var rulerLines: Int?
    @Option(name: .customLong("set-x"), help: "Directly set dots/mm across the head.") var setX: Double?
    @Option(name: .customLong("set-y"), help: "Directly set dots/mm along the feed.") var setY: Double?
    @Flag(help: "Show stored calibration.") var show = false
    @Flag(help: "Reset to nominal 8.0 dots/mm on both axes.") var reset = false
    @Option(help: "Write the ruler bitmap as PNG.") var preview: String?

    func run() async throws {
        var cal = Calibration.load()
        if reset { cal = Calibration(); try cal.save(); print("reset → \(Calibration.load())"); return }
        if show { print(cal); print("file: \(Calibration.url.path)"); return }

        var changed = false
        if let mx = measuredX {
            let dots = cal.rulerDotsX ?? Ruler.widthDots
            cal.dotsPerMmX = Double(dots) / mx; changed = true
            print(String(format: "X: %d dots measured %.2f mm → %.4f dots/mm", dots, mx, cal.dotsPerMmX))
        }
        if let my = measuredY {
            guard let lines = rulerLines ?? cal.rulerLinesY else { throw ValidationError("no ruler has been printed yet — run `x6h calibrate` first, or pass --ruler-lines N") }
            cal.dotsPerMmY = Double(lines) / my; changed = true
            print(String(format: "Y: %d lines measured %.2f mm → %.4f dots/mm", lines, my, cal.dotsPerMmY))
        }
        if let x = setX { cal.dotsPerMmX = x; changed = true }
        if let y = setY { cal.dotsPerMmY = y; changed = true }
        if changed { try cal.save(); print("saved → \(Calibration.load())"); return }

        let lines = Int((lengthMm * cal.dotsPerMmY).rounded())
        let bmp = Ruler.bitmap(lengthLines: lines)
        let job = JobBuilder.build(bmp, opts.jobOptions)
        eprint(String(format: "ruler: %d dots × %d lines (nominal %.1f × %.1f mm at current calibration)", bmp.width, bmp.height, Double(bmp.width) / cal.dotsPerMmX, Double(lines) / cal.dotsPerMmY))
        if let p = preview { try PNGWriter.write(bmp, to: p); eprint("preview: \(p)") }
        if !opts.dryRun {
            // remember the geometry first: a lost completion reply must not lose the line count
            cal.rulerDotsX = bmp.width; cal.rulerLinesY = lines
            try cal.save()
        }
        try await sendJob(job, dev: dev, opts: opts)
        if !opts.dryRun {
            print("Measure the OUTER frame with calipers, then: x6h calibrate --measured-x <mm> --measured-y <mm>")
        }
    }
}

/// A3 right after (re)connecting is occasionally ignored while the printer finishes its previous job.
func queryState(_ p: BLEPrinter, retries: Int = 4) async throws -> DeviceState {
    var lastError: Error = BLEError.timeout("no reply to 0xA3")
    for attempt in 1 ... retries {
        do { return DeviceState(raw: try await p.query(Commands.devState(), timeout: 2).payload) } catch {
            lastError = error
            if attempt < retries { try? await Task.sleep(nanoseconds: 700_000_000) }
        }
    }
    throw lastError
}

func sendJob(_ job: [[UInt8]], dev: DeviceOptions, opts: PrintOptions) async throws {
    if opts.dryRun {
        if opts.hex { for pk in job { print(pk.hexString) } }
        print("dry run: \(job.count) packets, \(JobBuilder.byteCount(job)) bytes — nothing sent")
        return
    }
    let p = try await dev.connected()
    defer { p.disconnect() }
    let st = try await queryState(p)
    eprint("printer state: \(st)")
    if !st.ok { throw ValidationError("printer not ready: \(st)") }
    let t0 = Date()
    let mark = p.replyCount
    var lastPct = -1
    try await p.send(job) { done, total in
        let pct = done * 100 / total
        if pct / 10 != lastPct / 10 { eprint("  \(pct)%"); lastPct = pct }
    }
    eprint("sent in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, printing…")
    // The job ends with 0xA3; its reply comes back once the printer has worked through the buffer.
    let budget = 20.0 + Double(job.count) * 0.05
    do {
        let r = try await p.waitForReply(cmd: Cmd.devState.rawValue, after: mark, timeout: budget)
        eprint("done in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s: \(DeviceState(raw: r.payload))")
    } catch {
        eprint("warning: no completion reply within \(Int(budget)) s — the printer may still be finishing; job was fully sent")
    }
    try? await Task.sleep(nanoseconds: 300_000_000)
}

struct Raw: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Send a raw command (research helper) and print replies for a while.")
    @OptionGroup var dev: DeviceOptions
    @Option(help: "Command id, e.g. A8.") var cmd: String
    @Option(help: "Payload hex, e.g. '00'.") var payload: String = "00"
    @Option(help: "Seconds to listen for replies.") var listen: Double = 2

    func run() async throws {
        guard let c = UInt8(cmd.replacingOccurrences(of: "0x", with: ""), radix: 16),
              let pl = [UInt8](hex: payload) else { throw ValidationError("bad hex") }
        let pkt = Packet(cmd: c, payload: pl).bytes
        let p = try await dev.connected()
        defer { p.disconnect() }
        p.log = { eprint("[ble] \($0)") }
        print("tx: \(pkt.hexString)")
        try await p.sendBytes(pkt)
        try await Task.sleep(nanoseconds: UInt64(listen * 1e9))
        for r in p.lastReplies { print("rx: \(r)  raw=\(r.bytes.hexString)") }
    }
}

struct Test: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print-quality test patterns (dot-exact, independent of geometry calibration).",
                                                    subcommands: [Tone.self, Energy.self])

    struct Tone: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Gradient + gray patches per dither mode, one section per gamma → pick --dither/--gamma.")
        @OptionGroup var dev: DeviceOptions
        @OptionGroup var opts: PrintOptions
        @Option(help: "Comma-separated gammas, one section each.") var gammas: String = "1.0,0.7,0.5"
        @Option(help: "Comma-separated dither modes.") var modes: String = "none,fs,bayer4,bayer8"
        @Option(help: "Write the pattern as PNG.") var preview: String?

        func run() async throws {
            let gs = gammas.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            let ms = modes.split(separator: ",").compactMap { DitherMode(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }
            guard !gs.isEmpty, !ms.isEmpty else { throw ValidationError("bad --gammas / --modes") }
            let bmp = TestPatterns.tone(gammas: gs, modes: ms)
            if let p = preview { try PNGWriter.write(bmp, to: p); eprint("preview: \(p)") }
            let job = JobBuilder.build(bmp, opts.jobOptions)
            eprint("tone test: \(bmp.height) lines, gammas \(gs), modes \(ms.map { $0.rawValue })")
            try await sendJob(job, dev: dev, opts: opts)
        }
    }

    struct Energy: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "One labelled detail block per energy × blackening combination.")
        @OptionGroup var dev: DeviceOptions
        @OptionGroup var opts: PrintOptions
        @Option(help: "Comma-separated 0xAF energies.") var energies: String = "3000,4500,6000,8000,10000"
        @Option(help: "Comma-separated blackening levels 1…5.") var blackenings: String = "3"
        @Option(help: "Write the first block as PNG.") var preview: String?

        func run() async throws {
            let es = energies.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let bs = blackenings.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard !es.isEmpty, !bs.isEmpty else { throw ValidationError("bad --energies / --blackenings") }
            var jobs: [[[UInt8]]] = []
            var combos: [(Int, Int)] = []
            for b in bs { for e in es { combos.append((e, b)) } }
            for (i, (e, b)) in combos.enumerated() {
                let bmp = TestPatterns.detail(label: "E \(e)  B \(b)  S \(opts.resolvedSpeed)")
                if i == 0, let p = preview { try PNGWriter.write(bmp, to: p); eprint("preview: \(p)") }
                var jo = opts.jobOptions
                jo.energy = UInt16(clamping: e); jo.blackening = b
                jo.tailFeed = i == combos.count - 1 ? jo.tailFeed : 8
                jobs.append(JobBuilder.build(bmp, jo))
            }
            eprint("energy sweep: \(combos.count) blocks × \(TestPatterns.detail(label: "").height) lines")
            try await sendJobs(jobs, dev: dev, opts: opts)
        }
    }
}

/// Several jobs on one connection, each waited for its own trailing A3.
func sendJobs(_ jobs: [[[UInt8]]], dev: DeviceOptions, opts: PrintOptions) async throws {
    if opts.dryRun {
        for (i, j) in jobs.enumerated() { print("dry run job \(i + 1): \(j.count) packets, \(JobBuilder.byteCount(j)) bytes\(opts.hex ? "\n" + j.map { $0.hexString }.joined(separator: "\n") : "")") }
        return
    }
    let p = try await dev.connected()
    defer { p.disconnect() }
    for (i, job) in jobs.enumerated() {
        if i == 0 {
            let st = try await queryState(p)
            eprint("printer state: \(st)")
            if !st.ok { throw ValidationError("printer not ready: \(st)") }
        } else if let st = try? await queryState(p, retries: 2), !st.ok {
            throw ValidationError("printer not ready before block \(i + 1): \(st)")
        }
        let mark = p.replyCount
        try await p.send(job)
        let budget = 20.0 + Double(job.count) * 0.05
        if (try? await p.waitForReply(cmd: Cmd.devState.rawValue, after: mark, timeout: budget)) == nil {
            eprint("warning: block \(i + 1): no completion reply within \(Int(budget)) s")
        }
        eprint("block \(i + 1)/\(jobs.count) done")
    }
    try? await Task.sleep(nanoseconds: 300_000_000)
}

struct Defaults: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show or set preferred print settings (shared with the app; stored next to calibration.json).")
    @Option(help: "Head energy (0xAF).") var energy: Int?
    @Option(help: "Blackening 1…5.") var blackening: Int?
    @Option(help: "Feed speed divisor.") var speed: Int?
    @Option(help: "Tail feed lines.") var feed: Int?
    @Option(help: "none, fs, bayer4, bayer8.") var dither: String?
    @Option(help: "Gamma (< 1 lighter midtones).") var gamma: Double?
    @Option(help: "Threshold 0…255 for dither none.") var threshold: Int?
    @Flag(help: "Reset to built-in defaults.") var reset = false

    func run() throws {
        var d = reset ? PrintDefaults() : PrintDefaults.load()
        var changed = reset
        if let v = energy { d.energy = max(1, min(65535, v)); changed = true }
        if let v = blackening { d.blackening = max(1, min(5, v)); changed = true }
        if let v = speed { d.speed = max(1, min(255, v)); changed = true }
        if let v = feed { d.tailFeed = max(0, min(2000, v)); changed = true }
        if let v = dither {
            guard let m = DitherMode(rawValue: v.lowercased()) else { throw ValidationError("--dither must be none, fs, bayer4 or bayer8") }
            d.ditherMode = m; changed = true
        }
        if let v = gamma { guard v > 0 else { throw ValidationError("--gamma must be positive") }; d.gamma = v; changed = true }
        if let v = threshold { d.threshold = max(1, min(254, v)); changed = true }
        if changed { try d.save(); print("saved → \(PrintDefaults.load())") } else { print(d) }
        print("file: \(PrintDefaults.url.path)")
    }
}
