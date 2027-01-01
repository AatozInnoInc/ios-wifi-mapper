import SwiftUI
import WiFiMapperCore

/// The warmer/colder dial. Colour is only a second cue: the words and the arrow say the same.
struct FindMeter: View {
    let finder: Finder
    var size = 260.0
    /// Without the words under the dial, for a screen that shows them beside it.
    var isBare = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.darkTheme) private var theme

    // Three quarters of a circle, open at the bottom.
    private let sweep = 0.75, start = 135.0
    private var colors: FindColors { theme.palette.find }

    var body: some View {
        let isLost = finder.advice == .lost
        let closeness = finder.closeness ?? 0
        VStack(spacing: 14) {
            ZStack {
                arc(1).stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round))
                arc(closeness)
                    .stroke(AngularGradient(gradient: colors.heat, center: .center, startAngle: .degrees(start), endAngle: .degrees(start + 360 * sweep)),
                            style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round))
                    .shadow(color: colors.heat(at: closeness).opacity(0.8), radius: size * 0.05)
                    .opacity(finder.closeness == nil ? 0 : isLost ? 0.3 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: closeness)
                VStack(spacing: 2) {
                    if let level = finder.level {
                        Text("\(Int(level.rounded()))")
                            .font(.system(size: size * 0.26, weight: .bold, design: .rounded).monospacedDigit())
                        Text("dBm").font(.system(size: size * 0.07, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    } else {
                        ProgressView().controlSize(.large)
                    }
                }
                .foregroundStyle(.white)
                .opacity(isLost ? 0.4 : 1)
            }
            .frame(width: size, height: size)
            if !isBare { FindAdvice(finder: finder).font(.title2.bold()).padding(.top, -size * 0.12) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(finder.advice.title)
        .accessibilityValue(finder.level.map { "\(Int($0.rounded())) dBm" } ?? "No signal yet")
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func arc(_ part: Double) -> some Shape {
        Circle().inset(by: size * 0.05).trim(from: 0, to: sweep * part).rotation(.degrees(start))
    }
}

/// "Warmer", "Colder" and so on, in the meter's color.
struct FindAdvice: View {
    let finder: Finder
    @Environment(\.darkTheme) private var theme

    var body: some View {
        let isQuiet = finder.advice == .lost || finder.closeness == nil
        Label(finder.advice.title, systemImage: finder.advice.icon)
            .foregroundStyle(isQuiet ? .white.opacity(0.7) : theme.palette.find.heat(at: finder.closeness ?? 0))
    }
}

extension FindGuide.Advice {
    var title: String {
        switch self {
        case .listening: "Listening…"
        case .lost: "Lost it"
        case .veryClose: "Right here"
        case .warmer: "Warmer"
        case .colder: "Colder"
        case .steady: "Keep moving"
        }
    }

    var icon: String {
        switch self {
        case .listening: "ear"
        case .lost: "antenna.radiowaves.left.and.right.slash"
        case .veryClose: "scope"
        case .warmer: "arrow.up.right"
        case .colder: "arrow.down.right"
        case .steady: "arrow.left.and.right"
        }
    }

    var hint: String {
        switch self {
        case .listening: "Waiting to hear it."
        case .lost: "It hasn't been heard for a while. Go back to where it was louder. It may also be asleep or switched off."
        case .veryClose: "It's probably within a step or two. Look inside, behind and above things."
        case .warmer: "Keep going this way."
        case .colder: "Turn around, or try another direction."
        case .steady: "Walk slowly, a few steps in one direction. Your body blocks the signal, so turning on the spot helps too."
        }
    }
}
