import SwiftUI
import WiFiMapperCore

/// Before/after: two surveys of the same floor, with a difference map and the change in each metric.
struct CompareView: View {
    @Environment(AppSettings.self) private var settings
    let floor: FloorRecord

    @State private var beforeID: UUID?
    @State private var afterID: UUID?
    @State private var metric: Metric = .rssi
    @State private var comparison: SurveyComparison?
    @State private var image: CGImage?

    var body: some View {
        let surveys = floor.sortedSurveys
        PageList {
            Section {
                Picker("Before", selection: $beforeID) {
                    ForEach(surveys) { Text(label($0)).tag(Optional($0.id)) }
                }
                Picker("After", selection: $afterID) {
                    ForEach(surveys) { Text(label($0)).tag(Optional($0.id)) }
                }
                Picker("Metric", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.displayName).tag($0) }
                }
            }

            Section {
                FloorPlanCanvas(plan: floor.plan, overlay: overlay, style: .clean, units: settings.units)
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
                HStack {
                    Text("Worse").foregroundStyle(Color(red: 0.17, green: 0.35, blue: 0.76))
                    Spacer()
                    Text("No change").foregroundStyle(.secondary)
                    Spacer()
                    Text("Better").foregroundStyle(.green)
                }
                .font(.caption)
            }

            if let c = comparison {
                if let before = c.coverageBefore, let after = c.coverageAfter {
                    Section("Coverage at \(settings.grade.good) dBm or better") {
                        LabeledContent("Before", value: "\(Int((before * 100).rounded()))%")
                        LabeledContent("After", value: "\(Int((after * 100).rounded()))%")
                    }
                }
                Section("Medians") {
                    ForEach(c.deltas, id: \.metric) { d in
                        HStack {
                            Text(d.metric.displayName)
                            Spacer()
                            Text(d.before.map(d.metric.format) ?? "–").foregroundStyle(.secondary)
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                            Text(d.after.map(d.metric.format) ?? "–")
                                .foregroundStyle(d.improved == true ? .green : d.improved == false ? .red : .primary)
                        }
                        .font(.callout.monospacedDigit())
                    }
                }
            }
        }
        .navigationTitle("Compare")
        .onAppear {
            beforeID = beforeID ?? surveys.first?.id
            afterID = afterID ?? surveys.last?.id
        }
        .task(id: "\(beforeID?.uuidString ?? "")-\(afterID?.uuidString ?? "")-\(metric.rawValue)") { await compare() }
    }

    private var overlay: PlanOverlay {
        var o = PlanOverlay()
        if let image, let d = comparison?.difference { o.heatmap = (image, d.bounds) }
        return o
    }

    private func label(_ s: SurveyRecord) -> String {
        "\(s.name) · \(s.createdAt.formatted(date: .abbreviated, time: .omitted))"
    }

    private func compare() async {
        let surveys = floor.sortedSurveys
        guard let b = surveys.first(where: { $0.id == beforeID }), let a = surveys.first(where: { $0.id == afterID }) else { return }
        let before = b.samples, after = a.samples, plan = floor.plan, metric = self.metric, grade = settings.grade
        let c = await Task.detached(priority: .userInitiated) {
            SurveyComparison.compare(before: before, after: after, plan: plan, metric: metric, grade: grade)
        }.value
        comparison = c
        let span: Double = switch metric {
        case .rssi, .snr, .noise: 15
        case .download, .upload, .txRate: 100
        default: 40
        }
        image = c.difference.flatMap { HeatmapImage.makeDifference($0, metric: metric, span: span) }
    }
}
