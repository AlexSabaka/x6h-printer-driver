import SwiftUI
import X6HCore

/// Thumbnail strip for multi-page documents; click selects the page.
struct PageMinimap: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 10) {
                    ForEach(1 ... model.pageCount, id: \.self) { n in
                        VStack(spacing: 3) {
                            Group {
                                if let t = model.thumbnails[n] {
                                    Image(decorative: t, scale: 1).resizable().aspectRatio(contentMode: .fit)
                                } else {
                                    Rectangle().fill(.quaternary).aspectRatio(0.71, contentMode: .fit)
                                        .overlay(ProgressView().controlSize(.small))
                                }
                            }
                            .frame(width: 92)
                            .background(Color.white)
                            .overlay(Rectangle().stroke(n == model.page ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: n == model.page ? 2.5 : 1))
                            .shadow(radius: 1)
                            Text("\(n)").font(.caption2).foregroundStyle(n == model.page ? Color.accentColor : Color.secondary)
                        }
                        .id(n)
                        .contentShape(Rectangle())
                        .onTapGesture { model.page = n }
                    }
                }
                .padding(.vertical, 10).padding(.horizontal, 12)
            }
            .frame(width: 118)
            .background(Color(nsColor: .controlBackgroundColor))
            .onChange(of: model.page) { p in withAnimation { proxy.scrollTo(p, anchor: .center) } }
        }
    }
}
