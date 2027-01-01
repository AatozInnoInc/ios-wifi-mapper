import ARKit
import RealityKit
import SwiftData
import SwiftUI
import WiFiMapperCore

struct ARViewContainer: UIViewRepresentable {
    let session: SurveySession

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions.insert(.disableMotionBlur)
        session.attach(view)
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {}
}

struct SurveyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppSettings.self) private var settings
    @Environment(SignalBridge.self) private var bridge
    @State var session: SurveySession
    @State private var showMarkMenu = false
    @State private var minimapExpanded = false

    var body: some View {
        ZStack {
            ARViewContainer(session: session)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                topBar
                if let msg = session.trackingMessage ?? session.statusMessage {
                    Text(msg)
                        .font(.footnote)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.opacity)
                        .onTapGesture { session.statusMessage = nil }
                }
                Spacer()
                if let p = session.progress { progressCard(p) }
                bottomControls
            }
            .padding()

            if session.phase == .tracing {
                Image(systemName: "plus")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.yellow)
                    .allowsHitTesting(false)
            }
        }
        // Light text on dark glass, whatever the camera sees.
        .alwaysDark()
        .statusBarHidden()
        .task { await bridge.watch() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { session.saveWorldMapOnExit() }
        }
        .confirmationDialog("Mark what's here", isPresented: $showMarkMenu) {
            ForEach(AccessPoint.Kind.allCases, id: \.self) { kind in
                Button(kind.displayName) { Task { await session.markAccessPoint(kind: kind) } }
            }
        } message: {
            Text("Hold the phone right next to the router or mesh node.")
        }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(alignment: .top) {
            Button {
                session.saveWorldMapOnExit()
                session.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Close")

            signalCard
            Spacer(minLength: 8)
            minimap
        }
    }

    private var signalCard: some View {
        let reading = bridge.fresh(within: 5) ?? session.lastSample?.signal
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                SignalBarsView(bars: reading?.bars(settings.grade) ?? 0, estimated: reading?.source == .estimated, size: 20)
                Text(reading?.strengthText ?? "No reading")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
            }
            if let s = session.lastSample?.speed {
                HStack(spacing: 10) {
                    Label(s.downloadMbps.map { Metric.download.format($0) } ?? "–", systemImage: "arrow.down")
                    Label(s.uploadMbps.map { Metric.upload.format($0) } ?? "–", systemImage: "arrow.up")
                    Label(s.latencyMs.map { Metric.latency.format($0) } ?? "–", systemImage: "timer")
                }
                .font(.caption2.monospacedDigit())
                .labelStyle(.titleAndIcon)
            }
            Text("\(session.samples.filter { $0.kind == .point }.count) points" + (session.roomsScanned > 0 ? " · \(session.roomsScanned) rooms" : ""))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var minimap: some View {
        let size: CGFloat = minimapExpanded ? 260 : 130
        var overlay = PlanOverlay(samples: session.samples, metric: session.metric, accessPoints: session.accessPoints,
                                  suggestions: session.ghost.map { [$0] } ?? [], nextHint: session.suggestedNext)
        if let p = session.cameraPlanPoint { overlay.you = (p, session.cameraHeading) }
        return FloorPlanCanvas(plan: session.displayPlan, overlay: overlay, style: .minimap, units: settings.units,
                               showDimensions: false, rotateToWalls: false, interactive: false,
                               follow: minimapExpanded ? nil : session.cameraPlanPoint)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.4)))
            .onTapGesture { withAnimation(.snappy) { minimapExpanded.toggle() } }
            .accessibilityLabel("Minimap. Tap to \(minimapExpanded ? "shrink" : "expand").")
    }

    // MARK: Bottom

    private func progressCard(_ p: SpeedTestProgress) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(p.phase.rawValue).font(.headline)
                Spacer()
                if let mbps = p.liveMbps { Text(Metric.download.format(mbps)).font(.headline.monospacedDigit()) }
            }
            ProgressView(value: p.fraction)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var bottomControls: some View {
        switch session.phase {
        case .starting, .processing:
            HStack(spacing: 10) {
                ProgressView()
                Text(session.phase == .processing ? "Building the room…" : "Starting…")
            }
            .padding()
            .background(.ultraThinMaterial, in: Capsule())

        case .relocalizing:
            VStack(spacing: 8) {
                Text("Finding where you are on the saved scan")
                    .font(.headline)
                Text("Walk to a scanned room and slowly look around.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))

        case .tracing:
            VStack(spacing: 10) {
                Text("Aim the + at each corner of the room where the wall meets the floor, then tap Add Corner.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Undo", systemImage: "arrow.uturn.backward") { session.undoTraceCorner() }
                        .buttonStyle(.bordered)
                        .disabled(session.tracePoints.isEmpty)
                    Button("Add Corner", systemImage: "plus.circle.fill") { session.addTraceCorner() }
                        .prominent()
                    Button("Done", systemImage: "checkmark") { session.finishTrace() }
                        .buttonStyle(.bordered)
                        .disabled(session.tracePoints.count < 3)
                }
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))

        case .scanning, .surveying:
            SurveyControls(isScanning: session.phase == .scanning, canScan: SurveySession.supportsLiDARScan,
                           isMeasuring: session.isMeasuring, canTest: session.canTest,
                           canMark: !session.isMeasuring && session.isTrackingNormal,
                           metric: $session.metric, showHeatFloor: $session.showHeatFloor, walkMode: $session.walkMode,
                           scanRoom: { session.startRoomScan() }, finishRoom: { session.finishRoom() },
                           test: { Task { await session.testHere() } }, mark: { showMarkMenu = true })
        }
    }
}

/// The buttons under the camera while scanning or testing. They know nothing about AR, so they can be pictured without it.
struct SurveyControls: View {
    let isScanning: Bool
    let canScan: Bool
    let isMeasuring: Bool
    let canTest: Bool
    let canMark: Bool
    @Binding var metric: Metric
    @Binding var showHeatFloor: Bool
    @Binding var walkMode: Bool
    let scanRoom: () -> Void
    let finishRoom: () -> Void
    let test: () -> Void
    let mark: () -> Void
    @ThemePalette private var palette

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Picker("Show", selection: $metric) {
                    ForEach(Metric.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(.white)
                .fixedSize() // Or a menu wraps its own label.
                Spacer()
                Toggle(isOn: $showHeatFloor) { Image(systemName: "square.grid.3x3.fill") }
                    .accessibilityLabel("Heatmap on floor")
                    .tint(showHeatFloor ? palette.accent : .white)
                Toggle(isOn: $walkMode) { Label("Walk", systemImage: "figure.walk") }
                    .tint(walkMode ? palette.accent : .white)
            }
            .toggleStyle(.button)
            // Two rows: three buttons side by side leave too little room for their names.
            HStack(spacing: 10) {
                if isScanning {
                    Button(action: finishRoom) { wide("Finish Room", "checkmark.square") }
                } else if canScan {
                    Button(action: scanRoom) { wide("Scan Room", "viewfinder") }
                }
                Button(action: mark) { wide("Mark", "wifi.router") }.disabled(!canMark)
            }
            .buttonStyle(.bordered)
            .tint(.white) // A theme's color can't be counted on over whatever the camera sees.
            Button(action: test) { wide(isMeasuring ? "Testing…" : "Test Here", "wifi").font(.headline).padding(.vertical, 6) }
                .prominent()
                .disabled(!canTest)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    /// One line, with the icon centered on it. Very large text shrinks a little instead of wrapping.
    private func wide(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(title).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}
