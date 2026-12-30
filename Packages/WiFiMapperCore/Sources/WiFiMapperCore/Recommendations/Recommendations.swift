import Foundation

public struct Recommendation: Codable, Hashable, Identifiable, Sendable {
    public enum Severity: Int, Codable, Comparable, Sendable {
        case good, info, warning, critical
        public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    /// Stable per rule (plus a suffix when a rule fires more than once), so the UI can remember dismissals.
    public var id: String
    public var severity: Severity
    public var title: String
    /// What was found, with the numbers behind it.
    public var detail: String
    /// What to do about it.
    public var action: String
    /// Spots to highlight on the plan.
    public var highlights: [PlanPoint]
    public var roomIDs: [UUID]
    /// Where to put a router or node, for placement advice (shown as a ghost router in AR).
    public var suggestedPosition: PlanPoint?

    public init(id: String, severity: Severity, title: String, detail: String, action: String,
                highlights: [PlanPoint] = [], roomIDs: [UUID] = [], suggestedPosition: PlanPoint? = nil) {
        self.id = id
        self.severity = severity
        self.title = title
        self.detail = detail
        self.action = action
        self.highlights = highlights
        self.roomIDs = roomIDs
        self.suggestedPosition = suggestedPosition
    }
}

public struct InsightContext: Sendable {
    public var plan: FloorPlan
    public var samples: [SurveySample]
    /// APs the user marked. If empty, the engine estimates them from the samples.
    public var accessPoints: [AccessPoint]
    public var grade: SignalGrade
    /// The download speed the user pays for, if they told us.
    public var subscribedDownloadMbps: Double?
    /// World Y of the floor (from RoomPlan), used to judge how high the router sits.
    public var floorY: Double?
    public var units: UnitSystem

    public init(plan: FloorPlan, samples: [SurveySample], accessPoints: [AccessPoint] = [],
                grade: SignalGrade = .standard, subscribedDownloadMbps: Double? = nil, floorY: Double? = nil,
                units: UnitSystem = .metric) {
        self.plan = plan
        self.samples = samples
        self.accessPoints = accessPoints
        self.grade = grade
        self.subscribedDownloadMbps = subscribedDownloadMbps
        self.floorY = floorY
        self.units = units
    }
}

public struct InsightResult: Sendable {
    public var recommendations: [Recommendation]
    /// The model fitted to the measurements (or `typical` if there weren't enough).
    public var model: PathLossModel
    public var modelIsFitted: Bool
    /// The router used for placement advice: the marked one, else the best estimate.
    public var router: PlanPoint?
    public var routerIsEstimated: Bool
    public var estimatedAccessPoints: [EstimatedAccessPoint]
    public var currentCoverage: Double?
    public var bestSingle: PlacementResult?
    public var suggestedNode: PlacementResult?
}

/// Explainable rules over a survey. Each rule reads measurements and plan geometry and says what it saw.
public enum InsightEngine {
    static let enclosingObjects: Set<String> = ["storage", "television", "refrigerator", "oven", "dishwasher",
                                                "washerDryer", "fireplace", "stove"]

