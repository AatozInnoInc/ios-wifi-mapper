import SwiftUI
import WiFiMapperCore

/// Renders the PDF report: a summary page, then per floor a coverage page, a speed page and a
/// recommendations page. Pages are SwiftUI views drawn into a PDF context.
@MainActor
enum ReportRenderer {
    /// US Letter in points.
    static let pageSize = CGSize(width: 612, height: 792)

    static func render(project: ProjectRecord, settings: AppSettings, to url: URL) throws {
        var pages: [AnyView] = []
        // Read once here: the helper below isn't on the main actor, and settings are.
        let heatmapOptions = HeatmapOptions(cellSize: settings.heatmapCellSize)
        let floors = project.sortedFloors
        let analyses = floors.map { f -> FloorAnalysis in
            let samples = f.sortedSurveys.last?.samples ?? []
            let insight = InsightEngine.evaluate(InsightContext(
                plan: f.plan, samples: samples, accessPoints: f.accessPoints, grade: settings.grade,
                subscribedDownloadMbps: project.subscribedDownloadMbps, floorY: f.floorY, units: settings.units))
            let rssiPts = samples.compactMap { s in Metric.rssi.value(of: s).map { (point: s.planPoint, value: $0) } }
            let rssiGrid = Heatmap.interpolate(rssiPts, plan: f.plan, options: heatmapOptions)
            let report = FloorReport.make(plan: f.plan, samples: samples, rssiHeatmap: rssiGrid, grade: settings.grade)
            func layer(_ m: Metric) -> MapLayer? {
                let pts = samples.compactMap { s in m.value(of: s).map { (point: s.planPoint, value: $0) } }
                guard let g = Heatmap.interpolate(pts, plan: f.plan, options: heatmapOptions),
                      let img = HeatmapImage.make(g, metric: m) else { return nil }
                return MapLayer(image: img, bounds: g.bounds)
            }
            let signalMetric: Metric = rssiPts.isEmpty ? .latency : .rssi
            return FloorAnalysis(floor: f, samples: samples, insight: insight, report: report,
                                 signalMetric: signalMetric, signalLayer: layer(signalMetric), downloadLayer: layer(.download))
        }

        pages.append(AnyView(SummaryPage(project: project, analyses: analyses, units: settings.units)))
        for a in analyses where !a.samples.isEmpty || !a.floor.plan.isEmpty {
            pages.append(AnyView(MapPage(title: "\(a.floor.name): \(a.signalMetric == .rssi ? "Signal strength" : "Latency")",
                                         analysis: a, metric: a.signalMetric, layer: a.signalLayer, units: settings.units)))
            if a.downloadLayer != nil {
                pages.append(AnyView(MapPage(title: "\(a.floor.name): Download speed", analysis: a, metric: .download,
                                             layer: a.downloadLayer, units: settings.units)))
            }
            pages.append(AnyView(RecommendationsPage(analysis: a)))
        }

        var box = CGRect(origin: .zero, size: pageSize)
        guard let pdf = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextCreator as String: "Glowfield"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for (i, page) in pages.enumerated() {
            let content = page
                .frame(width: pageSize.width, height: pageSize.height, alignment: .top)
                .overlay(alignment: .bottom) {
                    Text("Glowfield · \(project.name) · page \(i + 1) of \(pages.count)")
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 14)
                }
                .background(.white)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: content)
            renderer.proposedSize = ProposedViewSize(pageSize)
            // ImageRenderer orients its drawing for the PDF context itself (as in Apple's PDF example).
            renderer.render { _, draw in
                pdf.beginPDFPage(nil)
                draw(pdf)
                pdf.endPDFPage()
            }
        }
        pdf.closePDF()
    }
}

struct FloorAnalysis {
    let floor: FloorRecord
    let samples: [SurveySample]
    let insight: InsightResult
    let report: FloorReport
    let signalMetric: Metric
    let signalLayer: MapLayer?
    let downloadLayer: MapLayer?
}

private struct PageHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 20, weight: .bold))
            if let subtitle { Text(subtitle).font(.system(size: 10)).foregroundStyle(.secondary) }
            Rectangle().fill(Color(red: 0.118, green: 0.306, blue: 0.549)).frame(height: 2).padding(.top, 4)
        }
    }
}

