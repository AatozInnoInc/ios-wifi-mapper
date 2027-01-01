import ARKit
import RealityKit
import SwiftUI
import WiFiMapperCore

/// The same hunt through the camera. Every reading is placed where the phone was, and the likely spot gets a pillar of
/// light with a ring as wide as the doubt about it.
struct FindARView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(\.darkTheme) private var theme
    let finder: Finder
    @State private var scene = FindScene()
    private var colors: FindColors { theme.palette.find }

    var body: some View {
        ZStack {
            Container(scene: scene).ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }.findButton()
                }
                if let message = finder.problem ?? scene.message {
                    Text(message).font(.footnote).multilineTextAlignment(.center)
                        .padding(10).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
                Spacer()
                VStack(spacing: 4) {
                    FindMeter(finder: finder, size: 170)
                    Text(progress).font(.footnote).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.8))
                }
                .padding()
                .frame(maxWidth: 420)
                .background(colors.top.opacity(0.75), in: RoundedRectangle(cornerRadius: 24))
            }
            .padding()
        }
        .environment(\.colorScheme, .dark)
        .tint(colors.warm)
        .statusBarHidden()
        .onAppear {
            finder.use(FloorPlan())
            finder.position = { [scene] in scene.position }
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            finder.position = { nil }
            scene.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: finder.estimate) { _, e in scene.show(e, color: UIColor(colors.warm)) }
    }

    private var progress: String {
        if let e = finder.estimate { return "Probably at the light, within about \(settings.units.length(e.uncertainty))." }
        return "Walk slowly around the area. The likely spot appears once the signal has risen and fallen enough."
    }

    private struct Container: UIViewRepresentable {
        let scene: FindScene
        func makeUIView(context: Context) -> ARView { scene.start() }
        func updateUIView(_ view: ARView, context: Context) {}
    }
}

/// The camera straight from a list, following a device of its own.
struct FollowInAR: View {
    @State private var finder: Finder

    init(_ emitter: Emitter) { _finder = State(initialValue: Finder(emitter)) }

    var body: some View {
        FindARView(finder: finder).task { await finder.run() }
    }
}

@MainActor
@Observable
final class FindScene {
    private(set) var message: String?
    @ObservationIgnored private var view: ARView?
    @ObservationIgnored private var pin: AnchorEntity?
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// The phone's position, while tracking is good enough to trust it.
    var position: WorldPoint? {
        guard let camera = view?.session.currentFrame?.camera, case .normal = camera.trackingState else { return nil }
        let p = camera.transform.columns.3
        return WorldPoint(Double(p.x), Double(p.y), Double(p.z))
    }

    func start() -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions.insert(.disableMotionBlur)
        view.session.run(ARWorldTrackingConfiguration())
        self.view = view
        watching = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateMessage()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        return view
    }

    func stop() {
        watching?.cancel()
        view?.session.pause()
    }

    private func updateMessage() {
        let new: String? = switch view?.session.currentFrame?.camera.trackingState {
        case .normal: nil
        case .limited(.excessiveMotion): "Slow down."
        case .limited(.insufficientFeatures): "Too little detail here. Point at furniture or textured walls."
        default: "Move the phone slowly to start tracking."
        }
        if new != message { message = new }
    }

    func show(_ estimate: FindEstimate?, color: UIColor) {
        guard let view else { return }
        if let pin { view.scene.removeAnchor(pin) }
        pin = nil
        guard let estimate else { return }
        // Signal strength says nothing about height, so the light runs from below the phone to above it.
        let middle = Float(position?.y ?? 0)
        let anchor = AnchorEntity(world: SIMD3(Float(estimate.position.x), middle, Float(estimate.position.y)))
        let beam = ModelEntity(mesh: .generateBox(size: [0.05, 2.6, 0.05], cornerRadius: 0.025), materials: [Self.glow(color, 0.9)])
        let width = Float(estimate.uncertainty * 2)
        let ring = ModelEntity(mesh: .generatePlane(width: width, depth: width, cornerRadius: width / 2), materials: [Self.glow(color, 0.28)])
        ring.position.y = -1.2
        anchor.addChild(beam)
        anchor.addChild(ring)
        view.scene.addAnchor(anchor)
        pin = anchor
    }

    private static func glow(_ color: UIColor, _ opacity: Float) -> UnlitMaterial {
        var m = UnlitMaterial(color: color)
        m.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return m
    }
}
