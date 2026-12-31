import PhotosUI
import SwiftData
import SwiftUI
import WiFiMapperCore

/// What the floor map colours by.
enum MapMode: Hashable, Identifiable {
    case metric(Metric)
    /// Which access point (BSSID) each spot connects to.
    case accessPoint
    /// Which band (2.4/5/6 GHz) each spot uses.
    case band

    var id: String {
        switch self {
        case .metric(let m): m.rawValue
        case .accessPoint: "ap"
        case .band: "band"
        }
    }

    var title: String {
        switch self {
        case .metric(let m): m.displayName
        case .accessPoint: "Access point"
        case .band: "Band"
        }
    }

    static var all: [MapMode] { Metric.allCases.map { .metric($0) } + [.accessPoint, .band] }
}

struct LegendEntry: Identifiable {
    var label: String
    var color: RGBA
    var id: String { label }
}

/// A rendered map layer.
struct MapLayer {
    var image: CGImage
    var bounds: Rect
    /// Labels and colours for categorical layers.
    var legend: [LegendEntry] = []
}

enum MapLayerBuilder {
    static func build(mode: MapMode, plan: FloorPlan, samples: [SurveySample], cellSize: Double) async -> MapLayer? {
        await Task.detached(priority: .userInitiated) { () -> MapLayer? in
            switch mode {
            case .metric(let m):
                let pts = samples.compactMap { s in m.value(of: s).map { (point: s.planPoint, value: $0) } }
                guard let grid = Heatmap.interpolate(pts, plan: plan, options: HeatmapOptions(cellSize: cellSize)),
                      let img = HeatmapImage.make(grid, metric: m) else { return nil }
                return MapLayer(image: img, bounds: grid.bounds)
            case .accessPoint, .band:
                let pts: [(point: PlanPoint, label: String)] = samples.compactMap { s in
                    guard let sig = s.signal else { return nil }
                    let label = mode == .band ? sig.band?.rawValue : sig.bssid
                    return label.map { (s.planPoint, $0) }
                }
                let palette = HeatmapRaster.palette(for: pts.map(\.label))
                guard let grid = Heatmap.nearestLabel(pts, plan: plan, cellSize: cellSize),
                      let img = HeatmapImage.makeCategorical(grid, palette: palette) else { return nil }
                return MapLayer(image: img, bounds: grid.bounds, legend: palette.sorted { $0.key < $1.key }.map { LegendEntry(label: $0.key, color: $0.value) })
            }
        }.value
    }
}

