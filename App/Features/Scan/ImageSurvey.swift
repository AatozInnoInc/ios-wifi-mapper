import SwiftData
import SwiftUI
import WiFiMapperCore

/// Sets the scale of an imported floor-plan image: mark two points a known distance apart.
struct ImageCalibrationView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    let floor: FloorRecord
    let image: PlatformImage
    var onSaved: () -> Void

    @State private var points: [CGPoint] = [] // image pixels
    @State private var distanceText = ""

    private var pixelSize: CGSize { image.pixelSize }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text(points.count < 2
                     ? "\(PlatformText.tap) two points a known distance apart, such as the ends of a wall you've measured."
                     : "Enter the real distance between A and B.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                GeometryReader { geo in
                    let fit = fitRect(in: geo.size)
                    ZStack(alignment: .topLeading) {
                        Image(platformImage: image)
                            .resizable()
                            .frame(width: fit.width, height: fit.height)
                            .offset(x: fit.minX, y: fit.minY)
                        ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                            let v = CGPoint(x: fit.minX + p.x / pixelSize.width * fit.width,
                                            y: fit.minY + p.y / pixelSize.height * fit.height)
                            Circle().fill(.yellow).frame(width: 14, height: 14)
                                .overlay(Text(i == 0 ? "A" : "B").font(.caption2.bold()).offset(y: -16))
                                .position(v)
                        }
                        if points.count == 2 {
                            Path { path in
                                path.move(to: viewPoint(points[0], fit))
                                path.addLine(to: viewPoint(points[1], fit))
                            }
                            .stroke(.yellow, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { loc in
                        guard fit.contains(loc) else { return }
                        let px = CGPoint(x: (loc.x - fit.minX) / fit.width * pixelSize.width,
                                         y: (loc.y - fit.minY) / fit.height * pixelSize.height)
                        if points.count >= 2 { points = [] }
                        points.append(px)
                    }
                }
                .background(Color(white: 0.95))

                HStack {
                    TextField(settings.units == .metric ? "Distance in metres" : "Distance in feet", text: $distanceText)
                        .decimalKeyboard()
                        .textFieldStyle(.roundedBorder)
                    Button("Reset") { points = [] }
                }
                .padding(.horizontal)
            }
            .navigationTitle("Set Scale")
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(points.count < 2 || distanceMetres == nil)
                }
            }
        }
    }

    private var distanceMetres: Double? {
        guard let v = Double(distanceText.replacingOccurrences(of: ",", with: ".")), v > 0 else { return nil }
        return settings.units == .metric ? v : v * 0.3048
    }

    private func fitRect(in size: CGSize) -> CGRect {
        let s = min(size.width / pixelSize.width, size.height / pixelSize.height)
        let w = pixelSize.width * s, h = pixelSize.height * s
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func viewPoint(_ p: CGPoint, _ fit: CGRect) -> CGPoint {
        CGPoint(x: fit.minX + p.x / pixelSize.width * fit.width, y: fit.minY + p.y / pixelSize.height * fit.height)
    }

    private func save() {
        guard points.count == 2, let d = distanceMetres, let data = image.jpegData(compressionQuality: 0.85) else { return }
        let filename = "floorplan.jpg"
        try? data.write(to: FileStore.fileURL(floor.id, filename), options: .atomic)
        guard let bg = BackgroundImage.calibrated(
            filename: filename, pixelSize: PlanPoint(Double(pixelSize.width), Double(pixelSize.height)),
            pixelA: PlanPoint(Double(points[0].x), Double(points[0].y)),
            pixelB: PlanPoint(Double(points[1].x), Double(points[1].y)), distanceMetres: d) else { return }
        var plan = floor.plan
        plan.background = bg
        floor.plan = plan
        try? context.save()
        onSaved()
        dismiss()
    }
}

