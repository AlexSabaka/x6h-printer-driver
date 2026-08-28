import SwiftUI
import X6HCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        if let u = urls.first { Task { @MainActor in AppModel.shared.open(url: u) } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct X6HApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel.shared
    @StateObject private var printer = PrinterModel.shared

    var body: some Scene {
        WindowGroup("x6h") {
            ContentView()
                .environmentObject(model)
                .environmentObject(printer)
                .frame(minWidth: 900, minHeight: 560)
                .task { await printer.connect() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.openPanel() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .printItem) {
                Button("Print") { Task { await printer.printCurrent(model) } }
                    .keyboardShortcut("p")
                    .disabled(model.result == nil || printer.isBusy)
            }
            CommandMenu("Document") {
                Button("Rotate Clockwise") { model.rotate = (model.rotate + 90) % 360 }.keyboardShortcut("]")
                Button("Rotate Counterclockwise") { model.rotate = (model.rotate + 270) % 360 }.keyboardShortcut("[")
                Divider()
                Button("Actual Size (100 %)") { model.scale = 1 }.keyboardShortcut("0")
                Button("Fit Width") { model.fitWidth() }.keyboardShortcut("1").disabled(model.effectiveCrop == nil)
                Button("Auto Crop") { model.cropRect = nil }.keyboardShortcut("a", modifiers: [.command, .shift])
                Divider()
                Button("Next Page") { model.nextPage() }.keyboardShortcut(.downArrow, modifiers: [.command, .option]).disabled(model.page >= model.pageCount)
                Button("Previous Page") { model.previousPage() }.keyboardShortcut(.upArrow, modifiers: [.command, .option]).disabled(model.page <= 1)
            }
            CommandMenu("Printer") {
                Button("Connect") { Task { await printer.connect() } }.disabled(printer.isBusy || printer.isReady)
                Divider()
                Button("Feed 1 cm") { Task { await printer.feed(lines: Int((10 * model.calibration.dotsPerMmY).rounded())) } }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(printer.isBusy)
                Button("Feed 5 cm") { Task { await printer.feed(lines: Int((50 * model.calibration.dotsPerMmY).rounded())) } }
                    .disabled(printer.isBusy)
                Divider()
                Button("Print Tone Test (γ 1.0 / 0.7 / 0.5)") { Task { await printer.send(JobBuilder.build(TestPatterns.tone(), model.jobOptions)) } }
                    .disabled(printer.isBusy)
                Button("Print Detail Block (current energy)") { Task { await printer.send(JobBuilder.build(TestPatterns.detail(label: "E \(model.energy)  B \(model.blackening)  S \(model.speed)"), model.jobOptions)) } }
                    .disabled(printer.isBusy)
                Divider()
                Button("Calibrate…") { model.showCalibration = true }.keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
    }
}
