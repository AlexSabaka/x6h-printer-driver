import Foundation

/// The system-printer side: macOS's stock `/usr/bin/ippeveprinter` (CUPS 2.3.4) advertises an IPP
/// Everywhere printer and runs `x6h-ippcmd` for every job. This file owns the attribute file it is
/// started with (`-a`), the argument list, and the on-disk locations.
public enum IPPDriver {
    public static let printerName = "X6h"
    public static let defaultPort = 8631
    public static let launchdLabel = "dev.sabaka.x6h.ipp"
    public static let ippeveprinter = "/usr/bin/ippeveprinter"

    public static var supportDir: URL { Calibration.url.deletingLastPathComponent() }        // ~/Library/Application Support/x6h
    public static var confURL: URL { supportDir.appendingPathComponent("x6h.conf") }
    public static var binDir: URL { supportDir.appendingPathComponent("bin") }                // installed copies of x6h + x6h-ippcmd
    public static var spoolURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!.appendingPathComponent("x6h/spool")
    }
    public static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/x6h/ipp.log")
    }
    public static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(launchdLabel).plist")
    }
    public static func printerURI(port: Int = defaultPort) -> String { "ipp://localhost:\(port)/ipp/print" }

    /// LaunchAgent that keeps `x6h driver serve` running in the login session (KeepAlive restarts it
    /// after a crash or after ippeveprinter exits; ThrottleInterval keeps a bind failure from spinning).
    public static func launchAgentPlist(x6h: String, port: Int = defaultPort, local: Bool = false, debug: Bool = false) -> String {
        var args = [x6h, "driver", "serve", "--port", String(port)]
        if local { args.append("--local") }
        if debug { args.append("-v") }
        let xml = { (s: String) -> String in
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let argXML = args.map { "\t\t<string>\(xml($0))</string>" }.joined(separator: "\n")
        let envXML = debug ? "\t<key>EnvironmentVariables</key>\n\t<dict>\n\t\t<key>X6H_IPPCMD_DEBUG</key>\n\t\t<string>1</string>\n\t</dict>\n" : ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>Label</key>
        \t<string>\(launchdLabel)</string>
        \t<key>ProgramArguments</key>
        \t<array>
        \(argXML)
        \t</array>
        \(envXML)\t<key>RunAtLoad</key>
        \t<true/>
        \t<key>KeepAlive</key>
        \t<true/>
        \t<key>ThrottleInterval</key>
        \t<integer>10</integer>
        \t<key>ProcessType</key>
        \t<string>Interactive</string>
        \t<key>StandardOutPath</key>
        \t<string>\(xml(logURL.path))</string>
        \t<key>StandardErrorPath</key>
        \t<string>\(xml(logURL.path))</string>
        </dict>
        </plist>

        """
    }

    /// `ippeveprinter` arguments. `-a` excludes `-f/-M/-m/-s`, so formats are the built-in
    /// `image/pwg-raster, image/urf` and make/model live in the conf.
    public static func arguments(conf: String, command: String, port: Int = defaultPort, local: Bool = false, verbose: Int = 1) -> [String] {
        var a = ["--no-web-forms"]
        if verbose > 0 { a.append("-" + String(repeating: "v", count: min(4, verbose))) }
        a += ["-a", conf, "-c", command, "-D", "file:///dev/null", "-d", spoolURL.path, "-p", String(port), "-r", "_print,_universal"]
        if local { a += ["-n", "localhost"] }
        a.append(printerName)
        return a
    }

    /// ippeveprinter's `-c` target: a two-line exec shim, so the process that touches Bluetooth is the `x6h`
    /// executable itself (its identity is what the permission is granted to). Returns the shim path.
    public static var shimURL: URL { binDir.appendingPathComponent("ippcmd") }
    @discardableResult
    public static func writeShim(x6h: String) throws -> String {
        try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
        let text = "#!/bin/sh\n# written by x6h driver — ippeveprinter runs this with the spool file as $1\nexec \"\(x6h)\" driver job \"$@\"\n"
        try text.write(to: shimURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shimURL.path)
        return shimURL.path
    }

    /// Writes the attribute file (always refreshed — it is generated) and the spool dir; returns the conf path.
    @discardableResult
    public static func writeConf() throws -> String {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: spoolURL, withIntermediateDirectories: true)
        try conf.write(to: confURL, atomically: true, encoding: .utf8)
        return confURL.path
    }

    // MARK: - Attribute file (ipptool syntax; dimensions in 1/100 mm)

    /// Fixed strip lengths offered in the print dialog, plus a custom range 20…1000 mm.
    public static let fixedLengthsMm = [50, 100, 150, 200, 297]
    public static let widthMm = 48
    public static let customLengthMm = (min: 20, max: 1000)

    static func mediaName(_ lengthMm: Int) -> String { "custom_x6h-\(lengthMm)mm_\(widthMm)x\(lengthMm)mm" }

    static func mediaCol(name: String, size: String) -> String {
        """
        {
            MEMBER keyword media-size-name \(name)
            MEMBER collection media-size {
                \(size)
            }
            MEMBER integer media-left-margin 0
            MEMBER integer media-right-margin 0
            MEMBER integer media-top-margin 0
            MEMBER integer media-bottom-margin 0
            MEMBER keyword media-source main
            MEMBER keyword media-type continuous
        }
        """
    }

    public static var conf: String {
        let w = widthMm * 100
        let fixedSize = { (mm: Int) in "MEMBER integer x-dimension \(w)\n        MEMBER integer y-dimension \(mm * 100)" }
        let rangeSize = "MEMBER integer x-dimension \(w)\n        MEMBER rangeOfInteger y-dimension \(customLengthMm.min * 100)-\(customLengthMm.max * 100)"
        let maxName = "custom_max_\(widthMm)x\(customLengthMm.max)mm"
        let minName = "custom_min_\(widthMm)x\(customLengthMm.min)mm"
        let names = fixedLengthsMm.map(mediaName) + [minName, maxName]
        let defaultName = mediaName(100)

        var sizes = fixedLengthsMm.map { "{\n    \(fixedSize($0).replacingOccurrences(of: "\n        ", with: "\n    "))\n}" }
        sizes.append("{\n    MEMBER rangeOfInteger x-dimension 1000-\(w)\n    MEMBER rangeOfInteger y-dimension \(customLengthMm.min * 100)-\(customLengthMm.max * 100)\n}")
        var cols = fixedLengthsMm.map { mediaCol(name: mediaName($0), size: fixedSize($0)) }
        cols.append(mediaCol(name: maxName, size: rangeSize))
        let defaultCol = mediaCol(name: defaultName, size: fixedSize(100))

        return """
        # x6h.conf — ippeveprinter -a attributes for the X6h-4822: 48 mm thermal roll, 384 dots, 203 dpi, mono.
        # Generated by `x6h driver conf`; dimensions are 1/100 mm. Attributes ippeveprinter sets itself are absent.

        ATTR text printer-make-and-model "x6h X6h-4822"
        ATTR text printer-device-id "MFG:x6h;MDL:X6h-4822;CMD:URF,PWGRaster;CLS:PRINTER;"
        ATTR boolean color-supported false
        ATTR integer pages-per-minute 4

        # geometry: 203 dpi (7.992 dots/mm) — the command resamples to the calibrated head/feed pitch
        ATTR resolution printer-resolution-default 203dpi
        ATTR resolution printer-resolution-supported 203dpi
        ATTR resolution pwg-raster-document-resolution-supported 203dpi
        ATTR keyword pwg-raster-document-type-supported sgray_8
        ATTR keyword pwg-raster-document-sheet-back normal
        ATTR keyword urf-supported V1.4,W8,CP1,IS1,MT1,RS203

        # media: fixed strip lengths plus a custom range; media-type continuous trims blank tail, labels prints full length
        ATTR keyword media-supported \(names.joined(separator: ","))
        ATTR keyword media-default \(defaultName)
        ATTR keyword media-ready \(defaultName)
        ATTR collection media-size-supported \(sizes.joined(separator: ","))
        ATTR collection media-col-database \(cols.joined(separator: ","))
        ATTR collection media-col-default \(defaultCol)
        ATTR collection media-col-ready \(defaultCol)
        ATTR integer media-left-margin-supported 0
        ATTR integer media-right-margin-supported 0
        ATTR integer media-top-margin-supported 0
        ATTR integer media-bottom-margin-supported 0
        ATTR keyword media-source-supported main
        ATTR keyword media-type-supported continuous,labels
        ATTR octetString printer-input-tray "type=continuousRoll;mediafeed=0;mediaxfeed=\(w);maxcapacity=-2;level=-2;status=0;name=main"
        ATTR octetString printer-supply "index=1;class=supplyThatIsConsumed;type=other;unit=percent;maxcapacity=100;level=-2;colorantname=unknown;"
        ATTR text printer-supply-description "Thermal paper"

        # job template
        ATTR integer copies-default 1
        ATTR rangeOfInteger copies-supported 1-99
        ATTR keyword multiple-document-handling-default separate-documents-collated-copies
        ATTR keyword print-color-mode-default monochrome
        ATTR keyword print-color-mode-supported monochrome
        ATTR enum print-quality-default 4
        ATTR enum print-quality-supported 3,4,5
        ATTR keyword print-scaling-default none
        ATTR keyword print-scaling-supported none
        ATTR keyword print-content-optimize-default auto
        ATTR keyword print-content-optimize-supported auto
        ATTR keyword print-rendering-intent-default auto
        ATTR keyword print-rendering-intent-supported auto
        ATTR keyword sides-default one-sided
        ATTR keyword sides-supported one-sided
        ATTR enum orientation-requested-default 3
        ATTR enum orientation-requested-supported 3
        ATTR enum finishings-default 3
        ATTR enum finishings-supported 3
        ATTR keyword output-bin-default face-up
        ATTR keyword output-bin-supported face-up
        ATTR boolean page-ranges-supported false

        """
    }
}
