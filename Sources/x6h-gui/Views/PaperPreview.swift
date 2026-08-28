import SwiftUI
import X6HCore

/// The exact 384-dot bitmap that will be sent, drawn on a 48 mm "paper" strip.
struct PaperPreview: View {
    @EnvironmentObject var model: AppModel
    @State private var zoom = 1

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Picker("", selection: $zoom) { Text("1×").tag(1); Text("2×").tag(2) }
                    .pickerStyle(.segmented).frame(width: 90)
            }
            .padding(.horizontal, 8).padding(.top, 6)
            ScrollView([.vertical, .horizontal]) {
                if let r = model.result, let img = r.bitmap.cgImage(scale: zoom) {
                    Image(decorative: img, scale: 1)
                        .interpolation(.none)
                        .border(Color.secondary.opacity(0.4))
                        .padding(8)
                } else {
                    Text(model.renderError ?? (model.rendering ? "rendering…" : "no document"))
                        .foregroundStyle(model.renderError == nil ? Color.secondary : Color.red)
                        .frame(width: 384 * CGFloat(zoom) + 16, height: 120)
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            if let r = model.result, !r.warnings.isEmpty {
                ForEach(r.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
                }
            }
        }
        .frame(minHeight: 260)
    }

    var summary: String {
        guard let r = model.result else { return "paper preview" }
        return String(format: "%.1f × %.1f mm on paper · %d lines · %d packets", r.printedMm.width, r.printedMm.height,
                      r.bitmap.height, model.job?.count ?? 0)
    }
}
