import Foundation
import ArgumentParser
import X6HCore

/// `x6h driver …` — the system printer (IPP Everywhere through macOS's stock ippeveprinter).
struct Driver: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "System printer: run or configure the IPP Everywhere queue backed by /usr/bin/ippeveprinter.",
        subcommands: [Conf.self, Serve.self]
    )

    struct Conf: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print the ippeveprinter attribute file (x6h.conf).")
        func run() throws { print(IPPDriver.conf, terminator: "") }
    }

    struct Serve: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Run ippeveprinter in the foreground with the X6h attributes and x6h-ippcmd.", discussion: """
        Writes x6h.conf to Application Support, then starts /usr/bin/ippeveprinter as a child (so Bluetooth
        permission is attributed to x6h, not to ippeveprinter). Add the queue once with:
          lpadmin -p X6h -E -v ipp://localhost:\(IPPDriver.defaultPort)/ipp/print -m everywhere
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
}
