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
        subcommands: [Scan.self, Status.self, Feed.self, Print.self, Raw.self]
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
    @Option(help: "Head energy (0xAF). X6h TinyPrint default 5000; text uses 8000.") var energy: Int = 5000
    @Option(help: "Feed speed divisor (0xBD), smaller = faster.") var speed: Int = 10
    @Option(help: "Blackening 1…5 (0xA4).") var blackening: Int = 3
    @Option(help: "Tail feed in dot-lines after the image.") var feed: Int = 144
    @Flag(help: "Use text mode (0xBE 01).") var text = false
    @Flag(help: "Send every line as raw 0xA2 (no RLE).") var rawLines = false
    @Flag(help: "Build the job but do not connect; print a summary.") var dryRun = false
    @Flag(help: "With --dry-run: dump all packets as hex.") var hex = false

    var jobOptions: JobOptions {
        var o = JobOptions()
        o.energy = UInt16(clamping: energy)
        o.speed = UInt8(clamping: speed)
        o.blackening = blackening
        o.tailFeed = UInt16(clamping: feed)
        o.textMode = text
        o.forceRaw = rawLines
        return o
    }
}

struct Print: AsyncParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print a raster image (Phase A: scaled to 384 px wide, thresholded).")
    @OptionGroup var dev: DeviceOptions
    @OptionGroup var opts: PrintOptions
    @Option(help: "Luminance threshold 0…255; below = black.") var threshold: Int = 128
    @Flag(help: "Invert black/white.") var invert = false
    @Argument(help: "PNG/JPG/… file.") var file: String

    func run() async throws {
        let bmp = try Rasterizer.loadBitmap(path: file, threshold: threshold, invert: invert)
        let job = JobBuilder.build(bmp, opts.jobOptions)
        eprint("bitmap \(bmp.width)×\(bmp.height) px, ink \(bmp.inkCount) px → \(job.count) packets, \(JobBuilder.byteCount(job)) bytes")
        try await sendJob(job, dev: dev, opts: opts)
    }
}

func sendJob(_ job: [[UInt8]], dev: DeviceOptions, opts: PrintOptions) async throws {
    if opts.dryRun {
        if opts.hex { for pk in job { print(pk.hexString) } }
        print("dry run: \(job.count) packets, \(JobBuilder.byteCount(job)) bytes — nothing sent")
        return
    }
    let p = try await dev.connected()
    defer { p.disconnect() }
    let st = DeviceState(raw: try await p.query(Commands.devState()).payload)
    eprint("printer state: \(st)")
    if !st.ok { throw ValidationError("printer not ready: \(st)") }
    let t0 = Date()
    var lastPct = -1
    try await p.send(job) { done, total in
        let pct = done * 100 / total
        if pct / 10 != lastPct / 10 { eprint("  \(pct)%"); lastPct = pct }
    }
    eprint("sent in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, waiting for printer…")
    let final = try await p.waitIdle(timeout: 90)
    eprint("done: \(final)")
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
