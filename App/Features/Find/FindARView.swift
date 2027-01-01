import RealityKit
import SwiftUI
import WiFiMapperCore

/// The same hunt through the camera. Every reading is placed where the phone was, and the likely spot gets a column of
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
            Container(scene: scene, colors: ARColors(theme.palette)).ignoresSafeArea()
            NeonFrame(closeness: finder.advice == .lost ? nil : finder.closeness, colors: colors).ignoresSafeArea()
            if let direction = scene.direction, !direction.isInView {
                BeaconArrow(direction: direction, colors: colors, distance: settings.units.length(direction.distance))
            }
            VStack(spacing: 12) {
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }.findButton()
                }
                if let message = finder.problem ?? scene.message {
                    Text(message).font(.footnote).multilineTextAlignment(.center)
                        .padding(10).background(colors.top.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
                }
                Spacer()
                // Low and wide, to leave the floor in view.
                HStack(spacing: 14) {
                    FindMeter(finder: finder, size: 112, isBare: true)
                    VStack(alignment: .leading, spacing: 4) {
                        FindAdvice(finder: finder).font(.title3.bold())
                        Text(progress).font(.footnote).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .frame(maxWidth: 460)
                .background(colors.top.opacity(0.75), in: RoundedRectangle(cornerRadius: 24))
                .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(colors.warm.opacity(0.35)) }
            }
            .padding()
        }
        .environment(\.colorScheme, .dark)
        .tint(colors.warm)
        .statusBarHidden()
        .onAppear {
            finder.position = { [scene] in scene.position }
            UIApplication.shared.isIdleTimerDisabled = true
            #if DEBUG
            if ScreenshotMode.isOn { return } // The finder has already walked its sample path.
            #endif
            finder.use(FloorPlan())
        }
        .onDisappear {
            finder.position = { nil }
            scene.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: finder.estimate, initial: true) { _, e in scene.show(e) }
        .onChange(of: trail, initial: true) { _, t in scene.show(t) }
        .onChange(of: finder.closeness, initial: true) { _, c in scene.show(closeness: c) }
    }

    private var trail: [Trail.Spot] { Trail.spots(finder.samples, cellSize: finder.cellSize) }

    private var progress: String {
        if let e = finder.estimate {
            let doubt = "within about \(settings.units.length(e.uncertainty))"
            guard let d = scene.direction else { return "Probably at the light, \(doubt)." }
            return "Probably at the light, \(settings.units.length(d.distance)) away, \(doubt)."
        }
        return "Walk slowly around the area. The likely spot appears once the signal has risen and fallen enough."
    }

    private struct Container: UIViewRepresentable {
        let scene: FindScene
        let colors: ARColors
        func makeUIView(context: Context) -> ARView { scene.start(colors) }
        func updateUIView(_ view: ARView, context: Context) {}
    }
}

/// The icon's neon frame around the whole screen, going from the theme's far color to its near one.
private struct NeonFrame: View {
    let closeness: Double?
    let colors: FindColors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let c = closeness ?? 0
        let near = Color(uiColor: heat(c)), ahead = Color(uiColor: heat(c + 0.22)), behind = Color(uiColor: heat(c - 0.22))
        let gradient = AngularGradient(colors: [ahead, near, behind, near, ahead, near, behind, near, ahead], center: .center, angle: .degrees(-50))
        let shape = RoundedRectangle(cornerRadius: 50, style: .continuous).inset(by: 7)
        ZStack {
            // Neon needs the dark around it, which a bright room doesn't have.
            shape.stroke(colors.top.opacity(0.6), lineWidth: 36).blur(radius: 16)
            shape.stroke(gradient, lineWidth: 12 + 10 * c).blur(radius: 12)
            shape.stroke(gradient, lineWidth: 5)
            shape.stroke(.white.opacity(0.55), lineWidth: 1.2)
        }
        .opacity(closeness == nil ? 0.45 : 0.7 + 0.3 * c)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: closeness)
        .allowsHitTesting(false)
        .accessibilityHidden(true) // The meter says the same.
    }

    private func heat(_ closeness: Double) -> UIColor { colors.blend(at: closeness) }
}

/// Which way to turn, at the edge of the screen, when the light is out of view.
private struct BeaconArrow: View {
    let direction: FindScene.Direction
    let colors: FindColors
    let distance: String

    var body: some View {
        let isRight = direction.turn > 0
        VStack(spacing: 6) {
            Image(systemName: abs(direction.turn) > 2.3 ? "arrow.uturn.down" : "chevron.compact.\(isRight ? "right" : "left")")
                .font(.system(size: abs(direction.turn) > 2.3 ? 34 : 52, weight: .bold))
                .foregroundStyle(LinearGradient(colors: [colors.hot, colors.warm], startPoint: .top, endPoint: .bottom))
                .scaleEffect(x: abs(direction.turn) > 2.3 && !isRight ? -1 : 1)
                .shadow(color: colors.warm, radius: 10)
            Text(distance).font(.footnote.weight(.bold).monospacedDigit()).foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(colors.top.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(colors.warm.opacity(0.5)) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isRight ? .trailing : .leading)
        .padding(.horizontal, 22)
        .padding(.bottom, 120)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(abs(direction.turn) > 2.3 ? "The light is behind you" : "The light is to your \(isRight ? "right" : "left")")
        .accessibilityValue(distance)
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