private struct SummaryPage: View {
    let project: ProjectRecord
    let analyses: [FloorAnalysis]
    let units: UnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "\(project.name) Wi-Fi Survey",
                       subtitle: [project.address, Date().formatted(date: .long, time: .omitted)].compactMap { $0 }.joined(separator: " · "))

            let all = analyses.flatMap(\.samples).filter { $0.kind == .point }
            HStack(spacing: 12) {
                stat("Overall", WiFiScore.score(all).map { "\(Int($0.rounded()))/100" } ?? "–",
                     WiFiScore.score(all).map { LetterGrade(score: $0).rawValue })
                stat("Test points", "\(all.count)", nil)
                stat("Median download", Stats.median(all.compactMap(\.speed?.downloadMbps)).map(Metric.download.format) ?? "–", nil)
                stat("Median latency", Stats.median(all.compactMap(\.speed?.latencyMs)).map(Metric.latency.format) ?? "–", nil)
            }

            if let isp = all.compactMap(\.speed?.isp).first {
                Text("Internet provider: \(isp)" + (all.compactMap(\.signal?.ssid).first.map { " · Network: \($0)" } ?? ""))
                    .font(.system(size: 10))
            }

            Text("Floors").font(.system(size: 14, weight: .semibold))
            ForEach(analyses, id: \.floor.id) { a in
                HStack {
                    Text(a.floor.name).font(.system(size: 11, weight: .medium))
                    Spacer()
                    Text(a.report.score.map { "\(Int($0.rounded()))/100 (\(a.report.grade?.rawValue ?? "–"))" } ?? "Not tested")
                    if let c = a.report.coverage { Text("· \(Int((c * 100).rounded()))% good signal") }
                    if a.floor.plan.totalArea > 0 { Text("· \(units.area(a.floor.plan.totalArea))") }
                }
                .font(.system(size: 10))
                ForEach(a.report.rooms.filter { $0.sampleCount > 0 }) { r in
                    HStack {
                        Text("   \(r.name)")
                        Spacer()
                        Text([r.medianRSSI.map(Metric.rssi.format), r.medianDownload.map(Metric.download.format)]
                            .compactMap { $0 }.joined(separator: " · "))
                        Text(r.grade?.rawValue ?? "–").fontWeight(.bold).frame(width: 16)
                    }
                    .font(.system(size: 9))
                }
            }

            Text("Top recommendations").font(.system(size: 14, weight: .semibold))
            let top = analyses.flatMap { a in a.insight.recommendations.filter { $0.severity >= .warning }.map { (a.floor.name, $0) } }
            if top.isEmpty {
                Text("No significant problems found.").font(.system(size: 10))
            }
            ForEach(Array(top.prefix(6).enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(item.0): \(item.1.title)").font(.system(size: 10, weight: .semibold))
                    Text(item.1.action).font(.system(size: 9))
                }
            }
            Spacer()
            Text("Signal strength is measured with the Glowfield Shortcut where available; points marked “est.” are estimated from latency and speed. Speed tests use Cloudflare’s network.")
                .font(.system(size: 7))
                .foregroundStyle(.secondary)
        }
        .padding(40)
    }

    private func stat(_ title: String, _ value: String, _ badge: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 8)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(size: 15, weight: .bold))
                if let badge { Text(badge).font(.system(size: 11, weight: .bold)).foregroundStyle(gradeColor(LetterGrade(rawValue: badge))) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct MapPage: View {
    let title: String
    let analysis: FloorAnalysis
    let metric: Metric
    let layer: MapLayer?
    let units: UnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageHeader(title: title, subtitle: "\(analysis.samples.filter { $0.kind == .point }.count) test points")
            ReportPlanImage(plan: analysis.floor.plan, layer: layer, samples: analysis.samples, metric: metric,
                            accessPoints: analysis.floor.accessPoints, units: units,
                            suggestions: analysis.insight.recommendations.compactMap(\.suggestedPosition))
                .frame(height: 520)
            if let m = Stats.median(analysis.samples.compactMap { metric.value(of: $0) }) {
                Text("Median \(metric.displayName.lowercased()): \(metric.format(m))").font(.system(size: 10))
            }
        }
        .padding(40)
    }
}

private struct RecommendationsPage: View {
    let analysis: FloorAnalysis

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "\(analysis.floor.name): Recommendations")
            ForEach(analysis.insight.recommendations) { r in
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.title).font(.system(size: 11, weight: .semibold))
                    Text(r.detail).font(.system(size: 9))
                    Text("What to do: \(r.action)").font(.system(size: 9, weight: .medium))
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color(r.severity).opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }
            Spacer()
        }
        .padding(40)
    }

    private func color(_ s: Recommendation.Severity) -> Color {
        switch s {
        case .critical: .red
        case .warning: .orange
        case .info: .blue
        case .good: .green
        }
    }
}