/// Survey without AR: mark where you're standing on the plan, then test. Devices without AR, such as Macs,
/// survey every kind of plan this way; iPhone and iPad use it for imported images.
struct ManualSurveyView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(NetworkMonitor.self) private var network
    let floor: FloorRecord
    let survey: SurveyRecord
    let image: PlatformImage?

    @State private var here: PlanPoint?
    @State private var samples: [SurveySample] = []
    @State private var accessPoints: [AccessPoint] = []
    @State private var progress: SpeedTestProgress?
    @State private var message: String?
    @State private var metric: Metric = .rssi
    private let measurement = MeasurementService()

    /// The device is held about this high; the plan is 2D, but the 3D model and router-height checks use it.
    private let handHeight = 1.2

    /// A scan's heights are measured from where the phone started, so its floor isn't at zero.
    private func world(_ p: PlanPoint) -> WorldPoint { WorldPoint(p.x, (floor.floorY ?? 0) + handHeight, p.y) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                FloorPlanCanvas(plan: floor.plan,
                                overlay: PlanOverlay(backgroundImage: image, samples: samples, metric: metric,
                                                     accessPoints: accessPoints, markers: here.map { [$0] } ?? []),
                                style: image == nil ? .blueprint : .clean, units: settings.units, rotateToWalls: image == nil,
                                onTap: { p in here = p })
                VStack(spacing: 10) {
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    if !network.isWiFi { NeedsWiFiText() }
                    if let p = progress {
                        ProgressView(value: p.fraction) { Text(p.phase.rawValue) }
                    }
                    Picker("Show", selection: $metric) {
                        ForEach(Metric.allCases) { Text($0.displayName).tag($0) }
                    }
                    HStack {
                        Button("Router Here", systemImage: "wifi.router") { markRouter() }
                            .buttonStyle(.bordered)
                            .disabled(here == nil)
                        Button {
                            Task { await test() }
                        } label: {
                            Label(progress == nil ? "Test Here" : "Testing…", systemImage: "wifi")
                                .frame(maxWidth: .infinity)
                        }
                        .prominent()
                        .disabled(here == nil || progress != nil || !network.isWiFi)
                    }
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle("\(PlatformText.tap) where you are")
            .inlineTitle()
            #if os(iOS)
            // The plan reaches under the bar, and the title would be black on its blue.
            .toolbarBackground(.bar, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                samples = survey.samples
                accessPoints = floor.accessPoints
            }
        }
    }

    private func test() async {
        guard let here else { return }
        message = nil
        let (m, outcome) = await measurement.measure(profile: settings.surveyProfile) { progress = $0 }
        progress = nil
        let s = SurveySample(position: world(here), signal: m.signal, speed: m.speed)
        samples.append(s)
        survey.samples = samples
        if survey.ssid == nil { survey.ssid = m.signal?.ssid }
        try? context.save()
        if case .noReading = outcome {
            #if os(macOS)
            message = "This Mac isn't hearing a Wi-Fi network; bars are estimated."
            #else
            message = "No live signal, so bars are estimated. Check Settings › Live Signal."
            #endif
        }
        self.here = nil
    }

    /// The access point a device next to it is connected to.
    private var heardBSSID: String? {
        #if os(macOS)
        MacSignal.read()?.bssid
        #else
        SignalBridge.shared.fresh(within: 30)?.bssid
        #endif
    }

    private func markRouter() {
        guard let here else { return }
        let ap = AccessPoint(name: accessPoints.isEmpty ? "Router" : "Access point \(accessPoints.count + 1)",
                             kind: accessPoints.isEmpty ? .router : .meshNode,
                             position: world(here), bssids: heardBSSID.map { [$0] } ?? [])
        accessPoints.append(ap)
        floor.accessPoints = accessPoints
        if floor.floorY == nil { floor.floorY = 0 }
        try? context.save()
        self.here = nil
    }
}

/// Why a test can't start. A test over another connection would be put down to the Wi-Fi.
struct NeedsWiFiText: View {
    var body: some View {
        #if os(macOS)
        Text("Speed tests need this Mac to be using Wi-Fi. Join your network, and unplug Ethernet if it's connected.")
            .font(.footnote).foregroundStyle(.orange)
        #else
        Text("Connect to Wi-Fi to test it. Tests never use cellular data.").font(.footnote).foregroundStyle(.orange)
        #endif
    }
}
