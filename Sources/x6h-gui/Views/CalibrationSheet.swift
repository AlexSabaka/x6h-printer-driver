import SwiftUI
import X6HCore

/// Three steps: print the ruler, measure its outer frame with calipers, enter X (across) and Y (feed).
/// Writes the same JSON the CLI's `x6h calibrate` uses.
struct CalibrationSheet: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var printer: PrinterModel
    @Environment(\.dismiss) private var dismiss
    @State private var measuredX = ""
    @State private var measuredY = ""
    @State private var lengthMm = 100.0
    @State private var message: String?
    @State private var messageIsError = false

    private var cal: Calibration { model.calibration }
    private var rulerLines: Int { Int((lengthMm * cal.dotsPerMmY).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Calibration").font(.title2.bold())
            Text(cal.description).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)

            GroupBox("1 · Print the ruler") {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("A frame 384 dots across × \(rulerLines) lines along the feed.")
                        Text(String(format: "Nominally 48.0 × %.0f mm at the current values; the corner triangle marks the leading-left corner.", lengthMm))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Print ruler") { Task { await printRuler() } }
                        .disabled(printer.isBusy)
                }
                .padding(4)
            }

            GroupBox("2 · Measure the frame's OUTER edges with calipers") {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("X — width across the paper").gridColumnAlignment(.leading)
                        TextField("≈ 48.0", text: $measuredX).frame(width: 80).multilineTextAlignment(.trailing)
                        Text("mm")
                        Text(cal.rulerDotsX.map { "(\($0) dots)" } ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                    GridRow {
                        Text("Y — length along the feed")
                        TextField(String(format: "≈ %.0f", lengthMm), text: $measuredY).frame(width: 80).multilineTextAlignment(.trailing)
                        Text("mm")
                        Text(cal.rulerLinesY.map { "(\($0) lines)" } ?? "print the ruler first").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(4)
            }

            GroupBox("3 · Save") {
                HStack {
                    Button("Save measured values") { save() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(measuredX.isEmpty && measuredY.isEmpty)
                    Button("Reset to 8.0 / 8.0") { reset() }
                    Spacer()
                    if let m = message {
                        Text(m).font(.caption).foregroundStyle(messageIsError ? Color.red : Color.secondary).lineLimit(2)
                    }
                }
                .padding(4)
            }

            HStack {
                Text(Calibration.url.path).font(.caption2).foregroundStyle(.tertiary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 560)
    }

    private func printRuler() async {
        var c = cal
        c.rulerDotsX = Ruler.widthDots
        c.rulerLinesY = rulerLines
        do { try c.save() } catch { show("cannot save \(Calibration.url.lastPathComponent): \(error)", error: true); return }
        model.calibration = c
        let job = JobBuilder.build(Ruler.bitmap(lengthLines: rulerLines), model.jobOptions)
        await printer.send(job)
        if let e = printer.errorMessage { show(e, error: true) } else { show("Ruler printed (\(rulerLines) lines). Measure it, then enter X and Y.") }
    }

    private func save() {
        var c = cal
        var notes: [String] = []
        if let mx = Double(measuredX.replacingOccurrences(of: ",", with: ".")), mx > 0 {
            let dots = c.rulerDotsX ?? Ruler.widthDots
            c.dotsPerMmX = Double(dots) / mx
            notes.append(String(format: "X %.4f", c.dotsPerMmX))
        } else if !measuredX.isEmpty { show("X must be a positive number", error: true); return }
        if let my = Double(measuredY.replacingOccurrences(of: ",", with: ".")), my > 0 {
            guard let lines = c.rulerLinesY else { show("print the ruler first so the line count is known", error: true); return }
            c.dotsPerMmY = Double(lines) / my
            notes.append(String(format: "Y %.4f", c.dotsPerMmY))
        } else if !measuredY.isEmpty { show("Y must be a positive number", error: true); return }
        guard !notes.isEmpty else { return }
        do { try c.save() } catch { show("cannot save: \(error)", error: true); return }
        model.calibration = Calibration.load()
        measuredX = ""; measuredY = ""
        show("saved " + notes.joined(separator: " · ") + " dots/mm")
    }

    private func reset() {
        do { try Calibration().save() } catch { show("cannot save: \(error)", error: true); return }
        model.calibration = Calibration.load()
        show("reset to nominal 8.0 / 8.0 dots/mm")
    }

    private func show(_ m: String, error: Bool = false) { message = m; messageIsError = error }
}
