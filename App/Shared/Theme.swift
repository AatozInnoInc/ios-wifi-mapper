import SwiftUI

/// The synthwave look of the Find screens: neon on deep violet, always dark.
enum Theme {
    static let ink = Color(red: 0.07, green: 0.03, blue: 0.18)
    static let violet = Color(red: 0.22, green: 0.08, blue: 0.42)
    static let cyan = Color(red: 0.13, green: 0.88, blue: 1)
    static let purple = Color(red: 0.62, green: 0.36, blue: 1)
    static let pink = Color(red: 1, green: 0.22, blue: 0.60)
    static let orange = Color(red: 1, green: 0.60, blue: 0.26)

    static let background = LinearGradient(colors: [ink, violet], startPoint: .top, endPoint: .bottom)
    /// Cold to hot.
    static let heat = Gradient(colors: [cyan, purple, pink, orange])

    static func heat(at closeness: Double) -> Color {
        closeness < 0.3 ? cyan : closeness < 0.55 ? purple : closeness < 0.85 ? pink : orange
    }
}

extension View {
    /// The main button of a screen. The accent color is light in dark mode, so rows can be read; white on it can't.
    func prominent() -> some View {
        buttonStyle(.borderedProminent).tint(Color(.buttonFill))
    }

    func synthwave() -> some View {
        background(Theme.background.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .tint(Theme.pink)
            #if os(iOS)
            // The bar isn't part of this view, so it would keep the system's light look: a black title on violet. It only
            // takes a color scheme while its background shows. A Mac's title bar adapts by itself.
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(Theme.ink, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
    }

    func neonCard() -> some View {
        padding(14)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)) }
    }
}
