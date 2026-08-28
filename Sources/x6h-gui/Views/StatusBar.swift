import SwiftUI
import X6HCore

struct StatusBar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var printer: PrinterModel

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(dotColor).frame(width: 9, height: 9)
            Text(stateText).lineLimit(1)
            if !printer.isBusy && !printer.isReady {
                Button("Connect") { Task { await printer.connect() } }
            }
            Spacer()
            Button {
                model.showCalibration = true
            } label: {
                Text(String(format: "cal X %.3f · Y %.3f dots/mm", model.calibration.dotsPerMmX, model.calibration.dotsPerMmY))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Calibration (⌘⇧C)")
            if case .printing(let p) = printer.state {
                ProgressView(value: p).frame(width: 120)
            }
            Button {
                Task { await printer.printCurrent(model) }
            } label: { Label("Print", systemImage: "printer").frame(minWidth: 70) }
            .keyboardShortcut("p")
            .buttonStyle(.borderedProminent)
            .disabled(model.result == nil || printer.isBusy)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    var dotColor: Color {
        switch printer.state {
        case .ready: return .green
        case .connecting, .printing: return .yellow
        case .error: return .red
        case .disconnected: return .gray
        }
    }

    var stateText: String {
        switch printer.state {
        case .disconnected: return "not connected"
        case .connecting: return "connecting…"
        case .ready(let n): return n + (printer.firmware.map { " (fw \($0))" } ?? "") + (printer.lastStatus.map { " · \($0)" } ?? "")
        case .printing(let p): return String(format: "printing… %.0f %%", p * 100)
        case .error(let e): return e
        }
    }
}
