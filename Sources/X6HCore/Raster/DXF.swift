import Foundation
import CoreGraphics

/// Minimal DXF reader: LINE, CIRCLE, ARC, LWPOLYLINE, POLYLINE/VERTEX. Units via $INSUNITS.
/// Coordinates are kept y-up in millimetres; `document()` flips to page space.
public struct DXFDrawing {
    public enum Entity {
        case line(CGPoint, CGPoint)
        case circle(CGPoint, Double)
        case arc(CGPoint, Double, startDeg: Double, endDeg: Double)   // CCW from +X
        case polyline([CGPoint], closed: Bool)
    }

    public var entities: [Entity] = []
    public var unsupported: [String: Int] = [:]
    public var unitScale: Double = 1          // multiply file units → mm

    public var bounds: CGRect? {
        var pts: [CGPoint] = []
        for e in entities {
            switch e {
            case .line(let a, let b): pts += [a, b]
            case .circle(let c, let r): pts += [CGPoint(x: c.x - r, y: c.y - r), CGPoint(x: c.x + r, y: c.y + r)]
            case .arc(let c, let r, let s, let e): pts += DXFDrawing.arcPoints(c, r, s, e)
            case .polyline(let p, _): pts += p
            }
        }
        guard let first = pts.first else { return nil }
        var r = CGRect(origin: first, size: .zero)
        for p in pts.dropFirst() { r = r.union(CGRect(origin: p, size: .zero)) }
        return r
    }

    public var counts: [String: Int] {
        var c: [String: Int] = [:]
        for e in entities {
            let k: String
            switch e { case .line: k = "LINE"; case .circle: k = "CIRCLE"; case .arc: k = "ARC"; case .polyline: k = "POLYLINE" }
            c[k, default: 0] += 1
        }
        return c
    }

