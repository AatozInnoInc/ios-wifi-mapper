import SwiftData
import SwiftUI
import WiFiMapperCore

struct InsightsView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    let floor: FloorRecord
    let survey: SurveyRecord?

    @State private var result: InsightResult?
    @State private var selected: String?
    #if os(iOS)
    @State private var arSession: SurveySession?
    #endif

    var body: some View {
        PageList {
            if let result {
                Section {
                    FloorPlanCanvas(plan: floor.plan, overlay: overlay(result), style: .blueprint, units: settings.units)
                        .frame(height: 300)
                        .listRowInsets(EdgeInsets())
                    modelSummary(result)
                }

                Section("Recommendations") {
                    ForEach(result.recommendations) { rec in
                        RecommendationRow(rec: rec, isSelected: rec.id == selected)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation { selected = selected == rec.id ? nil : rec.id } }
                            #if os(iOS)
                            .swipeActions {
                                if let p = rec.suggestedPosition, canShowInAR {
                                    Button("Show in AR", systemImage: "arkit") { showInAR(p) }.tint(.green)
                                }
                            }
                            #endif
                    }
                }

                Section {
                    NavigationLink {
                        WhatIfView(plan: floor.plan, model: result.model,
                                   start: floor.accessPoints.isEmpty ? (result.router.map { [$0] } ?? []) : floor.accessPoints.map(\.planPoint),
                                   suggestion: result.suggestedNode?.position ?? result.bestSingle?.position,
                                   grade: settings.grade, units: settings.units)
                    } label: {
                        Label("What if I move the router?", systemImage: "hand.draw")
                    }
                    .disabled(floor.plan.isEmpty)
                    #if os(iOS)
                    if let p = (selectedRec?.suggestedPosition ?? result.bestSingle?.position), canShowInAR {
                        Button("Show suggested spot in AR", systemImage: "arkit") { showInAR(p) }
                    }
                    #endif
                } footer: {
                    Text("Predictions use a wall-aware signal model fitted to your measurements. Treat them as a starting point and re-test after moving anything.")
                }
            } else {
                HStack {
                    ProgressView()
                    Text("Analysing…")
                }
            }
        }
        .navigationTitle("Insights")
        .task { await evaluate() }
        #if os(iOS)
        .fullScreenCover(item: $arSession) { SurveyView(session: $0) }
        #endif
    }

    private var selectedRec: Recommendation? { result?.recommendations.first { $0.id == selected } }

    private func overlay(_ r: InsightResult) -> PlanOverlay {
        var aps = floor.accessPoints
        if aps.isEmpty {
            aps = r.estimatedAccessPoints.enumerated().map { i, e in
                AccessPoint(name: i == 0 ? "Router (estimated)" : "AP \(i + 1) (estimated)", kind: i == 0 ? .router : .meshNode,
                            position: WorldPoint(e.position.x, 1, e.position.y), bssids: e.bssids, isEstimated: true)
            }
        }
        var o = PlanOverlay(samples: survey?.samples ?? [], metric: .rssi, accessPoints: aps)
        if let rec = selectedRec {
            o.highlights = rec.highlights
            o.highlightRooms = Set(rec.roomIDs)
            o.suggestions = rec.suggestedPosition.map { [$0] } ?? []
        } else {
            o.suggestions = r.recommendations.compactMap(\.suggestedPosition)
        }
        return o
    }

    @ViewBuilder
    private func modelSummary(_ r: InsightResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let c = r.currentCoverage {
                Text("Predicted coverage at \(settings.grade.good) dBm or better: \(Int((c * 100).rounded()))%")
                    .font(.subheadline)
            }
            Text(r.modelIsFitted
                 ? String(format: "Signal model fitted to your measurements: %.0f dBm at 1 m, path-loss exponent %.1f, %.1f dB per wall.",
                          r.model.p0, r.model.exponent, r.model.wallLossDB)
                 : "Not enough measured dBm near a known router to fit the model; using typical home values.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if r.routerIsEstimated {
                Text("The router's position was estimated from signal readings. Mark it during a survey for better advice.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func evaluate() async {
        let ctx = InsightContext(plan: floor.plan, samples: survey?.samples ?? [], accessPoints: floor.accessPoints,
                                 grade: settings.grade, subscribedDownloadMbps: floor.project?.subscribedDownloadMbps,
                                 floorY: floor.floorY, units: settings.units)
        result = await Task.detached(priority: .userInitiated) { InsightEngine.evaluate(ctx) }.value
    }

    #if os(iOS)
    private var canShowInAR: Bool { Platform.hasAR && floor.hasWorldMap }

    private func showInAR(_ p: PlanPoint) {
        guard let survey else { return }
        arSession = SurveySession(floor: floor, survey: survey, context: context, ghost: p)
    }
    #endif
}

struct RecommendationRow: View {
    let rec: Recommendation
    var isSelected = false
    @ThemePalette private var palette

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(rec.title).font(.headline)
                Text(rec.detail).font(.subheadline).foregroundStyle(.secondary)
                Text(rec.action).font(.subheadline.weight(.medium))
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(isSelected ? color.opacity(0.12) : palette.row)
    }

    private var icon: String {
        switch rec.severity {
        case .critical: "exclamationmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        case .good: "checkmark.seal.fill"
        }
    }

    private var color: Color {
        switch rec.severity {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        case .good: .green
        }
    }
}