    public static func evaluate(_ ctx: InsightContext) -> InsightResult {
        let points = ctx.samples.filter { $0.kind == .point }
        let measured = points.filter { $0.signal?.rssi != nil }
        var recs: [Recommendation] = []
        let fmt = ctx.units

        // Data sufficiency.
        if points.count < 5 {
            recs.append(Recommendation(
                id: "more-samples", severity: .info, title: "Take more measurements",
                detail: "Only \(points.count) test point\(points.count == 1 ? "" : "s") so far.",
                action: "Test at least once in every room and near the router; 3 m apart works well."))
        }
        if !points.isEmpty && measured.isEmpty {
            recs.append(Recommendation(
                id: "no-dbm", severity: .info, title: "Signal strength is estimated",
                detail: "No measured dBm readings yet, so bars are estimated from latency and speed.",
                action: "Install the WiFi Mapper Shortcut in Settings to record real signal strength."))
        }

        // Model and AP positions.
        let estimated = APLocator.locateAll(measured, plan: ctx.plan)
        let marked = ctx.accessPoints
        let routerAP = marked.first { $0.kind == .router } ?? marked.first
        let router = routerAP?.planPoint ?? estimated.max(by: { $0.fit.sampleCount < $1.fit.sampleCount })?.position
        let allAPs = marked.isEmpty ? estimated.map(\.position) : marked.map(\.planPoint)

        var model = PathLossModel.typical
        var fitted = false
        if let router {
            let near = measured.filter { s in
                // Use samples associated with the router, when we know its BSSIDs.
                guard let ap = routerAP, !ap.bssids.isEmpty, let b = s.signal?.bssid else { return true }
                return ap.bssids.contains(b)
            }
            if let fit = PathLossFitter.fit(ap: router, samples: near.map { ($0.planPoint, Double($0.signal!.rssi!)) },
                                            plan: ctx.plan), fit.sampleCount >= 5 {
                model = fit.model
                fitted = true
            }
        }

        // Dead zones by room.
        let good = Double(ctx.grade.good), fair = Double(ctx.grade.fair)
        var deadRooms: [(Room, String)] = []
        for room in ctx.plan.rooms {
            let inside = points.filter { room.polygon.contains($0.planPoint) }
            if let rssi = Stats.median(inside.compactMap { Metric.rssi.value(of: $0) }), rssi < fair {
                deadRooms.append((room, "\(room.name) (\(Int(rssi)) dBm)"))
            } else if let dl = Stats.median(inside.compactMap { Metric.download.value(of: $0) }), dl < 5 {
                deadRooms.append((room, "\(room.name) (\(Metric.download.format(dl)))"))
            }
        }
        let weakPoints = points.filter { s in
            if let r = s.signal?.rssi { return Double(r) < fair }
            if let b = s.signal?.estimatedBars { return b <= 1 }
            return false
        }
        if !deadRooms.isEmpty {
            recs.append(Recommendation(
                id: "dead-zones", severity: .critical, title: "Weak spots in \(deadRooms.count) room\(deadRooms.count == 1 ? "" : "s")",
                detail: "Signal or speed is poor in " + deadRooms.map(\.1).joined(separator: ", ") + ".",
                action: "Move the router closer to these rooms, or add a mesh node (see below).",
                highlights: weakPoints.map(\.planPoint), roomIDs: deadRooms.map(\.0.id)))
        } else if weakPoints.count >= 2 {
            recs.append(Recommendation(
                id: "dead-zones", severity: .warning, title: "\(weakPoints.count) weak spots",
                detail: "\(weakPoints.count) test points are below \(ctx.grade.fair) dBm.",
                action: "Check the heatmap for where coverage drops off.", highlights: weakPoints.map(\.planPoint)))
        }

        // Placement.
        var current: PlacementResult?
        var best: PlacementResult?
        var node: PlacementResult?
        if let router, !ctx.plan.isEmpty {
            current = PlacementOptimizer.coverage(aps: allAPs.isEmpty ? [router] : allAPs, model: model,
                                                  plan: ctx.plan, threshold: good)
            best = PlacementOptimizer.bestSingle(model: model, plan: ctx.plan, threshold: good)
            let routerOnly = PlacementOptimizer.coverage(aps: [router], model: model, plan: ctx.plan, threshold: good)
            if let best, let routerOnly, best.coverage - routerOnly.coverage >= 0.10,
               best.position.distance(to: router) >= 2 {
                recs.append(Recommendation(
                    id: "move-router", severity: .warning, title: "Move the router",
                    detail: "From where it is, the router covers about \(pct(routerOnly.coverage)) of the floor at \(ctx.grade.good) dBm or better. "
                        + "At the marked spot (\(fmt.length(best.position.distance(to: router))) away) the model predicts \(pct(best.coverage)).",
                    action: "Try the router at the marked spot, then re-test.",
                    highlights: [router], suggestedPosition: best.position))
            }
            let centroid = floorCentroid(ctx.plan)
            if !ctx.plan.floorPolygons.isEmpty,
               let diag = ctx.plan.bounds.map({ ($0.width * $0.width + $0.height * $0.height).squareRoot() }),
               router.distance(to: centroid) > 0.35 * diag, !recs.contains(where: { $0.id == "move-router" }) {
                recs.append(Recommendation(
                    id: "router-off-center", severity: .info, title: "The router is at one end of the floor",
                    detail: "It's \(fmt.length(router.distance(to: centroid))) from the middle of the floor; signal spreads in all directions, so half of it leaves the building.",
                    action: "A more central spot evens out coverage.", highlights: [router], suggestedPosition: centroid))
            }
            let coverageWithAll = current?.coverage ?? 0
            if coverageWithAll < 0.9,
               let n = PlacementOptimizer.bestAdditional(existing: allAPs.isEmpty ? [router] : allAPs, model: model,
                                                         plan: ctx.plan, threshold: good),
               n.coverage - coverageWithAll >= 0.05 {
                node = n
                recs.append(Recommendation(
                    id: "add-node", severity: coverageWithAll < 0.7 ? .warning : .info, title: "Add a mesh node",
                    detail: "About \(pct(coverageWithAll)) of the floor gets \(ctx.grade.good) dBm or better. A node at the marked spot would raise that to \(pct(n.coverage)) and still hear the router well.",
                    action: "Place a mesh node or access point at the marked spot. Prefer mesh over a plug-in extender; extenders halve speed.",
                    suggestedPosition: n.position))
            }

            // Exterior wall.
            if let wall = ctx.plan.walls.filter(\.isExterior).min(by: { $0.segment.distance(to: router) < $1.segment.distance(to: router) }),
               wall.segment.distance(to: router) < 0.6 {
                recs.append(Recommendation(
                    id: "router-exterior-wall", severity: .info, title: "The router is against an outside wall",
                    detail: "Part of its signal goes outdoors.", action: "Move it toward the inside of the home if you can.",
                    highlights: [router]))
            }

            // Enclosed by furniture or appliances.
            let blockers = ctx.plan.objects.filter { o in
                enclosingObjects.contains(o.category)
                    && (o.polygon.contains(router) || o.polygon.edges.contains { $0.distance(to: router) < 0.5 })
            }
            if let b = blockers.first {
                let name = objectName(b.category)
                recs.append(Recommendation(
                    id: "router-enclosed", severity: .warning, title: "The router is next to a \(name)",
                    detail: "Cabinets, TVs and appliances block and reflect Wi-Fi.",
                    action: "Move the router into the open, at least 1 m from the \(name).", highlights: [router]))
            }

            // Height.
            if let ap = routerAP, let floorY = ctx.floorY ?? estimatedFloorY(points) {
                let h = ap.position.y - floorY
                if h < 0.6 {
                    recs.append(Recommendation(
                        id: "router-low", severity: .warning, title: "The router is close to the floor",
                        detail: "It sits about \(fmt.length(max(h, 0))) up. Furniture and people absorb signal at that height.",
                        action: "Put it on a shelf or wall mount, 1–2 m up.", highlights: [ap.planPoint]))
                }
            }
        }

        // ISP versus Wi-Fi.
        let strong = points.filter { s in
            if let r = s.signal?.rssi { return r >= ctx.grade.excellent - 5 }
            return (s.signal?.estimatedBars ?? 0) >= 4
        }
        if let strongDL = Stats.median(strong.compactMap { $0.speed?.downloadMbps }) {
            if let plan = ctx.subscribedDownloadMbps, strongDL < plan * 0.6 {
                let gw = Stats.median(strong.compactMap { $0.speed?.gatewayLatencyMs })
                let wifiFine = gw.map { $0 < 10 } ?? true
                recs.append(Recommendation(
                    id: "isp-bottleneck", severity: .warning,
                    title: wifiFine ? "Your internet connection is slower than your plan" : "Speed is low even near the router",
                    detail: "Next to the router you get \(Metric.download.format(strongDL)) of the \(Metric.download.format(plan)) you pay for"
                        + (gw.map { ", while the router answers in \(Metric.latency.format($0))." } ?? "."),
                    action: wifiFine ? "Restart the modem, test with a cable, and contact your ISP if it stays low."
                        : "Update the router's firmware and check its settings (Wi-Fi 5/6 mode, 80 MHz channels)."))
            } else {
                let rest = points.filter { s in !strong.contains(where: { $0.id == s.id }) }
                if let restDL = Stats.median(rest.compactMap { $0.speed?.downloadMbps }), strong.count >= 2, rest.count >= 3,
                   restDL >= strongDL * 0.85, strongDL < 150 {
                    recs.append(Recommendation(
                        id: "isp-cap", severity: .info, title: "Your internet plan sets the speed, not Wi-Fi",
                        detail: "Download is about the same next to the router (\(Metric.download.format(strongDL))) and farther away (\(Metric.download.format(restDL))).",
                        action: "Wi-Fi changes won't make the internet faster; a faster plan would."))
                }
            }
        }
        if let gw = Stats.median(points.compactMap { $0.speed?.gatewayLatencyMs }),
           let net = Stats.median(points.compactMap { $0.speed?.latencyMs }), gw < 10, net > 60 {
            recs.append(Recommendation(
                id: "isp-latency", severity: .info, title: "Latency comes from the internet connection",
                detail: "The router answers in \(Metric.latency.format(gw)) but the internet takes \(Metric.latency.format(net)).",
                action: "That's outside the home network; your ISP or connection type (e.g. satellite) sets it."))
        }

        // Interference and congestion.
        if let noise = Stats.median(points.compactMap { $0.signal?.noise.map(Double.init) }), noise > -82 {
            recs.append(Recommendation(
                id: "high-noise", severity: .warning, title: "High background noise",
                detail: "Median noise is \(Int(noise)) dBm (under -90 is typical).",
                action: "Change the Wi-Fi channel, use 5 GHz, and keep the router away from microwaves, cordless phones and baby monitors."))
        }
        let strongJitter = points.compactMap { s -> Double? in
            guard let r = s.signal?.rssi, r >= ctx.grade.good else { return nil }
            return s.speed?.gatewayJitterMs
        }
        if let j = Stats.median(strongJitter), j > 15 {
            recs.append(Recommendation(
                id: "congestion", severity: .warning, title: "Unstable connection despite good signal",
                detail: "Router round trips vary by \(Metric.jitter.format(j)) where the signal is good, a sign of a busy or noisy channel.",
                action: "Switch to a less crowded channel (or let the router pick), and prefer 5 or 6 GHz."))
        }

        // Bufferbloat.
        if let bloat = Stats.median(points.compactMap { $0.speed?.bufferbloatMs }) {
            if bloat > 100 {
                recs.append(Recommendation(
                    id: "bufferbloat", severity: .warning, title: "Lag spikes under load (bufferbloat)",
                    detail: "Latency rises by \(Metric.bufferbloat.format(bloat)) while downloading.",
                    action: "Turn on Smart Queue Management (SQM), \"QoS\" or \"Gaming mode\" in the router."))
            } else if bloat > 30 {
                recs.append(Recommendation(
                    id: "bufferbloat", severity: .info, title: "Some lag under load",
                    detail: "Latency rises by \(Metric.bufferbloat.format(bloat)) while downloading.",
                    action: "If calls stutter during downloads, enable SQM or QoS in the router."))
            }
        }

        // Band.
        let strong24 = points.filter { s in s.signal?.band == .ghz2_4 && (s.signal?.rssi ?? -100) >= ctx.grade.good }
        if strong24.count >= 2 {
            recs.append(Recommendation(
                id: "use-5ghz", severity: .info, title: "Using 2.4 GHz where 5 GHz would be faster",
                detail: "\(strong24.count) spots with good signal were on 2.4 GHz.",
                action: "Enable band steering, or give 5 GHz its own network name and join it.",
                highlights: strong24.map(\.planPoint)))
        }

        // Sticky clients: on a far AP while a marked AP is much closer.
        if marked.count >= 2 {
            let sticky = points.filter { s in
                guard let b = s.signal?.bssid, let r = s.signal?.rssi, r < ctx.grade.good,
                      let on = marked.first(where: { $0.bssids.contains(b) }) else { return false }
                let dOn = s.planPoint.distance(to: on.planPoint)
                return dOn > 5 && marked.contains { $0.id != on.id && s.planPoint.distance(to: $0.planPoint) < dOn * 0.5 }
            }
            if !sticky.isEmpty {
                recs.append(Recommendation(
                    id: "sticky-client", severity: .warning, title: "Phone stayed on a far access point",
                    detail: "At \(sticky.count) spot\(sticky.count == 1 ? "" : "s") the phone held on to a distant AP with a closer one available.",
                    action: "Enable 802.11k/v/r (fast roaming) or set a minimum RSSI on the mesh system.",
                    highlights: sticky.map(\.planPoint)))
            }
        }

        if points.count >= 5, !recs.contains(where: { $0.severity >= .warning }) {
            let score = WiFiScore.score(points).map { " Score: \(Int($0.rounded()))/100." } ?? ""
            recs.append(Recommendation(id: "healthy", severity: .good, title: "Your Wi-Fi looks healthy",
                                       detail: "No coverage or performance problems found." + score,
                                       action: "Re-test after moving furniture, adding devices, or changing the router."))
        }

        recs.sort { $0.severity != $1.severity ? $0.severity > $1.severity : $0.id < $1.id }
        return InsightResult(recommendations: recs, model: model, modelIsFitted: fitted, router: router,
                             routerIsEstimated: routerAP == nil && router != nil, estimatedAccessPoints: estimated,
                             currentCoverage: current?.coverage, bestSingle: best, suggestedNode: node)
    }

    static func pct(_ x: Double) -> String { "\(Int((x * 100).rounded()))%" }

    /// Area-weighted centre of all rooms.
    static func floorCentroid(_ plan: FloorPlan) -> PlanPoint {
        let polys = plan.floorPolygons
        let total = polys.reduce(0) { $0 + $1.area }
        guard total > 0 else { return polys.first?.centroid ?? .zero }
        return polys.reduce(PlanPoint.zero) { $0 + $1.centroid * $1.area } / total
    }

    /// People hold the phone about 1.2 m up while testing.
    static func estimatedFloorY(_ samples: [SurveySample]) -> Double? {
        Stats.median(samples.map(\.position.y)).map { $0 - 1.2 }
    }

    static func objectName(_ category: String) -> String {
        switch category {
        case "washerDryer": "washer or dryer"
        case "television": "TV"
        case "storage": "cabinet"
        default: category
        }
    }
}
