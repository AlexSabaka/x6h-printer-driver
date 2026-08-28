import SwiftUI
import X6HCore

/// The unrotated page with the crop rectangle in document millimetres.
/// Drag on the page = new rectangle · drag inside = move · handles = resize · double-click = auto.
struct DocumentView: View {
    @EnvironmentObject var model: AppModel
    @State private var zoom: CGFloat = 1
    @State private var gestureStartRect: CGRect?
    @State private var creating = false

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let img = model.pageImage, let doc = model.document {
                GeometryReader { geo in
                    let fit = min((geo.size.width - 32) / doc.sizeMm.width, (geo.size.height - 32) / doc.sizeMm.height)
                    let pxPerMm = max(0.5, fit * zoom)
                    let w = doc.sizeMm.width * pxPerMm, h = doc.sizeMm.height * pxPerMm
                    ScrollView([.horizontal, .vertical]) {
                        ZStack(alignment: .topLeading) {
                            Image(decorative: img, scale: 1)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: w, height: h)
                                .shadow(radius: 4)
                                .onTapGesture(count: 2) { model.cropRect = nil }
                            CropOverlay(pxPerMm: pxPerMm, pageSize: CGSize(width: w, height: h))
                        }
                        .frame(width: w, height: h)
                        .gesture(pageDrag(pxPerMm: pxPerMm))
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)   // centre when smaller than the view
                    }
                }
                VStack {
                    Spacer()
                    HStack {
                        cropLabel
                        Spacer()
                        Picker("", selection: $zoom) {
                            Text("fit").tag(CGFloat(1)); Text("2×").tag(CGFloat(2)); Text("4×").tag(CGFloat(4))
                        }
                        .pickerStyle(.segmented).frame(width: 130)
                    }
                    .padding(8)
                    .background(.thinMaterial)
                }
            } else if let e = model.renderError {
                Text(e).foregroundStyle(.red).padding()
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "doc.badge.plus").font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("Open a PDF, SVG, DXF or image  (⌘O) — or drop it here").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder var cropLabel: some View {
        if let c = model.effectiveCrop {
            Text(String(format: "%@ %.1f × %.1f mm  @ x %.1f  y %.1f", model.cropRect == nil ? "auto crop" : "crop", c.width, c.height, c.minX, c.minY))
                .font(.caption).monospacedDigit()
        } else {
            Text("drag to select a region · double-click for auto").font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Drag on the page: inside an explicit rect → move it; anywhere else → create a new one.
    private func pageDrag(pxPerMm: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { v in
                let start = CGPoint(x: v.startLocation.x / pxPerMm, y: v.startLocation.y / pxPerMm)
                let cur = CGPoint(x: v.location.x / pxPerMm, y: v.location.y / pxPerMm)
                if gestureStartRect == nil && !creating {
                    if let r = model.cropRect, r.insetBy(dx: -1, dy: -1).contains(start) {
                        gestureStartRect = r
                    } else {
                        creating = true
                    }
                }
                if let r0 = gestureStartRect {
                    let moved = r0.offsetBy(dx: cur.x - start.x, dy: cur.y - start.y)
                    let p = model.pageSizeMm
                    let dx = min(max(moved.minX, 0), p.width - moved.width) - moved.minX
                    let dy = min(max(moved.minY, 0), p.height - moved.height) - moved.minY
                    model.cropRect = moved.offsetBy(dx: dx, dy: dy)
                } else if creating {
                    model.cropRect = model.clamped(CGRect(x: min(start.x, cur.x), y: min(start.y, cur.y),
                                                          width: abs(cur.x - start.x), height: abs(cur.y - start.y)))
                }
            }
            .onEnded { _ in gestureStartRect = nil; creating = false }
    }
}

/// Dimmed mask, rectangle outline, 8 resize handles.
struct CropOverlay: View {
    @EnvironmentObject var model: AppModel
    let pxPerMm: CGFloat
    let pageSize: CGSize
    @State private var handleStart: CGRect?

    enum Handle: CaseIterable { case n, s, e, w, ne, nw, se, sw }

    var body: some View {
        if let crop = model.effectiveCrop {
            let r = CGRect(x: crop.minX * pxPerMm, y: crop.minY * pxPerMm, width: crop.width * pxPerMm, height: crop.height * pxPerMm)
            let isAuto = model.cropRect == nil
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: pageSize))
                    p.addRect(r)
                }
                .fill(Color.black.opacity(0.28), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                Rectangle()
                    .strokeBorder(isAuto ? Color.accentColor.opacity(0.9) : Color.accentColor,
                                  style: StrokeStyle(lineWidth: 1.5, dash: isAuto ? [6, 4] : []))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
                if !isAuto {
                    ForEach(Handle.allCases, id: \.self) { h in
                        let c = center(of: h, in: r)
                        Circle()
                            .fill(Color.white)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
                            .frame(width: 11, height: 11)
                            .position(c)
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { v in
                                        if handleStart == nil { handleStart = crop }
                                        guard let s = handleStart else { return }
                                        let dx = v.translation.width / pxPerMm, dy = v.translation.height / pxPerMm
                                        model.cropRect = model.clamped(resize(s, h, dx, dy))
                                    }
                                    .onEnded { _ in handleStart = nil }
                            )
                    }
                }
            }
            .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
        }
    }

    func center(of h: Handle, in r: CGRect) -> CGPoint {
        switch h {
        case .n: return CGPoint(x: r.midX, y: r.minY)
        case .s: return CGPoint(x: r.midX, y: r.maxY)
        case .e: return CGPoint(x: r.maxX, y: r.midY)
        case .w: return CGPoint(x: r.minX, y: r.midY)
        case .ne: return CGPoint(x: r.maxX, y: r.minY)
        case .nw: return CGPoint(x: r.minX, y: r.minY)
        case .se: return CGPoint(x: r.maxX, y: r.maxY)
        case .sw: return CGPoint(x: r.minX, y: r.maxY)
        }
    }

    func resize(_ s: CGRect, _ h: Handle, _ dx: CGFloat, _ dy: CGFloat) -> CGRect {
        var x0 = s.minX, y0 = s.minY, x1 = s.maxX, y1 = s.maxY
        switch h {
        case .n: y0 += dy
        case .s: y1 += dy
        case .e: x1 += dx
        case .w: x0 += dx
        case .ne: x1 += dx; y0 += dy
        case .nw: x0 += dx; y0 += dy
        case .se: x1 += dx; y1 += dy
        case .sw: x0 += dx; y1 += dy
        }
        return CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
    }
}
