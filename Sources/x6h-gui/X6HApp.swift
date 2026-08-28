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
            CommandMenu("Printer") {
                Button("Connect") { Task { await printer.connect() } }.disabled(printer.isBusy)
                Button("Feed 1 cm") { Task { await printer.feed(lines: Int((10 * model.calibration.dotsPerMmY).rounded())) } }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(printer.isBusy)
            }
        }
    }
}
