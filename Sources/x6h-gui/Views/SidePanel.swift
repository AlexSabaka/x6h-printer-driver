import SwiftUI
import X6HCore

struct SidePanel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section("Crop (document mm)") {
                Toggle("Auto — ink bounds", isOn: Binding(
                    get: { model.cropRect == nil },
                    set: { auto in model.cropRect = auto ? nil : (model.effectiveCrop ?? CGRect(origin: .zero, size: model.pageSizeMm)) }))
                let c = model.effectiveCrop ?? .zero
                let disabled = model.cropRect == nil
                HStack {
                    LabeledContent("x") { MmField(value: c.minX) { model.cropRect = model.clamped(CGRect(x: $0, y: c.minY, width: c.width, height: c.height)) } }
                    LabeledContent("y") { MmField(value: c.minY) { model.cropRect = model.clamped(CGRect(x: c.minX, y: $0, width: c.width, height: c.height)) } }
                }.disabled(disabled)
                HStack {
                    LabeledContent("w") { MmField(value: c.width) { model.cropRect = model.clamped(CGRect(x: c.minX, y: c.minY, width: $0, height: c.height)) } }
                    LabeledContent("h") { MmField(value: c.height) { model.cropRect = model.clamped(CGRect(x: c.minX, y: c.minY, width: c.width, height: $0)) } }
                }.disabled(disabled)
                if !disabled {
                    Button("Whole page") { model.cropRect = CGRect(origin: .zero, size: model.pageSizeMm) }
                }
            }
            Section("Layout") {
                LabeledContent("Margin across (mm)") { MmField(value: model.marginAcross) { model.marginAcross = max(0, min(20, $0)) } }
                LabeledContent("Margin along feed (mm)") { MmField(value: model.marginFeed) { model.marginFeed = max(0, min(100, $0)) } }
                Picker("Align", selection: $model.align) {
                    Text("Left").tag(Bitmap1.Align.left); Text("Center").tag(Bitmap1.Align.center); Text("Right").tag(Bitmap1.Align.right)
                }
                .pickerStyle(.segmented)
                Toggle("Allow clipping beyond 3 mm", isOn: $model.forceClip)
            }
            Section("Image") {
                Picker("Dither", selection: $model.dither) {
                    Text("Threshold").tag(DitherMode.none); Text("Floyd–Steinberg").tag(DitherMode.fs)
                    Text("Bayer 4×4").tag(DitherMode.bayer4); Text("Bayer 8×8").tag(DitherMode.bayer8)
                }
                .pickerStyle(.menu)
                if model.dither == .none {
                    LabeledContent("Threshold \(model.threshold)") {
                        Slider(value: Binding(get: { Double(model.threshold) }, set: { model.threshold = Int($0) }), in: 1 ... 254).frame(width: 140)
                    }
                }
                LabeledContent("Gamma (< 1 lighter)") { MmField(value: model.gamma) { model.gamma = max(0.1, min(4, $0)) } }
                Toggle("Anti-alias", isOn: $model.antialias)
                if model.isDXF {
                    LabeledContent("DXF stroke (mm)") { MmField(value: model.strokeMm) { model.strokeMm = max(0.05, min(5, $0)) } }
                }
                if model.isRaster {
                    LabeledContent("Image width (mm)") {
                        MmField(value: model.rasterWidthMm ?? model.pageSizeMm.width) { model.rasterWidthMm = max(1, $0) }
                    }
                }
            }
            Section("Printer  (shared with the CLI: x6h defaults)") {
                LabeledContent("Energy") { IntField(value: $model.energy, range: 1 ... 65535) }
                LabeledContent("Blackening") { Picker("", selection: $model.blackening) { ForEach(1 ... 5, id: \.self) { Text("\($0)") } }.labelsHidden().frame(width: 60) }
                LabeledContent("Speed") { IntField(value: $model.speed, range: 1 ... 255) }
                LabeledContent("Tail feed (lines)") { IntField(value: $model.tailFeed, range: 0 ... 2000) }
            }
        }
        .formStyle(.grouped)
    }
}

/// Numeric field that commits on Enter / focus loss (so typing doesn't re-render every keystroke).
struct MmField: View {
    var value: Double
    var commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text)
            .frame(width: 64).multilineTextAlignment(.trailing).monospacedDigit()
            .focused($focused)
            .onAppear { text = fmt(value) }
            .onChange(of: value) { v in if !focused { text = fmt(v) } }
            .onChange(of: focused) { f in if !f { submit() } }
            .onSubmit { submit() }
    }

    func fmt(_ v: Double) -> String { String(format: "%.1f", v) }
    func submit() {
        if let v = Double(text.replacingOccurrences(of: ",", with: ".")) { commit(v) } else { text = fmt(value) }
    }
}

struct IntField: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var body: some View {
        TextField("", value: Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) }), format: .number)
            .frame(width: 70).multilineTextAlignment(.trailing)
    }
}
