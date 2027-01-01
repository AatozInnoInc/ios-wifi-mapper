import SwiftUI

/// A look for dark mode, chosen in Settings. To add one, add a case, its name and its colors; `ThemeTests` checks that
/// its text can be read. Light mode always has the plain look.
enum DarkTheme: String, CaseIterable, Identifiable {
    case standard, spaceCow

    var id: String { rawValue }

    var name: String {
        switch self {
        case .standard: "Standard"
        case .spaceCow: "Space Cow"
        }
    }

    var palette: Palette {
        switch self {
        case .standard: .standard
        case .spaceCow: .spaceCow
        }
    }
}

/// The colors of one look. Signal colors aren't here: a heatmap means the same thing in every theme.
struct Palette {
    /// Behind lists, and behind their rows. Nil leaves both to the system.
    var page: Color?
    var row: Color?
    /// Text and icons that can be tapped. Nil is the app's own blue.
    var accent: Color?
    /// The main button of a screen. Nil text is the system's white.
    var button: Color
    var buttonText: Color?
    var plan: PlanColors
    var find: FindColors

    static let standard = Palette(button: Color(.buttonFill), plan: .blueprint, find: .neon)

    /// From the app icon.
    static let spaceCow = Palette(
        page: Color(hex: 0x161B2E), row: Color(hex: 0x2B304A), accent: Color(hex: 0xFF7C2A),
        button: Color(hex: 0xFF7C2A), buttonText: Color(hex: 0x161B2E),
        plan: PlanColors(background: Color(hex: 0x1C2C44), room: Color(hex: 0x28405A), wall: Color(hex: 0xFFDCA8),
                         text: Color(hex: 0xFFF1DE), window: Color(hex: 0x5CCFC2)),
        find: FindColors(top: Color(hex: 0x10142A), bottom: Color(hex: 0x33244F), cool: Color(hex: 0x4FC3B6),
                         mild: Color(hex: 0x8C7BFF), warm: Color(hex: 0xFF7C2A), hot: Color(hex: 0xFFC05C),
                         buttonText: Color(hex: 0x161B2E)))
}

/// A floor plan's colors.
struct PlanColors {
    var background, room, wall, text, window: Color

    static let blueprint = PlanColors(background: Color(red: 0.118, green: 0.306, blue: 0.549), room: Color(red: 0.165, green: 0.365, blue: 0.624),
                                      wall: .white, text: Color(red: 0.91, green: 0.94, blue: 1), window: Color(red: 1, green: 0.82, blue: 0.4))
    /// Black on white, for images and reports.
    static let clean = PlanColors(background: .white, room: Color(white: 0.96), wall: Color(white: 0.12), text: Color(white: 0.12),
                                  window: Color(red: 0.85, green: 0.28, blue: 0.06))
    static let minimap = PlanColors(background: .black.opacity(0.55), room: .white.opacity(0.08), wall: .white,
                                    text: Color(red: 0.91, green: 0.94, blue: 1), window: Color(red: 1, green: 0.82, blue: 0.4))
}

/// The Find screens, which are always dark. Cool to hot is far to near; warm also marks what can be tapped.
struct FindColors {
    var top, bottom, cool, mild, warm, hot: Color
    var buttonText = Color.white

    static let neon = FindColors(top: Color(red: 0.07, green: 0.03, blue: 0.18), bottom: Color(red: 0.22, green: 0.08, blue: 0.42),
                                 cool: Color(red: 0.13, green: 0.88, blue: 1), mild: Color(red: 0.62, green: 0.36, blue: 1),
                                 warm: Color(red: 1, green: 0.22, blue: 0.60), hot: Color(red: 1, green: 0.60, blue: 0.26))

    var background: LinearGradient { LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom) }
    var heat: Gradient { Gradient(colors: [cool, mild, warm, hot]) }

    func heat(at closeness: Double) -> Color {
        closeness < 0.3 ? cool : closeness < 0.55 ? mild : closeness < 0.85 ? warm : hot
    }
}

extension EnvironmentValues {
    @Entry var darkTheme = DarkTheme.standard
}

/// The colors for where a view is: the chosen theme's in the dark, the plain ones in the light.
@propertyWrapper
struct ThemePalette: DynamicProperty {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.darkTheme) private var theme

    var wrappedValue: Palette { scheme == .dark ? theme.palette : .standard }
}

extension View {
    /// Gives a whole window its theme. Sheets and covers inherit it.
    func themed(_ theme: DarkTheme) -> some View {
        modifier(ThemeTint()).environment(\.darkTheme, theme)
    }

    /// Dark whatever the device is set to, such as over the camera.
    func alwaysDark() -> some View {
        modifier(ThemeTint()).environment(\.colorScheme, .dark)
    }

    /// The theme's color behind a page. Lists are see-through on it.
    func themedPage() -> some View { modifier(ThemedPage()) }

    /// The main button of a screen.
    func prominent() -> some View { buttonStyle(ProminentButtonStyle()) }

    /// The look of the Find screens.
    func findPage() -> some View { modifier(FindPage()) }

    func findButton() -> some View { modifier(FindButton()) }

    func findCard() -> some View {
        padding(14)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)) }
    }
}

private struct ThemeTint: ViewModifier {
    @ThemePalette private var palette

    func body(content: Content) -> some View { content.tint(palette.accent) }
}

private struct ThemedPage: ViewModifier {
    @ThemePalette private var palette

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(palette.page == nil ? .automatic : .hidden)
            .background { if let page = palette.page { page.ignoresSafeArea() } }
    }
}

/// A style rather than a few modifiers, so that a plainer button in the same stack keeps its own colors.
private struct ProminentButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @ThemePalette private var palette

        var body: some View {
            // The accent color is light in dark mode, so rows can be read; white on it can't.
            let button = Button(configuration).buttonStyle(.borderedProminent).tint(palette.button)
            if let text = palette.buttonText { button.foregroundStyle(text) } else { button }
        }
    }
}

private struct FindButton: ViewModifier {
    @Environment(\.darkTheme) private var theme

    func body(content: Content) -> some View {
        content.buttonStyle(.borderedProminent).tint(theme.palette.find.warm).foregroundStyle(theme.palette.find.buttonText)
    }
}

private struct FindPage: ViewModifier {
    @Environment(\.darkTheme) private var theme

    func body(content: Content) -> some View {
        let colors = theme.palette.find
        content
            .background(colors.background.ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .tint(colors.warm)
            #if os(iOS)
            // The bar isn't part of this view, so it would keep the system's light look: a black title on a dark page. It
            // only takes a color scheme while its background shows. A Mac's title bar adapts by itself.
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(colors.top, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            #endif
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
