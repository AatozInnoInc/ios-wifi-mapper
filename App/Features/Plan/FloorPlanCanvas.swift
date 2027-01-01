import SwiftUI
import WiFiMapperCore

enum PlanStyle {
    /// In the theme's colors.
    case blueprint
    case clean
    /// The theme's, see-through.
    case minimap
}

/// Things drawn on top of the plan.
struct PlanOverlay {
    var heatmap: (image: CGImage, bounds: Rect)?
    var backgroundImage: PlatformImage?
    var samples: [SurveySample] = []
    var metric: Metric?
    var accessPoints: [AccessPoint] = []
    /// Suggested router or node spots (dashed green rings).
    var suggestions: [PlanPoint] = []
    /// Problem spots (red rings).
    var highlights: [PlanPoint] = []
    var highlightRooms: Set<UUID> = []
    /// The phone's position and heading, for the live minimap.
    var you: (point: PlanPoint, heading: Double)?
    /// Where to test next.
    var nextHint: PlanPoint?
    var selectedSample: UUID?
    /// Points tapped during image calibration.
    var markers: [PlanPoint] = []
    /// Where readings were taken while looking for a device.
    var visited: [PlanPoint] = []
    /// Where that device probably is, and how far out that could be (metres).
    var target: (point: PlanPoint, radius: Double)?
}

/// Maps plan metres to view points: rotate about the content centre, scale to fit, then zoom and pan.
struct PlanTransform {
    var center: PlanPoint
    var angle: Double
    var scale: Double
    var origin: CGPoint

    init(content: Rect, angle: Double, size: CGSize, zoom: Double, pan: CGSize, padding: Double = 24) {
        self.center = content.center
        self.angle = angle
        let c = cos(angle), s = sin(angle)
        // Extent of the rotated content box.
        let hw = content.width / 2, hh = content.height / 2
        let w = 2 * (abs(hw * c) + abs(hh * s)), h = 2 * (abs(hw * s) + abs(hh * c))
        let fit = min((Double(size.width) - padding * 2) / max(w, 0.5), (Double(size.height) - padding * 2) / max(h, 0.5))
        scale = max(fit, 1) * zoom
        origin = CGPoint(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height)
    }

    func view(_ p: PlanPoint) -> CGPoint {
        let d = p - center
        let c = cos(angle), s = sin(angle)
        return CGPoint(x: origin.x + CGFloat((d.x * c - d.y * s) * scale),
                       y: origin.y + CGFloat((d.x * s + d.y * c) * scale))
    }

    func plan(_ v: CGPoint) -> PlanPoint {
        let qx = Double(v.x - origin.x) / scale, qy = Double(v.y - origin.y) / scale
        let c = cos(-angle), s = sin(-angle)
        return center + PlanPoint(qx * c - qy * s, qx * s + qy * c)
    }

    /// The same mapping as an affine transform, for drawing images in plan space.
    var affine: CGAffineTransform {
        let c = cos(angle) * scale, s = sin(angle) * scale
        let o = view(.zero)
        return CGAffineTransform(a: CGFloat(c), b: CGFloat(s), c: CGFloat(-s), d: CGFloat(c), tx: o.x, ty: o.y)
    }
}

struct FloorPlanCanvas: View {
    var plan: FloorPlan
    var overlay = PlanOverlay()
    var style: PlanStyle = .blueprint
    var units: UnitSystem = .metric
    var showDimensions = true
    var rotateToWalls = true
    var interactive = true
    /// Called with the plan point the user tapped.
    var onTap: ((PlanPoint) -> Void)?
    /// When set, dragging moves a point (e.g. a what-if router) instead of panning.
    var onDragPoint: ((PlanPoint) -> Void)?
    /// Keeps the view centred on this point (the minimap follows the phone).
    var follow: PlanPoint?

    @ThemePalette private var palette
    @Environment(\.darkTheme) private var theme
    @State private var zoom = 1.0
    @State private var steadyZoom = 1.0
    @State private var pan = CGSize.zero
    @State private var steadyPan = CGSize.zero

    private var colors: PlanColors {
        switch style {
        case .blueprint: palette.plan
        case .clean: .clean
        case .minimap: theme.palette.plan.overCamera
        }
    }

    /// Routers and suggestions, and "you are here". Fixed colors on a plan, and the theme's over the camera.
    private var markers: (router: Color, letter: Color, suggestion: Color, you: Color, next: Color) {
        guard style == .minimap else { return (.orange, .black, .green, .blue, .cyan) }
        let accent = theme.palette.accent ?? Color(.accent)
        return (accent, theme.palette.overCamera, accent, theme.palette.find.cool, theme.palette.find.hot)
    }

