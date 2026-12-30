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
        .statusBarHidden()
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
        let reading = session.lastSample?.signal ?? bridge.latest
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
            if p.phase == .signal, settings.signalSource == .handsFree {
                Text("Double-tap the back of the phone (or press the Action Button) to read the signal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
                        .buttonStyle(.borderedProminent)
                    Button("Done", systemImage: "checkmark") { session.finishTrace() }
                        .buttonStyle(.bordered)
                        .disabled(session.tracePoints.count < 3)
                }
            }
            .padding()
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))

        case .scanning, .surveying:
            VStack(spacing: 10) {
                HStack {
                    Picker("Show", selection: Binding(get: { session.metric }, set: { session.metric = $0 })) {
                        ForEach(Metric.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .tint(.white)
                    Spacer()
                    Toggle(isOn: Binding(get: { session.showHeatFloor }, set: { session.showHeatFloor = $0 })) {
                        Image(systemName: "square.grid.3x3.fill")
                    }
                    .toggleStyle(.button)
                    .accessibilityLabel("Heatmap on floor")
                    Toggle(isOn: Binding(get: { session.walkMode }, set: { session.walkMode = $0 })) {
                        Label("Walk", systemImage: "figure.walk")
                    }
                    .toggleStyle(.button)
                }
                HStack(spacing: 12) {
                    if session.phase == .scanning {
                        Button("Done Room", systemImage: "checkmark.square") { session.finishRoom() }
                            .buttonStyle(.bordered)
                    } else if SurveySession.supportsLiDARScan {
                        Button("Scan Room", systemImage: "viewfinder") { session.startRoomScan() }
                            .buttonStyle(.bordered)
                    }
                    Button {
                        Task { await session.testHere() }
                    } label: {
                        Label(session.isMeasuring ? "Testing…" : "Test Here", systemImage: "wifi")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!session.canTest)
                    Button("Mark", systemImage: "wifi.router") { showMarkMenu = true }
                        .buttonStyle(.bordered)
                        .disabled(session.isMeasuring || !session.isTrackingNormal)
                }
                .labelStyle(.titleAndIcon)
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}