struct FloorDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Bindable var floor: FloorRecord
    @State private var surveyID: UUID?
    @State private var mode: MapMode = .metric(.rssi)
    @State private var layer: MapLayer?
    @State private var selectedSample: UUID?
    #if os(iOS)
    @State private var activeSession: SurveySession?
    @State private var showStartOptions = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    #else
    @State private var choosingImage = false
    #endif
    @State private var manualSurvey: SurveyRecord?
    @State private var calibration: IdentifiedImage?
    @State private var backgroundImage: PlatformImage?

    private var survey: SurveyRecord? {
        floor.sortedSurveys.first { $0.id == surveyID } ?? floor.sortedSurveys.last
    }

    private var samples: [SurveySample] { survey?.samples ?? [] }

    var body: some View {
        let plan = floor.plan
        let samples = self.samples
        let report = FloorReport.make(plan: plan, samples: samples, grade: settings.grade)
        PageList {
            Section {
                FloorPlanCanvas(plan: plan, overlay: overlay(samples), style: .blueprint, units: settings.units,
                                onTap: { p in selectNearest(p, in: samples) })
                    .frame(height: 360)
                    .listRowInsets(EdgeInsets())
                Picker("Map", selection: $mode) {
                    ForEach(MapMode.all) { Text($0.title).tag($0) }
                }
                legend
            }

            if plan.isEmpty && samples.isEmpty {
                Section {
                    Text(noPlanText).font(.callout)
                }
            }

            Section {
                Button {
                    startSurvey(new: false)
                } label: {
                    Label(samples.isEmpty ? "Start Survey" : "Continue Survey", systemImage: surveyIcon)
                }
                Button("New Survey (before/after)", systemImage: "plus.square.on.square") { startSurvey(new: true) }
                NavigationLink {
                    InsightsView(floor: floor, survey: survey)
                } label: {
                    Label("Insights & Recommendations", systemImage: "lightbulb")
                }
                if floor.hasScan {
                    NavigationLink {
                        ModelViewerScreen(floor: floor, samples: samples)
                    } label: {
                        Label("3D Model", systemImage: "cube")
                    }
                }
                if floor.surveys.count >= 2 {
                    NavigationLink {
                        CompareView(floor: floor)
                    } label: {
                        Label("Compare Surveys", systemImage: "arrow.left.arrow.right")
                    }
                }
            }

            Section("Summary") {
                LabeledContent("Score") {
                    Text(report.score.map { "\(Int($0.rounded()))/100 (\(report.grade?.rawValue ?? "–"))" } ?? "Not enough data")
                }
                if let c = report.coverage ?? coverage(plan: plan, samples: samples) {
                    LabeledContent("Area with good signal", value: "\(Int((c * 100).rounded()))%")
                }
                LabeledContent("Test points", value: "\(report.sampleCount)")
                if let d = Stats.median(samples.compactMap(\.speed?.downloadMbps)) {
                    LabeledContent("Median download", value: Metric.download.format(d))
                }
                if let l = Stats.median(samples.compactMap(\.speed?.latencyMs)) {
                    LabeledContent("Median latency", value: Metric.latency.format(l))
                }
                if plan.totalArea > 0 {
                    LabeledContent("Floor area", value: settings.units.area(plan.totalArea))
                }
            }

            if !report.rooms.isEmpty {
                Section("Rooms") {
                    ForEach(report.rooms) { r in
                        HStack {
                            Text(r.grade?.rawValue ?? "–")
                                .font(.headline)
                                .frame(width: 32, height: 32)
                                .background(gradeColor(r.grade).opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading) {
                                Text(r.name)
                                Text(roomDetail(r)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            if floor.surveys.count > 1 {
                Section("Survey") {
                    Picker("Showing", selection: Binding(get: { survey?.id }, set: { surveyID = $0 })) {
                        ForEach(floor.sortedSurveys) { s in
                            Text("\(s.name) · \(s.createdAt.formatted(date: .abbreviated, time: .shortened))").tag(Optional(s.id))
                        }
                    }
                }
            }

            if !plan.walls.isEmpty {
                Section {
                    Picker("Outside walls", selection: Binding(get: { exteriorMaterial(plan) }, set: { setExteriorMaterial($0) })) {
                        ForEach(WallMaterial.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Picker("Inside walls", selection: Binding(get: { interiorMaterial(plan) }, set: { setInteriorMaterial($0) })) {
                        ForEach(WallMaterial.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                } header: {
                    Text("Walls")
                } footer: {
                    Text("Wall materials set how much signal each wall absorbs in heatmaps and placement suggestions.")
                }
            }

            if !samples.isEmpty {
                Section("Test points") {
                    ForEach(samples.filter { $0.kind == .point }.reversed()) { s in
                        SampleRow(sample: s, grade: settings.grade, room: plan.room(containing: s.planPoint)?.name)
                            .listRowBackground(s.id == selectedSample ? Color.accentColor.opacity(0.15) : nil)
                            .contextMenu {
                                Button("Delete Test Point", systemImage: "trash", role: .destructive) { deleteSamples([s.id]) }
                            }
                    }
                    .onDelete { idx in
                        let shown = samples.filter { $0.kind == .point }.reversed().map(\.id)
                        deleteSamples(Set(idx.map { shown[$0] }))
                    }
                }
            }
        }
        .navigationTitle(floor.name)
        .task(id: layerKey(samples)) {
            layer = await MapLayerBuilder.build(mode: mode, plan: plan, samples: samples, cellSize: settings.heatmapCellSize)
        }
        .task(id: floor.id) { loadBackground() }
        #if os(iOS)
        .confirmationDialog("How do you want to map this floor?", isPresented: $showStartOptions) {
            if SurveySession.supportsLiDARScan {
                Button("Scan with LiDAR (recommended)") { launchAR(startMode: .auto, newSurvey: false) }
            }
            Button("Trace the outline in AR") { launchAR(startMode: .trace, newSurvey: false) }
            Button("Import a floor plan image") { showPhotoPicker = true }
            Button("Survey in AR without a plan") { launchAR(startMode: .free, newSurvey: false) }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    calibration = IdentifiedImage(image: img)
                }
                photoItem = nil
            }
        }
        .fullScreenCover(item: $activeSession) { session in
            SurveyView(session: session)
                .onDisappear { activeSession = nil }
        }
        #else
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.image]) { result in
            guard let url = try? result.get() else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), let img = NSImage(data: data) { calibration = IdentifiedImage(image: img) }
        }
        #endif
        .sheet(item: $calibration) { item in
            ImageCalibrationView(floor: floor, image: item.image) {
                calibration = nil
                loadBackground()
            }
            #if os(macOS)
            .frame(minWidth: 760, minHeight: 600)
            #endif
        }
        .cover(item: $manualSurvey) { s in
            ManualSurveyView(floor: floor, survey: s, image: backgroundImage)
        }
    }

    private var noPlanText: String {
        #if os(macOS)
        "This floor has no plan yet. Start a survey to import a floor plan image. To survey a building scanned on your iPhone or iPad, import its project backup from the Projects page."
        #else
        "This floor has no plan yet. Start a survey to scan it with LiDAR, trace its outline in AR, or import a floor plan image."
        #endif
    }

    private var surveyIcon: String {
        #if os(macOS)
        "mappin.and.ellipse"
        #else
        "arkit"
        #endif
    }

    // MARK: Map

    private func overlay(_ samples: [SurveySample]) -> PlanOverlay {
        var o = PlanOverlay(samples: samples, accessPoints: floor.accessPoints)
        if let layer { o.heatmap = (layer.image, layer.bounds) }
        if case .metric(let m) = mode { o.metric = m }
        o.backgroundImage = backgroundImage
        o.selectedSample = selectedSample
        return o
    }

    @ViewBuilder
    private var legend: some View {
        switch mode {
        case .metric(let m):
            HeatmapLegend(metric: m)
            if m.needsMeasuredSignal, !samples.contains(where: { m.value(of: $0) != nil }) {
                #if os(macOS)
                Text("No measured signal readings yet.").font(.caption).foregroundStyle(.secondary)
                #else
                Text("No measured signal readings. Set up the Shortcut in Settings to record dBm.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                #endif
            }
        case .accessPoint, .band:
            if let legend = layer?.legend, !legend.isEmpty {
                ForEach(legend) { entry in
                    HStack {
                        Circle().fill(entry.color.color).frame(width: 12, height: 12)
                        Text(apName(entry.label) ?? entry.label).font(.caption)
                    }
                }
            } else {
                Text("Needs measured readings with BSSID and channel.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func apName(_ bssid: String) -> String? {
        floor.accessPoints.first { $0.bssids.contains(bssid) }.map { "\($0.name) (\(bssid))" }
    }

    private func layerKey(_ samples: [SurveySample]) -> String {
        "\(mode.id)-\(samples.count)-\(survey?.id.uuidString ?? "")-\(floor.planData?.count ?? 0)-\(settings.heatmapCellSize)"
    }

    private func coverage(plan: FloorPlan, samples: [SurveySample]) -> Double? {
        let pts = samples.compactMap { s in Metric.rssi.value(of: s).map { (point: s.planPoint, value: $0) } }
        return Heatmap.interpolate(pts, plan: plan, options: HeatmapOptions(cellSize: 0.5))?
            .fraction(meeting: Double(settings.grade.good))
    }

    private func selectNearest(_ p: PlanPoint, in samples: [SurveySample]) {
        let nearest = samples.filter { $0.kind == .point }.min { $0.planPoint.distance(to: p) < $1.planPoint.distance(to: p) }
        selectedSample = nearest.flatMap { $0.planPoint.distance(to: p) < 1.0 ? $0.id : nil }
    }

    // MARK: Surveys

    #if os(macOS)
    private func startSurvey(new: Bool) {
        if floor.planKind == .none {
            choosingImage = true
        } else {
            manualSurvey = new || survey == nil ? makeSurvey() : survey!
        }
    }
    #else
    private func startSurvey(new: Bool) {
        if floor.planKind == .image {
            let s = new || survey == nil ? makeSurvey() : survey!
            manualSurvey = s
        } else if floor.planKind == .none && !floor.hasWorldMap {
            showStartOptions = true
        } else {
            launchAR(startMode: .auto, newSurvey: new)
        }
    }

    private func launchAR(startMode: SurveySession.StartMode, newSurvey: Bool) {
        let s = newSurvey || survey == nil ? makeSurvey() : survey!
        activeSession = SurveySession(floor: floor, survey: s, context: context, startMode: startMode)
    }
    #endif

    private func makeSurvey() -> SurveyRecord {
        let n = floor.surveys.count + 1
        let s = SurveyRecord(name: n == 1 ? "Survey" : "Survey \(n)")
        s.floor = floor
        context.insert(s)
        try? context.save()
        surveyID = s.id
        return s
    }

    private func deleteSamples(_ ids: Set<UUID>) {
        guard let survey else { return }
        survey.samples = survey.samples.filter { !ids.contains($0.id) }
        try? context.save()
    }

    // MARK: Walls

    private func exteriorMaterial(_ plan: FloorPlan) -> WallMaterial {
        plan.walls.first(where: \.isExterior)?.material ?? .drywall
    }

    private func interiorMaterial(_ plan: FloorPlan) -> WallMaterial {
        plan.walls.first(where: { !$0.isExterior })?.material ?? .drywall
    }

    private func setExteriorMaterial(_ m: WallMaterial) {
        var p = floor.plan
        for i in p.walls.indices where p.walls[i].isExterior { p.walls[i].material = m }
        floor.plan = p
        try? context.save()
    }

    private func setInteriorMaterial(_ m: WallMaterial) {
        var p = floor.plan
        for i in p.walls.indices where !p.walls[i].isExterior { p.walls[i].material = m }
        floor.plan = p
        try? context.save()
    }

    private func loadBackground() {
        guard let bg = floor.plan.background else {
            backgroundImage = nil
            return
        }
        backgroundImage = PlatformImage(contentsOfFile: FileStore.fileURL(floor.id, bg.filename).path())
    }

    // MARK: Formatting

    private func roomDetail(_ r: RoomReport) -> String {
        var parts: [String] = []
        if let v = r.medianRSSI { parts.append(Metric.rssi.format(v)) }
        if let v = r.medianDownload { parts.append("↓ " + Metric.download.format(v)) }
        if let v = r.medianLatency { parts.append(Metric.latency.format(v)) }
        if parts.isEmpty { parts.append(r.sampleCount == 0 ? "Not tested" : "\(r.sampleCount) points") }
        return parts.joined(separator: " · ")
    }
}

func gradeColor(_ g: LetterGrade?) -> Color {
    switch g {
    case .a: .green
    case .b: Color(red: 0.55, green: 0.8, blue: 0.3)
    case .c: .yellow
    case .d: .orange
    case .f: .red
    case nil: .gray
    }
}

struct IdentifiedImage: Identifiable {
    let id = UUID()
    let image: PlatformImage
}

struct SampleRow: View {
    let sample: SurveySample
    let grade: SignalGrade
    let room: String?

    var body: some View {
        HStack(spacing: 12) {
            SignalBarsView(bars: sample.signal?.bars(grade) ?? 0, estimated: sample.signal?.source != .measured, size: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(sample.signal?.strengthText ?? "No signal reading").font(.subheadline.weight(.semibold))
                    if let band = sample.signal?.band { Text(band.rawValue).font(.caption).foregroundStyle(.secondary) }
                }
                Text(speedText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let room { Text(room).font(.caption) }
                Text(sample.timestamp.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var speedText: String {
        guard let s = sample.speed else { return "No speed test" }
        return [s.downloadMbps.map { "↓ " + Metric.download.format($0) },
                s.uploadMbps.map { "↑ " + Metric.upload.format($0) },
                s.latencyMs.map { Metric.latency.format($0) }].compactMap { $0 }.joined(separator: "  ")
    }
}