    private var contentBounds: Rect {
        var pts: [PlanPoint] = []
        if let b = plan.bounds { pts += [b.min, b.max] }
        pts += overlay.samples.map(\.planPoint)
        pts += overlay.accessPoints.map(\.planPoint)
        pts += overlay.suggestions
        if let you = overlay.you { pts.append(you.point) }
        if let h = overlay.heatmap?.bounds, plan.isEmpty { pts += [h.min, h.max] }
        guard let r = Rect(enclosing: pts) else { return Rect(min: PlanPoint(-3, -3), max: PlanPoint(3, 3)) }
        return r.width < 2 && r.height < 2 ? r.insetBy(-2) : r.insetBy(-0.3)
    }

    private func transform(for size: CGSize) -> PlanTransform {
        var t = PlanTransform(content: contentBounds, angle: rotateToWalls ? -plan.dominantAngle : 0, size: size,
                              zoom: zoom, pan: pan)
        if let follow {
            let v = t.view(follow)
            t.origin.x += size.width / 2 - v.x
            t.origin.y += size.height / 2 - v.y
        }
        return t
    }

    var body: some View {
        GeometryReader { geo in
            let t = transform(for: geo.size)
            Canvas { ctx, size in
                draw(in: ctx, size: size, t: t)
            }
            .contentShape(Rectangle())
            .gesture(panZoomGesture(t: t), including: interactive ? .all : .subviews)
            .onTapGesture(coordinateSpace: .local) { location in
                onTap?(t.plan(location))
            }
        }
        .background(colors.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        let rooms = plan.rooms.map(\.name).joined(separator: ", ")
        return "Floor plan" + (rooms.isEmpty ? "" : " with \(rooms)") + ", \(overlay.samples.count) test points"
    }

    private func panZoomGesture(t: PlanTransform) -> some Gesture {
        let drag = DragGesture(minimumDistance: 4)
            .onChanged { v in
                if let onDragPoint {
                    onDragPoint(t.plan(v.location))
                } else {
                    pan = CGSize(width: steadyPan.width + v.translation.width, height: steadyPan.height + v.translation.height)
                }
            }
            .onEnded { _ in steadyPan = pan }
        let magnify = MagnifyGesture()
            .onChanged { v in zoom = min(8, max(0.5, steadyZoom * v.magnification)) }
            .onEnded { _ in steadyZoom = zoom }
        return drag.simultaneously(with: magnify)
    }

    // MARK: Drawing

    private func draw(in context: GraphicsContext, size: CGSize, t: PlanTransform) {
        // Plan-space images (calibrated floor plan, heatmap).
        var imageCtx = context
        imageCtx.concatenate(t.affine)
        if let bg = plan.background, let img = overlay.backgroundImage {
            let r = bg.planBounds
            imageCtx.draw(Image(platformImage: img).interpolation(.high),
                          in: CGRect(x: r.min.x, y: r.min.y, width: r.width, height: r.height))
        }

        for room in plan.rooms {
            let path = polygonPath(room.polygon.points, t)
            context.fill(path, with: .color(overlay.highlightRooms.contains(room.id) ? Color.red.opacity(0.25) : colors.room))
        }

        if let hm = overlay.heatmap {
            let r = hm.bounds
            imageCtx.draw(Image(decorative: hm.image, scale: 1).interpolation(.high),
                          in: CGRect(x: r.min.x, y: r.min.y, width: r.width, height: r.height))
        }

        let lineScale = max(0.6, min(1.6, t.scale / 40))
        for o in plan.objects {
            context.stroke(polygonPath(o.corners, t), with: .color(colors.wall.opacity(0.45)),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }

        for w in plan.walls {
            var p = Path()
            p.move(to: t.view(w.segment.a))
            p.addLine(to: t.view(w.segment.b))
            context.stroke(p, with: .color(colors.wall),
                           style: StrokeStyle(lineWidth: (w.isExterior ? 4 : 2.5) * lineScale, lineCap: .square))
        }

        for o in plan.openings {
            let a = t.view(o.segment.a), b = t.view(o.segment.b)
            switch o.kind {
            case .door, .opening:
                var cut = Path()
                cut.move(to: a)
                cut.addLine(to: b)
                context.stroke(cut, with: .color(colors.room), lineWidth: 5 * lineScale)
                if o.kind == .door {
                    let r = o.segment.length
                    let open = t.view(o.segment.a + o.segment.normal * r)
                    var swing = Path()
                    swing.move(to: a)
                    swing.addLine(to: open)
                    let start = atan2(open.y - a.y, open.x - a.x), end = atan2(b.y - a.y, b.x - a.x)
                    swing.addArc(center: a, radius: hypot(open.x - a.x, open.y - a.y),
                                 startAngle: .radians(start), endAngle: .radians(end),
                                 clockwise: shortestIsClockwise(start, end))
                    context.stroke(swing, with: .color(colors.wall.opacity(0.7)), lineWidth: 1)
                }
            case .window:
                var p = Path()
                p.move(to: a)
                p.addLine(to: b)
                context.stroke(p, with: .color(colors.window), lineWidth: 3 * lineScale)
            }
        }

        if showDimensions {
            for w in plan.walls where w.isExterior && w.segment.length >= 1 {
                var n = w.segment.normal
                if plan.isOnFloor(w.segment.midpoint + n * 0.3) { n = n * -1 }
                let p = t.view(w.segment.midpoint + n * (14 / t.scale))
                context.draw(Text(units.length(w.segment.length)).font(.system(size: 9)).foregroundStyle(colors.text.opacity(0.8)), at: p)
            }
        }

        for room in plan.rooms where t.scale > 18 {
            let c = t.view(room.polygon.centroid)
            context.draw(Text(room.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.text), at: c)
            context.draw(Text(units.area(room.area)).font(.system(size: 9)).foregroundStyle(colors.text.opacity(0.8)),
                         at: CGPoint(x: c.x, y: c.y + 14))
        }

        if let next = overlay.nextHint {
            let c = t.view(next)
            let ring = Path(ellipseIn: CGRect(x: c.x - 12, y: c.y - 12, width: 24, height: 24))
            context.stroke(ring, with: .color(markers.next), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        }

        for s in overlay.samples {
            let c = t.view(s.planPoint)
            let value = overlay.metric.flatMap { $0.value(of: s) }
            let fill: Color = value.flatMap { v in overlay.metric.map { $0.color(for: v) } }
                ?? s.signal?.estimatedBars.map { ColorRamp.quality.color(at: Double($0) / 4).color } ?? .gray
            let r: CGFloat = s.kind == .walk ? 2.5 : 6
            context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(fill))
            if s.kind == .point {
                context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                               with: .color(.black.opacity(0.5)), lineWidth: 1)
            }
            if s.id == overlay.selectedSample {
                context.stroke(Path(ellipseIn: CGRect(x: c.x - 11, y: c.y - 11, width: 22, height: 22)),
                               with: .color(.white), lineWidth: 2.5)
            }
        }

        for h in overlay.highlights {
            let c = t.view(h)
            context.stroke(Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20)), with: .color(.red), lineWidth: 2)
        }