/// Drag routers and nodes around the plan and watch the predicted coverage change.
struct WhatIfView: View {
    let plan: FloorPlan
    let model: PathLossModel
    let suggestion: PlanPoint?
    let grade: SignalGrade
    let units: UnitSystem

    @State private var aps: [PlanPoint]
    @State private var selectedIndex = 0
    @State private var layer: MapLayer?
    @State private var coverage: Double?

    init(plan: FloorPlan, model: PathLossModel, start: [PlanPoint], suggestion: PlanPoint?, grade: SignalGrade, units: UnitSystem) {
        self.plan = plan
        self.model = model
        self.suggestion = suggestion
        self.grade = grade
        self.units = units
        let initial = start.isEmpty ? [plan.floorPolygons.first?.centroid ?? .zero] : start
        _aps = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            FloorPlanCanvas(plan: plan, overlay: overlay, style: .blueprint, units: units,
                            onTap: { p in select(near: p) },
                            onDragPoint: { p in
                                guard aps.indices.contains(selectedIndex) else { return }
                                aps[selectedIndex] = p
                            })
            VStack(spacing: 10) {
                HeatmapLegend(metric: .rssi)
                if let coverage {
                    Text("\(Int((coverage * 100).rounded()))% of the floor at \(grade.good) dBm or better")
                        .font(.headline)
                }
                Text("Drag to move the selected \(selectedIndex == 0 ? "router" : "node"). Tap another to select it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Add Node", systemImage: "plus") {
                        aps.append(suggestion ?? plan.floorPolygons.first?.centroid ?? .zero)
                        selectedIndex = aps.count - 1
                    }
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        guard aps.count > 1 else { return }
                        aps.remove(at: selectedIndex)
                        selectedIndex = 0
                    }
                    .disabled(aps.count <= 1)
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .background(.bar)
        }
        .navigationTitle("What If")
        .inlineTitle()
        .task(id: aps.map { "\(Int($0.x * 4)),\(Int($0.y * 4))" }.joined(separator: ";")) {
            // Debounce: dragging changes positions many times a second.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let aps = self.aps, plan = self.plan, model = self.model, threshold = Double(grade.good)
            let built = await Task.detached(priority: .userInitiated) { () -> (MapLayer?, Double?) in
                let grid = PlacementOptimizer.predictedHeatmap(aps: aps, model: model, plan: plan, cellSize: 0.3)
                let image = grid.flatMap { HeatmapImage.make($0, metric: .rssi) }
                let layer = both(image, grid).map { MapLayer(image: $0.0, bounds: $0.1.bounds) }
                return (layer, grid?.fraction(meeting: threshold))
            }.value
            guard !Task.isCancelled else { return }
            layer = built.0
            coverage = built.1
        }
    }

    private var overlay: PlanOverlay {
        var o = PlanOverlay()
        if let layer { o.heatmap = (layer.image, layer.bounds) }
        o.accessPoints = aps.enumerated().map { i, p in
            AccessPoint(name: i == 0 ? "Router" : "Node \(i)", kind: i == 0 ? .router : .meshNode, position: WorldPoint(p.x, 1, p.y))
        }
        if aps.indices.contains(selectedIndex) { o.highlights = [aps[selectedIndex]] }
        return o
    }

    private func select(near p: PlanPoint) {
        if let i = aps.indices.min(by: { aps[$0].distance(to: p) < aps[$1].distance(to: p) }), aps[i].distance(to: p) < 1.5 {
            selectedIndex = i
        }
    }
}

private func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}
