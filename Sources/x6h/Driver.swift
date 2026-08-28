import Foundation
import ArgumentParser
import X6HCore

/// `x6h driver …` — the system printer (IPP Everywhere through macOS's stock ippeveprinter).
struct Driver: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "System printer: install, run or remove the IPP Everywhere queue backed by /usr/bin/ippeveprinter.",
        subcommands: [Install.self, Uninstall.self, Status.self, Serve.self, Conf.self]
    )

    struct Conf: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the ippeveprinter attribute file (x6h.conf).")
        func run() throws { print(IPPDriver.conf, terminator: "") }
    }

    struct Serve: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Run ippeveprinter in the foreground with the X6h attributes and x6h-ippcmd.", discussion: """
        Writes x6h.conf to Application Support, then starts /usr/bin/ippeveprinter as a child, so Bluetooth
        permission is attributed to x6h rather than to ippeveprinter. `x6h driver install` runs this from a
        LaunchAgent; by hand, add the queue once with:
          lpadmin -p X6h -E -v \(IPPDriver.printerURI()) -m everywhere
        """)
        @Option(help: "IPP port.") var port: Int = IPPDriver.defaultPort
        @Option(help: "Path to x6h-ippcmd (default: next to this binary).") var command: String?
        @Flag(help: "Bind to localhost only — no LAN / AirPrint discovery.") var local = false
        @Flag(name: [.short, .long], help: "More ippeveprinter logging (repeatable).") var verbose: Int

        func run() throws {
            let conf = try IPPDriver.writeConf()
            let cmd = command ?? Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("x6h-ippcmd").path
            guard FileManager.default.isExecutableFile(atPath: cmd) else { throw ValidationError("x6h-ippcmd not found at \(cmd) — build it or pass --command") }
            guard FileManager.default.isExecutableFile(atPath: IPPDriver.ippeveprinter) else { throw ValidationError("\(IPPDriver.ippeveprinter) is missing on this macOS") }
            let args = IPPDriver.arguments(conf: conf, command: cmd, port: port, local: local, verbose: 1 + verbose)
            eprint("conf: \(conf)")
            eprint("ippeveprinter " + args.map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " "))

            // Touch CoreBluetooth once at startup so the permission prompt (if any) appears at login, in
            // this process's identity, instead of inside the first print job.
            let warm = BLEPrinter()
            Task {
                do { try await warm.waitPoweredOn(timeout: 300); eprint("bluetooth: authorized, radio on") }
                catch { eprint("bluetooth: \(error)") }
                _ = warm.isPoweredOn
            }

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: IPPDriver.ippeveprinter)
            proc.arguments = args
            // Forward termination to the child so launchd / ^C stop the printer cleanly.
            var sources: [DispatchSourceSignal] = []
            for sig in [SIGTERM, SIGINT, SIGHUP] {
                signal(sig, SIG_IGN)
                let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
                src.setEventHandler { if proc.isRunning { proc.terminate() } }
                src.resume()
                sources.append(src)
            }
            try proc.run()
            proc.waitUntilExit()
            withExtendedLifetime(sources) {}
            Foundation.exit(proc.terminationStatus)
        }
    }

    struct Install: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Install the X6h system printer: copy the binaries, load the LaunchAgent, add the CUPS queue.", discussion: """
        Files: \(IPPDriver.binDir.path)/{x6h,x6h-ippcmd}, \(IPPDriver.confURL.path),
        \(IPPDriver.launchAgentURL.path), log \(IPPDriver.logURL.path).
        Re-running replaces everything (idempotent). If macOS asks whether "x6h" may use Bluetooth, allow it.
        """)
        @Option(help: "IPP port.") var port: Int = IPPDriver.defaultPort
        @Flag(help: "Bind to localhost only — no LAN / AirPrint discovery.") var local = false
        @Flag(help: "Verbose ippeveprinter log plus x6h-ippcmd debug lines (raster headers, BLE).") var debug = false

        func run() throws {
            let fm = FileManager.default
            let exe = Bundle.main.executableURL!.resolvingSymlinksInPath()
            let srcCmd = exe.deletingLastPathComponent().appendingPathComponent("x6h-ippcmd")
            guard fm.isExecutableFile(atPath: srcCmd.path) else { throw ValidationError("x6h-ippcmd not found next to \(exe.path) — run `swift build -c release` first") }
            guard fm.isExecutableFile(atPath: IPPDriver.ippeveprinter) else { throw ValidationError("\(IPPDriver.ippeveprinter) is missing on this macOS") }

            if Agent.isLoaded {
                eprint("stopping the running agent…")
                _ = Agent.launchctl(["bootout", "\(Agent.domain)/\(IPPDriver.launchdLabel)"])
                _ = waitPort(port, open: false, seconds: 5)
            }
            if portOpen(port) {
                throw ValidationError("port \(port) is already in use (a manual `x6h driver serve`?) — stop it first, or pass --port")
            }

            for dir in [IPPDriver.binDir, IPPDriver.spoolURL, IPPDriver.logURL.deletingLastPathComponent(), IPPDriver.launchAgentURL.deletingLastPathComponent()] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            for src in [exe, srcCmd] {
                let dst = IPPDriver.binDir.appendingPathComponent(src.lastPathComponent)
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)
            }
            try IPPDriver.writeConf()
            let x6h = IPPDriver.binDir.appendingPathComponent("x6h").path
            try IPPDriver.launchAgentPlist(x6h: x6h, port: port, local: local, debug: debug)
                .write(to: IPPDriver.launchAgentURL, atomically: true, encoding: .utf8)
            eprint("installed \(IPPDriver.binDir.path)/{x6h,x6h-ippcmd}, \(IPPDriver.confURL.lastPathComponent), \(IPPDriver.launchAgentURL.lastPathComponent)")

            let (st, out) = Agent.launchctl(["bootstrap", Agent.domain, IPPDriver.launchAgentURL.path])
            guard st == 0 else { throw ValidationError("launchctl bootstrap failed (\(st)): \(out)") }
            guard waitPort(port, open: true, seconds: 15) else {
                throw ValidationError("ippeveprinter did not start listening on \(port) — see \(IPPDriver.logURL.path)")
            }
            eprint("agent \(IPPDriver.launchdLabel) running, IPP on \(IPPDriver.printerURI(port: port))")

            // The queue: driverless, and a failed job (printer off, no paper) is dropped with its message
            // instead of pausing the printer.
            var lp: (Int32, String) = (-1, "")
            for attempt in 1 ... 3 {
                lp = shell("/usr/sbin/lpadmin", ["-p", IPPDriver.printerName, "-E", "-v", IPPDriver.printerURI(port: port), "-m", "everywhere",
                                               "-D", "X6h thermal", "-o", "printer-error-policy=abort-job"])
                if lp.0 == 0 { break }
                if attempt < 3 { Thread.sleep(forTimeInterval: 2) }
            }
            guard lp.0 == 0 else { throw ValidationError("lpadmin failed (\(lp.0)): \(lp.1)") }
            print("✓ printer \"\(IPPDriver.printerName)\" added — ⌘P from any app. Log: \(IPPDriver.logURL.path)")
            print("  If a Bluetooth prompt for \"x6h\" appears, allow it. `x6h driver status` / `x6h driver uninstall`.")
        }
    }

    struct Uninstall: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Remove the CUPS queue and the LaunchAgent.")
        @Flag(help: "Also delete the installed binaries, x6h.conf, spool and log (calibration/settings stay).") var purge = false

        func run() throws {
            let fm = FileManager.default
            let lp = shell("/usr/sbin/lpadmin", ["-x", IPPDriver.printerName])
            eprint(lp.0 == 0 ? "queue \(IPPDriver.printerName) removed" : "queue \(IPPDriver.printerName): \(lp.1.trimmingCharacters(in: .whitespacesAndNewlines))")
            let bo = Agent.launchctl(["bootout", "\(Agent.domain)/\(IPPDriver.launchdLabel)"])
            eprint(bo.0 == 0 ? "agent stopped" : "agent: not loaded")
            if fm.fileExists(atPath: IPPDriver.launchAgentURL.path) { try fm.removeItem(at: IPPDriver.launchAgentURL); eprint("removed \(IPPDriver.launchAgentURL.path)") }
            if purge {
                for u in [IPPDriver.binDir, IPPDriver.confURL, IPPDriver.spoolURL, IPPDriver.logURL] where fm.fileExists(atPath: u.path) {
                    try fm.removeItem(at: u); eprint("removed \(u.path)")
                }
            }
        }
    }

    struct Status: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Agent, port, queue and the last log lines.")
        @Option(help: "IPP port.") var port: Int = IPPDriver.defaultPort

        func run() throws {
            let (st, out) = Agent.launchctl(["print", "\(Agent.domain)/\(IPPDriver.launchdLabel)"])
            if st == 0 {
                let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                let state = lines.first { $0.hasPrefix("state = ") } ?? "state = ?"
                let pid = lines.first { $0.hasPrefix("pid = ") } ?? "not running"
                print("agent:   \(IPPDriver.launchdLabel)  \(state)  \(pid)")
            } else {
                print("agent:   not loaded (\(IPPDriver.launchAgentURL.lastPathComponent) \(FileManager.default.fileExists(atPath: IPPDriver.launchAgentURL.path) ? "present" : "absent"))")
            }
            print("port:    \(port) \(portOpen(port) ? "open — \(IPPDriver.printerURI(port: port))" : "closed")")
            let lp = shell("/usr/bin/lpstat", ["-p", IPPDriver.printerName])
            print("queue:   \(lp.1.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " · "))")
            print("files:   \(IPPDriver.binDir.path)  conf \(FileManager.default.fileExists(atPath: IPPDriver.confURL.path) ? "✓" : "✗")")
            if let log = try? String(contentsOf: IPPDriver.logURL, encoding: .utf8) {
                let tail = log.split(separator: "\n").suffix(12)
                print("log:     \(IPPDriver.logURL.path)")
                for l in tail { print("  \(l.prefix(160))") }
            }
        }
    }
}

// MARK: - helpers

enum Agent {
    static var domain: String { "gui/\(getuid())" }
    static var isLoaded: Bool { launchctl(["print", "\(domain)/\(IPPDriver.launchdLabel)"]).0 == 0 }
    static func launchctl(_ args: [String]) -> (Int32, String) { shell("/bin/launchctl", args) }
}

@discardableResult
func shell(_ path: String, _ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe; p.standardError = pipe
    do { try p.run() } catch { return (-1, "\(error)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

/// TCP connect to 127.0.0.1:port.
func portOpen(_ port: Int) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = in_port_t(UInt16(port)).bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    return withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    } == 0
}

func waitPort(_ port: Int, open: Bool, seconds: Double) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if portOpen(port) == open { return true }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return portOpen(port) == open
}
