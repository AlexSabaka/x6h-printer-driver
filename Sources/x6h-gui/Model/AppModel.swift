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

    // render options (document space)
    @Published var rotate = 0 { didSet { scheduleRender() } }
    @Published var scale = 1.0 { didSet { scheduleRender() } }
    @Published var cropRect: CGRect? { didSet { scheduleRender() } }          // nil = auto (ink bbox)
    @Published var marginAcross = 0.0 { didSet { scheduleRender() } }
    @Published var marginFeed = 0.0 { didSet { scheduleRender() } }
    @Published var threshold = 160 { didSet { scheduleRender() } }
    @Published var dither = false { didSet { scheduleRender() } }
    @Published var antialias = true { didSet { scheduleRender() } }
    @Published var align: Bitmap1.Align = .center { didSet { scheduleRender() } }
    @Published var forceClip = false { didSet { scheduleRender() } }
    @Published var strokeMm = 0.2 { didSet { reload() } }
    @Published var rasterWidthMm: Double? { didSet { reload() } }

    // job options
    @Published var energy = 5000
    @Published var blackening = 3
    @Published var speed = 10
    @Published var tailFeed = 144

    // derived
    @Published private(set) var result: RenderResult?
    @Published private(set) var renderError: String?
    @Published private(set) var rendering = false
    @Published var calibration = Calibration.load()

    private var renderTask: Task<Void, Never>?
    private var generation = 0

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

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = DocumentLoader.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let u = panel.url { open(url: u) }
    }

    func open(url: URL) {
        self.url = url
        page = 1
        cropRect = nil
        reload()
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
        } catch {
            document = nil; pageImage = nil; result = nil
            renderError = "\(error)"
        }
    }

    func fitWidth() {
        guard let r = result else { return }
        let across = (rotate / 90) % 2 != 0 ? r.cropMm.height : r.cropMm.width   // document mm
        guard across > 0 else { return }
        scale = renderOptions.usableWidthMm / across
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
                case .success(let r): self.result = r; self.renderError = nil
                case .failure(let e): self.result = nil; self.renderError = "\(e)"
                }
            }
        }
    }
}
