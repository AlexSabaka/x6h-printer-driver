import SwiftUI
import X6HCore

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var printer: PrinterModel
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                HStack(spacing: 0) {
                    if model.pageCount > 1 {
                        PageMinimap()
                        Divider()
                    }
                    DocumentView()
                }
                .frame(minWidth: 420)
                VStack(spacing: 0) {
                    PaperPreview()
                    Divider()
                    SidePanel()
                }
                .frame(minWidth: 320, idealWidth: 360, maxWidth: 520)
            }
            Divider()
            StatusBar()
        }
        .toolbar { ToolbarView() }
        .sheet(isPresented: $model.showCalibration) {
            CalibrationSheet().environmentObject(model).environmentObject(printer)
        }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.08))
                    .overlay(Text("Drop to open").font(.title2).foregroundStyle(Color.accentColor))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: AppModel.isSupported) else { return false }
            model.open(url: u)
            return true
        } isTargeted: { dropTargeted = $0 }
        .alert("Printer", isPresented: Binding(get: { printer.errorMessage != nil }, set: { if !$0 { printer.clearError() } })) {
            Button("OK") { printer.clearError() }
        } message: {
            Text(printer.errorMessage ?? "")
        }
    }
}

struct ToolbarView: ToolbarContent {
    @EnvironmentObject var model: AppModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.openPanel() } label: { Label("Open…", systemImage: "folder") }
                .help("Open a PDF, SVG, DXF or image (⌘O) — or drop a file on the window")
        }
        ToolbarItemGroup {
            if model.pageCount > 1 {
                Text("page \(model.page) / \(model.pageCount)").foregroundStyle(.secondary).monospacedDigit()
            }
            Picker("Rotate", selection: $model.rotate) {
                Text("0°").tag(0); Text("90°").tag(90); Text("180°").tag(180); Text("270°").tag(270)
            }
            .pickerStyle(.segmented)
            .help("Rotate clockwise before printing")
            HStack(spacing: 4) {
                Text("scale")
                TextField("", value: Binding(get: { model.scale * 100 }, set: { model.scale = max(0.01, $0 / 100) }),
                          format: .number.precision(.fractionLength(0 ... 1)))
                    .frame(width: 56)
                    .multilineTextAlignment(.trailing)
                Text("%")
            }
            Button("100 %") { model.scale = 1 }.disabled(model.scale == 1)
            Button("Fit width") { model.fitWidth() }.disabled(model.effectiveCrop == nil)
                .help("Scale the crop to the full usable paper width")
        }
    }
}
