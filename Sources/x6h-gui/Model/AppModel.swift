import SwiftUI
import UniformTypeIdentifiers
import X6HCore

/// Everything about the document and how it will be rendered. `result` is always produced by
/// `Rasterizer.render`, so the paper preview is exactly what gets printed.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    // document
    @Published private(set) var url: URL?
    @Published private(set) var document: Document?
    @Published private(set) var pageImage: CGImage?
    @Published var page = 1 { didSet { if page != oldValue { reload() } } }
    @Published private(set) var pageCount = 1
    @Published private(set) var thumbnails: [Int: CGImage] = [:]

    // render options (document space)
    @Published var rotate = 0 { didSet { scheduleRender() } }
    @Published var scale = 1.0 { didSet { scheduleRender() } }
    @Published var cropRect: CGRect? { didSet { scheduleRender() } }          // nil = auto (ink bbox)
    @Published var marginAcross = 0.0 { didSet { scheduleRender(); persist() } }
    @Published var marginFeed = 0.0 { didSet { scheduleRender(); persist() } }
    @Published var threshold = 160 { didSet { scheduleRender(); persist() } }
    @Published var dither: DitherMode = .none { didSet { scheduleRender(); persist() } }
    @Published var gamma = 1.0 { didSet { scheduleRender(); persist() } }
    @Published var antialias = true { didSet { scheduleRender(); persist() } }
    @Published var align: Bitmap1.Align = .center { didSet { scheduleRender(); persist() } }
    @Published var forceClip = false { didSet { scheduleRender() } }
    @Published var strokeMm = 0.2 { didSet { reload(); persist() } }
    @Published var rasterWidthMm: Double? { didSet { reload() } }

    // job options
    @Published var energy = 5000 { didSet { persist() } }
    @Published var blackening = 3 { didSet { persist() } }
    @Published var speed = 10 { didSet { persist() } }
    @Published var tailFeed = 144 { didSet { persist() } }

    // derived
    @Published private(set) var result: RenderResult?
    @Published private(set) var renderError: String?
    @Published private(set) var failedCropMm: CGRect?      // crop attempted by a failed (too wide) render
    @Published private(set) var rendering = false
    @Published var calibration = Calibration.load() { didSet { scheduleRender() } }
    @Published var showCalibration = false

    private var renderTask: Task<Void, Never>?
    private var thumbTask: Task<Void, Never>?
    private var generation = 0
    private var loadingPrefs = true

    init() {
        let d = UserDefaults.standard
        if d.object(forKey: "marginAcross") != nil { marginAcross = d.double(forKey: "marginAcross") }
        if d.object(forKey: "marginFeed") != nil { marginFeed = d.double(forKey: "marginFeed") }
        if d.object(forKey: "threshold") != nil { threshold = d.integer(forKey: "threshold") }
        if let m = d.string(forKey: "ditherMode").flatMap(DitherMode.init(rawValue:)) { dither = m }
        if d.object(forKey: "gamma") != nil, d.double(forKey: "gamma") > 0 { gamma = d.double(forKey: "gamma") }
        if d.object(forKey: "antialias") != nil { antialias = d.bool(forKey: "antialias") }
        if let a = d.string(forKey: "align") { align = a == "left" ? .left : a == "right" ? .right : .center }
        if d.object(forKey: "strokeMm") != nil { strokeMm = d.double(forKey: "strokeMm") }
        if d.object(forKey: "energy") != nil { energy = d.integer(forKey: "energy") }
        if d.object(forKey: "blackening") != nil { blackening = d.integer(forKey: "blackening") }
        if d.object(forKey: "speed") != nil { speed = d.integer(forKey: "speed") }
        if d.object(forKey: "tailFeed") != nil { tailFeed = d.integer(forKey: "tailFeed") }
        loadingPrefs = false
    }

    private func persist() {
        guard !loadingPrefs else { return }
        let d = UserDefaults.standard
        d.set(marginAcross, forKey: "marginAcross"); d.set(marginFeed, forKey: "marginFeed")
        d.set(threshold, forKey: "threshold"); d.set(dither.rawValue, forKey: "ditherMode"); d.set(gamma, forKey: "gamma"); d.set(antialias, forKey: "antialias")
        d.set(align == .left ? "left" : align == .right ? "right" : "center", forKey: "align")
        d.set(strokeMm, forKey: "strokeMm")
        d.set(energy, forKey: "energy"); d.set(blackening, forKey: "blackening"); d.set(speed, forKey: "speed"); d.set(tailFeed, forKey: "tailFeed")
    }

    var isDXF: Bool { url?.pathExtension.lowercased() == "dxf" }
    var isRaster: Bool { document?.kind == "raster" }
    var pageSizeMm: CGSize { document?.sizeMm ?? .zero }

    /// The crop that is (or would be) used: explicit rect, else the auto ink bbox from the last render.
    var effectiveCrop: CGRect? { cropRect ?? result?.cropMm ?? failedCropMm }

    var renderOptions: RenderOptions {
        var o = RenderOptions()
        o.dotsPerMmX = calibration.dotsPerMmX
        o.dotsPerMmY = calibration.dotsPerMmY
        o.rotate = rotate
        o.scale = scale
        o.crop = cropRect.map { .rect(x: $0.minX, y: $0.minY, w: $0.width, h: $0.height) } ?? .auto
        o.marginAcrossMm = marginAcross
        o.marginFeedMm = marginFeed
        o.threshold = threshold
        o.dither = dither
        o.gamma = gamma
        o.antialias = antialias
        o.align = align
        o.forceClip = forceClip
        return o
    }

    var jobOptions: JobOptions {
        var j = JobOptions()
        j.energy = UInt16(clamping: energy)
        j.blackening = blackening
        j.speed = UInt8(clamping: speed)
        j.tailFeed = UInt16(clamping: tailFeed)
        return j
    }

    var job: [[UInt8]]? { result.map { JobBuilder.build($0.bitmap, jobOptions) } }

    static func isSupported(_ url: URL) -> Bool {
        DocumentLoader.supportedExtensions.contains(url.pathExtension.lowercased())
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DocumentLoader.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let u = panel.url { open(url: u) }
    }

    func open(url: URL) {
        self.url = url
        thumbnails = [:]
        rasterWidthMm = nil
        cropRect = nil
        // launch arguments for automation/screenshots: `open -a x6h.app file --args -rotate 90 -scale 0.5`
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if let r = args["rotate"].flatMap({ Int("\($0)") }), r % 90 == 0 { rotate = ((r % 360) + 360) % 360 }
        if let sc = args["scale"].flatMap({ Double("\($0)") }), sc > 0 { scale = sc }
        if page != 1 { page = 1 } else { reload() }
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    func reload() {
        guard let url else { return }
        do {
            let doc = try DocumentLoader.load(path: url.path, page: page, widthMm: rasterWidthMm, strokeMm: strokeMm)
            document = doc
            pageCount = doc.pageCount
            // on-screen page: ~6 px/mm keeps A4 under 1300 px wide; the view scales it
            pageImage = try Rasterizer.renderCGImage(doc, dotsPerMm: 6)
            renderError = nil
            scheduleRender()
            if doc.pageCount > 1 && thumbnails.isEmpty { buildThumbnails(path: url.path, count: doc.pageCount) }
        } catch {
            document = nil; pageImage = nil; result = nil; failedCropMm = nil
            renderError = "\(error)"
        }
    }

    private func buildThumbnails(path: String, count: Int) {
        thumbTask?.cancel()
        thumbTask = Task.detached(priority: .utility) { [weak self] in
            for n in 1 ... count {
                if Task.isCancelled { return }
                guard let doc = try? DocumentLoader.load(path: path, page: n),
                      let img = try? Rasterizer.renderCGImage(doc, dotsPerMm: 0.6) else { continue }
                await MainActor.run { self?.thumbnails[n] = img }
            }
        }
    }

    func nextPage() { if page < pageCount { page += 1 } }
    func previousPage() { if page > 1 { page -= 1 } }

    func fitWidth() {
        guard let crop = effectiveCrop else { return }
        let across = (rotate / 90) % 2 != 0 ? crop.height : crop.width   // document mm
        guard across > 0 else { return }
        scale = renderOptions.usableWidthMm / across
    }

    /// Clamp a crop rect to the page.
    func clamped(_ r: CGRect) -> CGRect {
        let p = pageSizeMm
        var x0 = max(0, min(r.minX, p.width)), y0 = max(0, min(r.minY, p.height))
        var x1 = max(0, min(r.maxX, p.width)), y1 = max(0, min(r.maxY, p.height))
        if x1 - x0 < 0.5 { x1 = min(p.width, x0 + 0.5); x0 = x1 - 0.5 }
        if y1 - y0 < 0.5 { y1 = min(p.height, y0 + 0.5); y0 = y1 - 0.5 }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    func scheduleRender() {
        guard let doc = document else { return }
        generation += 1
        let gen = generation
        let opts = renderOptions
        renderTask?.cancel()
        rendering = true
        renderTask = Task.detached(priority: .userInitiated) { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            if Task.isCancelled { return }
            let outcome = Result { try Rasterizer.render(doc, opts) }
            await MainActor.run {
                guard let self, gen == self.generation else { return }
                self.rendering = false
                switch outcome {
                case .success(let r): self.result = r; self.renderError = nil; self.failedCropMm = nil
                case .failure(let e):
                    self.result = nil; self.renderError = "\(e)"
                    if case RasterError.tooWide(_, _, _, let crop) = e { self.failedCropMm = crop }
                }
            }
        }
    }
}
