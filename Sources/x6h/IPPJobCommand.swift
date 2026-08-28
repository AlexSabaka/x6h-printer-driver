import Foundation
import ArgumentParser
import X6HCore

// ippeveprinter's print command, reached through the `ippcmd` shim: `x6h driver job <spool-file>` with the job
// in IPP_* env vars. Reads the URF / PWG raster macOS rendered at 203 dpi, fits it to the head, prints over
// BLE, and reports on stderr (STATE: / ERROR: / INFO: / ATTR:) — see `man ippeveprinter`.
// It runs as the `x6h` executable on purpose: that is the identity Bluetooth permission is granted to.

private func emit(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }
private func fail(_ message: String, state: String? = nil) -> Never {
    if let s = state { emit("STATE: +\(s)") }
    emit("ERROR: \(message)")
    exit(1)
}

extension Driver {
    struct Job: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Print one spooled raster job (called by ippeveprinter; IPP_* env vars describe the job).")
        @Argument(help: "Spool file (URF or PWG raster); stdin if omitted.") var file: String?

        func run() async throws {
            let env = ProcessInfo.processInfo.environment
            let debug = env["X6H_IPPCMD_DEBUG"] == "1"
            if debug {
                for (k, v) in env.sorted(by: { $0.key < $1.key }) where k.hasPrefix("IPP_") || ["CONTENT_TYPE", "DEVICE_URI", "OUTPUT_TYPE"].contains(k) {
                    emit("DEBUG: \(k)=\(v)")
                }
            }
            let job = IPPJob(env: env)

            // The document: argv[1] from ippeveprinter; stdin as a fallback for hand testing.
            let path: String
            if let f = file {
                path = f
            } else {
                path = NSTemporaryDirectory() + "x6h-job-\(getpid()).raster"
                guard FileManager.default.createFile(atPath: path, contents: FileHandle.standardInput.readDataToEndOfFile()) else { fail("cannot spool stdin") }
            }

            let cal = Calibration.load()
            let defaults = PrintDefaults.load()
            var policy = PagePolicy(calibration: cal, defaults: defaults)
            // cupsd never forwards media-type, so the stored preference decides; a direct IPP client that does
            // send one (phones, ipptool) overrides it per job.
            switch job.mediaType {
            case "labels": policy.trimTrailing = false
            case "continuous": policy.trimTrailing = true
            default: policy.trimTrailing = defaults.trimsTail
            }
            emit(String(format: "INFO: x6h driver job %@ %@ copies=%d cal X %.4f Y %.4f dots/mm %@ γ %.2f%@",
                        job.jobName ?? "-", job.contentType, job.copies, cal.dotsPerMmX, cal.dotsPerMmY,
                        defaults.ditherMode.label, defaults.gamma, policy.trimTrailing ? "" : " (labels: full length)"))

            switch job.contentType {
            case "image/urf", "image/pwg-raster", "application/octet-stream": break
            default: fail("unsupported document format \(job.contentType) — the X6h queue accepts image/urf and image/pwg-raster")
            }

            // Pages → 384-dot strips.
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
                Foundation.exit(0)
            }

            // One block per impression; a short gap between blocks, the full tail feed after the last one.
            var jo = JobOptions()
            jo.energy = UInt16(clamping: defaults.energy)
            jo.speed = UInt8(clamping: defaults.speed)
            jo.blackening = defaults.blackening
            let order = job.sequence(pages: strips.count)
            let blocks: [[[UInt8]]] = order.enumerated().map { i, page in
                var o = jo
                o.tailFeed = i == order.count - 1 ? UInt16(clamping: defaults.tailFeed) : 8
                return JobBuilder.build(strips[page], o)
            }
            emit("ATTR: job-impressions=\(order.count)")
            emit("INFO: printing \(strips.count) page(s)\(job.copies > 1 ? " × \(job.copies) copies (\(job.collated ? "collated" : "uncollated"))" : ""), \(order.map { strips[$0].height }.reduce(0, +)) lines")

            // Print, translating the outcome into what the queue window can show.
            let printer = BLEPrinter()
            printer.log = { emit("DEBUG: [ble] \($0)") }
            var lastPct = -1
            do {
                try await PrintSession.run(blocks, target: nil, connectTimeout: 15, powerOnTimeout: 45, printer: printer,
                                           log: { line in
                                               emit("INFO: \(line)")
                                               if line.hasPrefix("printer state:"), line.contains("LOW") { emit("INFO: printer battery is low") }
                                           },
                                           progress: { p in
                                               let pct = Int(p.fraction * 100)
                                               if pct / 25 != lastPct / 25 { emit("INFO: page \(p.block)/\(p.blocks) \(pct)%"); lastPct = pct }
                                           },
                                           completed: { n, _ in emit("ATTR: job-impressions-completed=\(n)") })
                emit("STATE: -media-needed,cover-open,other")
                Foundation.exit(0)
            } catch PrintSessionError.notReady(let st, let block) {
                let what = st.noPaper ? "out of paper" : st.coverOpen ? "cover open" : st.overheat ? "head too hot" : st.lowBattery ? "battery too low" : "not ready"
                fail("printer \(what)\(block > 1 ? " before page \(block)" : "") (\(st))",
                     state: st.noPaper ? "media-needed" : st.coverOpen ? "cover-open" : "other")
            } catch BLEError.unauthorized {
                fail("Bluetooth not authorized for x6h (System Settings › Privacy & Security › Bluetooth)", state: "other")
            } catch BLEError.disconnected {
                fail("printer disconnected mid-job — switched off or out of range; reprint", state: "other")
            } catch BLEError.poweredOff {
                fail("Bluetooth is off on this Mac", state: "other")
            } catch BLEError.timeout(let why) where why.contains("permission") {
                fail("Bluetooth permission for x6h not granted yet — allow it in System Settings › Privacy & Security › Bluetooth, then reprint", state: "other")
            } catch {
                fail("printer not found — is it switched on and not held by the phone? (\(error))", state: "other")
            }
        }
    }
}
