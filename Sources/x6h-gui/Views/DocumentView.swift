import SwiftUI
import X6HCore

/// Phase A: the page, fitted. Phase B adds zoom/pan and the crop overlay.
struct DocumentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let img = model.pageImage {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .shadow(radius: 4)
                    .padding(16)
            } else if let e = model.renderError {
                Text(e).foregroundStyle(.red).padding()
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "doc.badge.plus").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("Open a PDF, SVG, DXF or image  (⌘O)").foregroundStyle(.secondary)
                }
            }
        }
    }
}