    static func arcPoints(_ c: CGPoint, _ r: Double, _ startDeg: Double, _ endDeg: Double) -> [CGPoint] {
        var sweep = endDeg - startDeg
        if sweep <= 0 { sweep += 360 }
        let steps = max(2, Int(sweep))          // ~1° per segment
        return (0 ... steps).map { i in
            let a = (startDeg + sweep * Double(i) / Double(steps)) * .pi / 180
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
    }

    /// Page = bounding box + margin, y flipped to y-down.
    public func document(strokeMm: Double, marginMm: Double = 1) -> Document {
        let b = bounds ?? CGRect(x: 0, y: 0, width: 10, height: 10)
        let size = CGSize(width: b.width + 2 * marginMm, height: b.height + 2 * marginMm)
        var warnings = unsupported.map { "DXF: skipped \($0.value) × \($0.key)" }.sorted()
        if bounds == nil { warnings.append("DXF: no drawable entities") }
        let ents = entities
        return Document(kind: "dxf", sizeMm: size, warnings: warnings) { ctx, mmPerDot in
            ctx.saveGState()
            ctx.translateBy(x: marginMm - b.minX, y: marginMm + b.maxY)
            ctx.scaleBy(x: 1, y: -1)                          // y-up → y-down
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            ctx.setLineWidth(max(strokeMm, mmPerDot))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for e in ents {
                switch e {
                case .line(let a, let p): ctx.move(to: a); ctx.addLine(to: p)
                case .circle(let c, let r): ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                case .arc(let c, let r, let s, let en): ctx.addLines(between: DXFDrawing.arcPoints(c, r, s, en))
                case .polyline(let pts, let closed):
                    guard pts.count > 1 else { continue }
                    ctx.addLines(between: pts)
                    if closed { ctx.closePath() }
                }
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }
}

public enum DXFParser {
    public enum ParseError: Error, CustomStringConvertible {
        case malformed(String)
        public var description: String { if case .malformed(let s) = self { return "DXF: \(s)" }; return "DXF error" }
    }

    public static func parse(_ text: String) throws -> DXFDrawing {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard lines.count >= 2 else { throw ParseError.malformed("empty file") }

        var drawing = DXFDrawing()
        var section = ""
        var entityType: String?
        var fields: [Int: [String]] = [:]
        var polyVertices: [CGPoint] = []
        var polyClosed = false
        var inPolyline = false
        var pendingHeaderVar: String?

        func d(_ code: Int, _ idx: Int = 0) -> Double? { fields[code].flatMap { $0.count > idx ? Double($0[idx]) : nil } }
        func flushEntity() {
            guard let t = entityType else { return }
            switch t {
            case "LINE":
                if let x1 = d(10), let y1 = d(20), let x2 = d(11), let y2 = d(21) {
                    drawing.entities.append(.line(CGPoint(x: x1, y: y1), CGPoint(x: x2, y: y2)))
                }
            case "CIRCLE":
                if let x = d(10), let y = d(20), let r = d(40) { drawing.entities.append(.circle(CGPoint(x: x, y: y), r)) }
            case "ARC":
                if let x = d(10), let y = d(20), let r = d(40), let s = d(50), let e = d(51) {
                    drawing.entities.append(.arc(CGPoint(x: x, y: y), r, startDeg: s, endDeg: e))
                }
            case "LWPOLYLINE":
                let xs = fields[10] ?? [], ys = fields[20] ?? []
                let pts = zip(xs, ys).compactMap { x, y in Double(x).flatMap { xx in Double(y).map { CGPoint(x: xx, y: $0) } } }
                let closed = (Int(fields[70]?.first ?? "0") ?? 0) & 1 == 1
                // TODO: bulge (code 42) arcs are drawn as straight segments.
                drawing.entities.append(.polyline(pts, closed: closed))
            case "POLYLINE":
                inPolyline = true; polyVertices = []
                polyClosed = (Int(fields[70]?.first ?? "0") ?? 0) & 1 == 1
            case "VERTEX":
                if let x = d(10), let y = d(20) { polyVertices.append(CGPoint(x: x, y: y)) }
            case "SEQEND":
                if inPolyline { drawing.entities.append(.polyline(polyVertices, closed: polyClosed)) }
                inPolyline = false
            default:
                drawing.unsupported[t, default: 0] += 1
            }
            entityType = nil; fields = [:]
        }

        var i = 0
        while i + 1 < lines.count {
            guard let code = Int(lines[i]) else { throw ParseError.malformed("bad group code '\(lines[i])' at line \(i + 1)") }
            let value = lines[i + 1]
            i += 2
            if code == 0 {
                flushEntity()
                if value == "SECTION" { section = "" }
                else if value == "ENDSEC" { section = "" }
                else if section == "ENTITIES" { entityType = value }
                continue
            }
            if code == 2 && section.isEmpty { section = value; continue }
            if section == "HEADER" {
                if code == 9 { pendingHeaderVar = value }
                else if code == 70, pendingHeaderVar == "$INSUNITS" {
                    switch Int(value) ?? 0 {
                    case 1: drawing.unitScale = 25.4
                    case 2: drawing.unitScale = 304.8
                    case 5: drawing.unitScale = 10
                    case 6: drawing.unitScale = 1000
                    default: drawing.unitScale = 1          // 4 = mm, 0 = unitless → assume mm
                    }
                }
                continue
            }
            if entityType != nil { fields[code, default: []].append(value) }
        }
        flushEntity()
        if drawing.unitScale != 1 { drawing.entities = drawing.entities.map { $0.scaled(drawing.unitScale) } }
        return drawing
    }
}

extension DXFDrawing.Entity {
    func scaled(_ k: Double) -> DXFDrawing.Entity {
        func s(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * k, y: p.y * k) }
        switch self {
        case .line(let a, let b): return .line(s(a), s(b))
        case .circle(let c, let r): return .circle(s(c), r * k)
        case .arc(let c, let r, let st, let en): return .arc(s(c), r * k, startDeg: st, endDeg: en)
        case .polyline(let p, let c): return .polyline(p.map(s), closed: c)
        }
    }
}
