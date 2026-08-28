import SwiftUI
import X6HCore

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var printer: PrinterModel

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                DocumentView()
                    .frame(minWidth: 380)
                VStack(spacing: 0) {
                    PaperPreview()
                    Divider()
                    SidePanel()
                }
                .frame(minWidth: 300, idealWidth: 340, maxWidth: 480)
            }
            Divider()
            StatusBar()
        }
        .toolbar { ToolbarView() }
    }
}

struct ToolbarView: ToolbarContent {
    @EnvironmentObject var model: AppModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.openPanel() } label: { Label("Open…", systemImage: "folder") }
        }
        ToolbarItemGroup {
            if model.pageCount > 1 {
                Stepper("page \(model.page) / \(model.pageCount)", value: $model.page, in: 1 ... model.pageCount)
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
            Button("Fit width") { model.fitWidth() }.disabled(model.result == nil)
        }
    }
}
