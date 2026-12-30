import Foundation

public enum CSVExporter {
    public static let header = [
        "survey", "timestamp", "kind", "x_m", "y_m", "z_m", "room",
        "signal_source", "rssi_dbm", "noise_dbm", "snr_db", "estimated_bars", "channel", "band",
        "tx_rate_mbps", "rx_rate_mbps", "standard", "ssid", "bssid",
        "download_mbps", "upload_mbps", "latency_ms", "jitter_ms", "loaded_latency_ms", "bufferbloat_ms",
        "gateway_latency_ms", "gateway_jitter_ms", "gateway_loss", "server", "isp", "note",
    ]

    public static func csv(surveys: [SurveyArchive], plan: FloorPlan) -> String {
        let iso = ISO8601DateFormatter()
        var lines = [header.joined(separator: ",")]
        for survey in surveys {
            for s in survey.samples {
                let sig = s.signal, sp = s.speed
                let row: [String?] = [
                    survey.name, iso.string(from: s.timestamp), s.kind.rawValue,
                    num(s.position.x, 3), num(s.position.y, 3), num(s.position.z, 3),
                    plan.room(containing: s.planPoint)?.name,
                    sig?.source.rawValue, sig?.rssi.map(String.init), sig?.noise.map(String.init),
                    sig?.snr.map(String.init), sig?.estimatedBars.map(String.init), sig?.channel.map(String.init),
                    sig?.band?.rawValue, sig?.txRateMbps.map { num($0, 1) }, sig?.rxRateMbps.map { num($0, 1) },
                    sig?.standard, sig?.ssid, sig?.bssid,
                    sp?.downloadMbps.map { num($0, 2) }, sp?.uploadMbps.map { num($0, 2) },
                    sp?.latencyMs.map { num($0, 1) }, sp?.jitterMs.map { num($0, 1) },
                    sp?.loadedLatencyMs.map { num($0, 1) }, sp?.bufferbloatMs.map { num($0, 1) },
                    sp?.gatewayLatencyMs.map { num($0, 1) }, sp?.gatewayJitterMs.map { num($0, 1) },
                    sp?.gatewayLoss.map { num($0, 3) }, sp?.serverColo, sp?.isp, s.note,
                ]
                lines.append(row.map { escape($0 ?? "") }.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func num(_ v: Double, _ places: Int) -> String { String(format: "%.\(places)f", v) }

    /// RFC 4180 quoting, plus a leading quote for cells a spreadsheet would run as a formula.
    static func escape(_ s: String) -> String {
        var s = s
        if let f = s.first, "=+-@".contains(f), Double(s) == nil { s = "'" + s }
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

public struct BlueprintStyle: Sendable {
    public var background: String
    public var wall: String
    public var roomFill: String
    public var text: String
    public var accent: String

    /// White lines on blueprint blue.
    public static let blueprint = BlueprintStyle(background: "#1E4E8C", wall: "#FFFFFF", roomFill: "#2A5D9F",
                                                 text: "#E8F0FF", accent: "#FFD166")
    /// Dark lines on white, for printing.
    public static let clean = BlueprintStyle(background: "#FFFFFF", wall: "#1F2933", roomFill: "#F4F6F8",
                                             text: "#1F2933", accent: "#D9480F")
}

public enum SVGExporter {
    /// A scalable blueprint: rooms with names and areas, walls, doors with swings, windows, furniture
    /// outlines, and optionally a heatmap, sample dots and APs.
    public static func svg(plan: FloorPlan, style: BlueprintStyle = .blueprint, units: UnitSystem = .metric,
                           pixelsPerMetre: Double = 50, heatmap: HeatmapGrid<Double>? = nil,
                           metric: Metric? = nil, samples: [SurveySample] = [], accessPoints: [AccessPoint] = [],
                           suggested: [PlanPoint] = []) -> String {
        let margin = 1.0
        let b = (plan.bounds ?? Rect(enclosing: samples.map(\.planPoint)) ?? Rect(min: .zero, max: PlanPoint(1, 1)))
            .insetBy(-margin)
        let k = pixelsPerMetre
        func X(_ x: Double) -> String { f((x - b.min.x) * k) }
        func Y(_ y: Double) -> String { f((y - b.min.y) * k) }
        let w = b.width * k, h = b.height * k
        var out: [String] = []
        out.append(#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(f(w))" height="\#(f(h))" viewBox="0 0 \#(f(w)) \#(f(h))" font-family="-apple-system, Helvetica, Arial, sans-serif">"#)
        out.append(#"<rect width="100%" height="100%" fill="\#(style.background)"/>"#)

        for room in plan.rooms {
            let pts = room.polygon.points.map { "\(X($0.x)),\(Y($0.y))" }.joined(separator: " ")
            out.append(#"<polygon points="\#(pts)" fill="\#(style.roomFill)" stroke="none"/>"#)
        }

        if let heatmap, let metric {
            out.append(#"<g opacity="0.75">"#)
            // Merge horizontal runs of the same colour to keep the file small.
            for r in 0..<heatmap.rows {
                var c = 0
                while c < heatmap.columns {
                    guard let v = heatmap[column: c, row: r] else { c += 1; continue }
                    let color = ColorRamp.quality.color(at: metric.normalized(v)).hex
                    var end = c + 1
                    while end < heatmap.columns, let v2 = heatmap[column: end, row: r],
                          ColorRamp.quality.color(at: metric.normalized(v2)).hex == color { end += 1 }
                    let x0 = heatmap.origin.x + Double(c) * heatmap.cellSize
                    let y0 = heatmap.origin.y + Double(r) * heatmap.cellSize
                    out.append(#"<rect x="\#(X(x0))" y="\#(Y(y0))" width="\#(f(Double(end - c) * heatmap.cellSize * k + 0.5))" height="\#(f(heatmap.cellSize * k + 0.5))" fill="\#(color)"/>"#)
                    c = end
                }
            }
            out.append("</g>")
        }

        for o in plan.objects {
            let pts = o.corners.map { "\(X($0.x)),\(Y($0.y))" }.joined(separator: " ")
            out.append(#"<polygon points="\#(pts)" fill="none" stroke="\#(style.wall)" stroke-opacity="0.5" stroke-dasharray="4 3" stroke-width="1"/>"#)
        }

        for wall in plan.walls {
            let s = wall.segment
            out.append(#"<line x1="\#(X(s.a.x))" y1="\#(Y(s.a.y))" x2="\#(X(s.b.x))" y2="\#(Y(s.b.y))" stroke="\#(style.wall)" stroke-width="\#(wall.isExterior ? 6 : 4)" stroke-linecap="square"/>"#)
        }

        for o in plan.openings {
            let s = o.segment
            switch o.kind {
            case .door, .opening:
                // Cut the wall, then draw the swing for doors.
                out.append(#"<line x1="\#(X(s.a.x))" y1="\#(Y(s.a.y))" x2="\#(X(s.b.x))" y2="\#(Y(s.b.y))" stroke="\#(style.roomFill)" stroke-width="8"/>"#)
                if o.kind == .door {
                    let r = s.length
                    let open = s.a + s.normal * r
                    out.append(#"<path d="M \#(X(s.a.x)) \#(Y(s.a.y)) L \#(X(open.x)) \#(Y(open.y)) A \#(f(r * k)) \#(f(r * k)) 0 0 1 \#(X(s.b.x)) \#(Y(s.b.y))" fill="none" stroke="\#(style.wall)" stroke-width="1"/>"#)
                }
            case .window:
                let n = s.normal * (2.5 / k)
                for side in [-1.0, 1.0] {
                    let a = s.a + n * side, bb = s.b + n * side
                    out.append(#"<line x1="\#(X(a.x))" y1="\#(Y(a.y))" x2="\#(X(bb.x))" y2="\#(Y(bb.y))" stroke="\#(style.accent)" stroke-width="1.5"/>"#)
                }
            }
        }

        // Wall dimensions on exterior walls only, to keep the drawing readable.
        for wall in plan.walls where wall.isExterior && wall.segment.length >= 1 {
            let s = wall.segment
            var n = s.normal
            if plan.isOnFloor(s.midpoint + n * 0.3) { n = n * -1 }
            let p = s.midpoint + n * 0.35
            var deg = s.angle * 180 / .pi
            if deg > 90 { deg -= 180 }
            out.append(#"<text x="\#(X(p.x))" y="\#(Y(p.y))" fill="\#(style.text)" font-size="11" text-anchor="middle" dominant-baseline="middle" transform="rotate(\#(f(deg)) \#(X(p.x)) \#(Y(p.y)))">\#(xml(units.length(s.length)))</text>"#)
        }

        for room in plan.rooms {
            let c = room.polygon.centroid
            out.append(#"<text x="\#(X(c.x))" y="\#(Y(c.y))" fill="\#(style.text)" font-size="14" font-weight="600" text-anchor="middle">\#(xml(room.name))</text>"#)
            out.append(#"<text x="\#(X(c.x))" y="\#(f((c.y - b.min.y) * k + 16))" fill="\#(style.text)" font-size="11" text-anchor="middle">\#(xml(units.area(room.area)))</text>"#)
        }

        for s in samples where s.kind == .point {
            let p = s.planPoint
            let v = metric.flatMap { $0.value(of: s) }
            let fill = (v.flatMap { val in metric.map { ColorRamp.quality.color(at: $0.normalized(val)).hex } }) ?? style.accent
            out.append(#"<circle cx="\#(X(p.x))" cy="\#(Y(p.y))" r="6" fill="\#(fill)" stroke="black" stroke-opacity="0.5"/>"#)
            if let v, let metric {
                out.append(#"<text x="\#(X(p.x))" y="\#(f((p.y - b.min.y) * k - 9))" fill="\#(style.text)" font-size="10" text-anchor="middle">\#(xml(metric.format(v)))</text>"#)
            }
        }

        for ap in accessPoints {
            let p = ap.planPoint
            out.append(#"<circle cx="\#(X(p.x))" cy="\#(Y(p.y))" r="10" fill="\#(style.accent)" stroke="\#(style.wall)" stroke-width="2"/>"#)
            out.append(#"<text x="\#(X(p.x))" y="\#(Y(p.y))" fill="black" font-size="11" font-weight="700" text-anchor="middle" dominant-baseline="central">\#(ap.kind == .router ? "R" : "N")</text>"#)
        }
        for p in suggested {
            out.append(#"<circle cx="\#(X(p.x))" cy="\#(Y(p.y))" r="12" fill="none" stroke="\#(style.accent)" stroke-width="2" stroke-dasharray="4 3"/>"#)
        }

        out.append("</svg>")
        return out.joined(separator: "\n") + "\n"
    }

    static func f(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// AutoCAD R12 ASCII DXF, in metres, which every CAD tool opens. DXF's Y axis points up while plan Y
/// (world Z) points toward the viewer, so Y is negated to keep the drawing unmirrored.
public enum DXFExporter {
    public static func dxf(plan: FloorPlan, samples: [SurveySample] = [], accessPoints: [AccessPoint] = [],
                           units: UnitSystem = .metric) -> String {
        var o: [String] = []
        func pair(_ code: Int, _ value: String) { o.append(String(code)); o.append(value) }
        func n(_ v: Double) -> String { String(format: "%.4f", v) }
        func line(_ s: Segment, layer: String) {
            pair(0, "LINE"); pair(8, layer)
            pair(10, n(s.a.x)); pair(20, n(-s.a.y)); pair(30, "0.0")
            pair(11, n(s.b.x)); pair(21, n(-s.b.y)); pair(31, "0.0")
        }
        func text(_ p: PlanPoint, _ height: Double, _ value: String, layer: String) {
            pair(0, "TEXT"); pair(8, layer)
            pair(10, n(p.x)); pair(20, n(-p.y)); pair(30, "0.0"); pair(40, n(height))
            pair(1, value.replacingOccurrences(of: "\n", with: " "))
        }
        func circle(_ p: PlanPoint, _ r: Double, layer: String) {
            pair(0, "CIRCLE"); pair(8, layer)
            pair(10, n(p.x)); pair(20, n(-p.y)); pair(30, "0.0"); pair(40, n(r))
        }

        pair(0, "SECTION"); pair(2, "HEADER")
        pair(9, "$ACADVER"); pair(1, "AC1009")
        pair(9, "$INSUNITS"); pair(70, "6") // metres
        pair(0, "ENDSEC")

        pair(0, "SECTION"); pair(2, "TABLES")
        pair(0, "TABLE"); pair(2, "LAYER"); pair(70, "7")
        for (name, color) in [("WALLS", 7), ("DOORS", 3), ("WINDOWS", 5), ("OBJECTS", 8), ("ROOMS", 2), ("SAMPLES", 1), ("ACCESS_POINTS", 6)] {
            pair(0, "LAYER"); pair(2, name); pair(70, "0"); pair(62, String(color)); pair(6, "CONTINUOUS")
        }
        pair(0, "ENDTAB")
        pair(0, "ENDSEC")

        pair(0, "SECTION"); pair(2, "ENTITIES")
        for w in plan.walls { line(w.segment, layer: "WALLS") }
        for op in plan.openings { line(op.segment, layer: op.kind == .window ? "WINDOWS" : "DOORS") }
        for obj in plan.objects { Polygon(obj.corners).edges.forEach { line($0, layer: "OBJECTS") } }
        for room in plan.rooms {
            let c = room.polygon.centroid
            text(c, 0.25, room.name, layer: "ROOMS")
            text(c + PlanPoint(0, 0.35), 0.18, units.area(room.area), layer: "ROOMS")
        }
        for s in samples where s.kind == .point {
            circle(s.planPoint, 0.1, layer: "SAMPLES")
            if let r = s.signal?.rssi { text(s.planPoint + PlanPoint(0.15, 0), 0.12, "\(r) dBm", layer: "SAMPLES") }
        }
        for ap in accessPoints {
            circle(ap.planPoint, 0.2, layer: "ACCESS_POINTS")
            text(ap.planPoint + PlanPoint(0.25, 0), 0.15, ap.name, layer: "ACCESS_POINTS")
        }
        pair(0, "ENDSEC")
        pair(0, "EOF")
        return o.joined(separator: "\n") + "\n"
    }
}