        for ap in overlay.accessPoints {
            let c = t.view(ap.planPoint)
            context.fill(Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20)),
                         with: .color(markers.router.opacity(ap.isEstimated ? 0.6 : 1)))
            context.stroke(Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20)), with: .color(.white), lineWidth: 1.5)
            context.draw(Text(ap.kind == .router ? "R" : "N").font(.system(size: 11, weight: .bold)).foregroundStyle(markers.letter), at: c)
        }

        for sgt in overlay.suggestions {
            let c = t.view(sgt)
            context.stroke(Path(ellipseIn: CGRect(x: c.x - 13, y: c.y - 13, width: 26, height: 26)),
                           with: .color(markers.suggestion), style: StrokeStyle(lineWidth: 2.5, dash: [5, 3]))
            if style == .minimap { continue } // Too small for words, and it's labelled in AR.
            context.draw(Text("Suggested").font(.system(size: 9, weight: .semibold)).foregroundStyle(markers.suggestion),
                         at: CGPoint(x: c.x, y: c.y + 20))
        }

        for (i, m) in overlay.markers.enumerated() {
            let c = t.view(m)
            context.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.yellow))
            context.draw(Text(i == 0 ? "A" : "B").font(.system(size: 10, weight: .bold)), at: CGPoint(x: c.x, y: c.y - 14))
        }

        for v in overlay.visited {
            let c = t.view(v)
            context.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(theme.palette.find.cool))
        }
        if let target = overlay.target {
            let c = t.view(target.point), r = target.radius * t.scale
            let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            context.fill(ring, with: .color(theme.palette.find.warm.opacity(0.22)))
            context.stroke(ring, with: .color(theme.palette.find.warm), lineWidth: 2)
            context.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(theme.palette.find.warm))
            context.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.white), lineWidth: 2)
        }

        if let you = overlay.you {
            let c = t.view(you.point)
            let heading = you.heading + t.angle
            var cone = Path()
            cone.move(to: c)
            cone.addArc(center: c, radius: 22, startAngle: .radians(heading - 0.45), endAngle: .radians(heading + 0.45), clockwise: false)
            cone.closeSubpath()
            context.fill(cone, with: .color(markers.you.opacity(0.35)))
            context.fill(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(markers.you))
            context.stroke(Path(ellipseIn: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)), with: .color(.white), lineWidth: 2)
        }
    }

    private func polygonPath(_ points: [PlanPoint], _ t: PlanTransform) -> Path {
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: t.view(first))
        for q in points.dropFirst() { p.addLine(to: t.view(q)) }
        p.closeSubpath()
        return p
    }

    /// SwiftUI arcs take a direction; the door swing should take the short way round.
    private func shortestIsClockwise(_ start: Double, _ end: Double) -> Bool {
        var d = end - start
        while d > .pi { d -= 2 * .pi }
        while d < -.pi { d += 2 * .pi }
        return d < 0
    }
}
