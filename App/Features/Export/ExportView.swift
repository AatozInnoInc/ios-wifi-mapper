import SwiftUI
import WiFiMapperCore

/// Builds a share bundle for a project: PDF report, data files and 3D models.
struct ExportView: View {
    @Environment(AppSettings.self) private var settings
    let project: ProjectRecord

    @State private var includePDF = true
    @State private var includeCSV = true
    @State private var includeProject = true
    @State private var includeBlueprints = true
    @State private var includeHeatmaps = true
    @State private var includeModels = true
    @State private var building = false
    @State private var files: [URL] = []
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Toggle("PDF report", isOn: $includePDF)
                Toggle("Measurements (CSV)", isOn: $includeCSV)
                Toggle("Project backup (JSON)", isOn: $includeProject)
                Toggle("Blueprints (SVG + DXF)", isOn: $includeBlueprints)
                Toggle("Heatmap images (PNG)", isOn: $includeHeatmaps)
                Toggle("3D models (USDZ)", isOn: $includeModels)
            } footer: {
                Text("The project backup can be imported on another device from the Projects tab. DXF opens in CAD tools; USDZ in Quick Look, Reality Composer or Blender.")
            }

            Section {
                Button {
                    Task { await build() }
                } label: {
                    HStack {
                        Text(building ? "Preparing…" : "Prepare Files")
                        if building { Spacer(); ProgressView() }
                    }
                }
                .disabled(building)
                if !files.isEmpty {
                    ShareLink(items: files) {
                        Label("Share \(files.count) File\(files.count == 1 ? "" : "s")", systemImage: "square.and.arrow.up")
                    }
                    ForEach(files, id: \.self) { url in
                        Label(url.lastPathComponent, systemImage: "doc").font(.caption)
                    }
                }
            }
            if let error {
                Text(error).foregroundStyle(.red)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Export")
    }

    private func build() async {
        building = true
        defer { building = false }
        files = []
        error = nil
        let dir = FileStore.exportDirectory(named: FileStore.safeName(project.name))
        let base = FileStore.safeName(project.name)
        var out: [URL] = []
        do {
            if includePDF {
                let url = dir.appending(path: "\(base) Wi-Fi Report.pdf")
                try ReportRenderer.render(project: project, settings: settings, to: url)
                out.append(url)
            }
            if includeProject {
                let url = dir.appending(path: "\(base).glowfield.json")
                try project.archive.encoded().write(to: url)
                out.append(url)
            }
            for floor in project.sortedFloors {
                let name = "\(base) - \(FileStore.safeName(floor.name))"
                let plan = floor.plan
                let surveys = floor.sortedSurveys
                let latest = surveys.last?.samples ?? []
                if includeCSV, !surveys.isEmpty {
                    let url = dir.appending(path: "\(name).csv")
                    try CSVExporter.csv(surveys: surveys.map(\.archive), plan: plan).write(to: url, atomically: true, encoding: .utf8)
                    out.append(url)
                }
                if includeBlueprints, !plan.isEmpty {
                    let grid = Heatmap.interpolate(latest.compactMap { s in Metric.rssi.value(of: s).map { (point: s.planPoint, value: $0) } },
                                                   plan: plan)
                    let svg = SVGExporter.svg(plan: plan, units: settings.units, heatmap: grid, metric: grid == nil ? nil : .rssi,
                                              samples: latest, accessPoints: floor.accessPoints)
                    let svgURL = dir.appending(path: "\(name) blueprint.svg")
                    try svg.write(to: svgURL, atomically: true, encoding: .utf8)
                    let dxfURL = dir.appending(path: "\(name) blueprint.dxf")
                    try DXFExporter.dxf(plan: plan, samples: latest, accessPoints: floor.accessPoints, units: settings.units)
                        .write(to: dxfURL, atomically: true, encoding: .utf8)
                    out += [svgURL, dxfURL]
                }
                if includeHeatmaps, !latest.isEmpty {
                    for metric in [Metric.rssi, .download, .upload, .latency] where latest.contains(where: { metric.value(of: $0) != nil }) {
                        guard let layer = await MapLayerBuilder.build(mode: .metric(metric), plan: plan, samples: latest,
                                                                      cellSize: settings.heatmapCellSize) else { continue }
                        let view = ReportPlanImage(plan: plan, layer: layer, samples: latest, metric: metric,
                                                   accessPoints: floor.accessPoints, units: settings.units)
                            .frame(width: 1200, height: 900)
                        let renderer = ImageRenderer(content: view)
                        renderer.scale = 2
                        if let data = renderer.cgImage?.pngData() {
                            let url = dir.appending(path: "\(name) \(metric.displayName).png")
                            try data.write(to: url)
                            out.append(url)
                        }
                    }
                }
                if includeModels, floor.hasScan, FileStore.exists(FileStore.modelURL(floor.id)) {
                    let url = dir.appending(path: "\(name).usdz")
                    try? FileManager.default.removeItem(at: url)
                    try FileManager.default.copyItem(at: FileStore.modelURL(floor.id), to: url)
                    out.append(url)
                }
            }
            files = out
        } catch {
            self.error = "Export failed: \(error.localizedDescription)"
            files = out
        }
    }
}

/// A plan with a heatmap and legend, for PNGs and the PDF.
struct ReportPlanImage: View {
    let plan: FloorPlan
    let layer: MapLayer?
    let samples: [SurveySample]
    let metric: Metric
    let accessPoints: [AccessPoint]
    let units: UnitSystem
    var suggestions: [PlanPoint] = []

    var body: some View {
        VStack(spacing: 8) {
            FloorPlanCanvas(plan: plan,
                            overlay: PlanOverlay(heatmap: layer.map { ($0.image, $0.bounds) }, samples: samples, metric: metric,
                                                 accessPoints: accessPoints, suggestions: suggestions),
                            style: .clean, units: units, interactive: false)
            HeatmapLegend(metric: metric).padding(.horizontal)
        }
        .background(.white)
        .environment(\.colorScheme, .light)
    }
}
