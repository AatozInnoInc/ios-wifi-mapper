import SwiftUI

/// A look for dark mode, chosen in Settings. Most are in ThemePresets.swift; add one there and `ThemeTests` checks that
/// its text can be read. Light mode always has the plain look.
struct DarkTheme: Identifiable, Hashable {
    enum Group: String, CaseIterable {
        case glowfield = "Glowfield", classics = "Editor classics", halo = "Halo palettes", darkness = "Darkness studies",
             structural = "Structural"
    }

    /// Saved in settings.
    let id: String
    let name: String
    let group: Group
    let note: String
    let palette: Palette

    init(_ id: String, _ name: String, _ group: Group, _ note: String, palette: Palette) {
        (self.id, self.name, self.group, self.note, self.palette) = (id, name, group, note, palette)
    }

    init(_ id: String, _ name: String, _ group: Group, _ note: String, _ colors: ThemeColors) {
        self.init(id, name, group, note, palette: colors.palette)
    }

    static let standard = DarkTheme("standard", "Standard", .glowfield, "Black and blue", palette: .standard)
    static let spaceCow = DarkTheme("spaceCow", "Space Cow", .glowfield, "Orange on night blue, from the app icon", palette: .spaceCow)
    static let all = [standard, spaceCow] + presets

    /// The standard one if there's none by that id.
    static func withID(_ id: String?) -> DarkTheme { all.first { $0.id == id } ?? .standard }

    static func == (a: DarkTheme, b: DarkTheme) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// The colors of one look. Signal colors aren't here: a heatmap means the same thing in every theme.
struct Palette {
    /// Behind lists, fading to `pageBottom` if there is one, and behind their rows. Nil leaves both to the system.
    var page: Color?
    var pageBottom: Color?
    var row: Color?
    /// Text and icons that can be tapped. Nil is the app's own blue.
    var accent: Color?
    /// The main button of a screen. Nil text is the system's white.
    var button: Color
    var buttonText: Color?
    var plan: PlanColors
    var find: FindColors

    /// Panels and labels over the camera.
    var overCamera: Color { page ?? .black }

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

    /// See-through, for the minimap over the camera.
    var overCamera: PlanColors {
        PlanColors(background: background.opacity(0.72), room: room.opacity(0.8), wall: wall, text: text, window: window)
    }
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

    /// A panel over the camera: dark glass in the theme's color.
    func cameraPanel(_ radius: CGFloat) -> some View { modifier(CameraPanel(radius: radius)) }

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
            .background {
                if let page = palette.page {
                    LinearGradient(colors: [page, palette.pageBottom ?? page], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                }
            }
    }
}

/// A style rather than a few modifiers, so that a plainer button in the same stack keeps its own colors.
private struct ProminentButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Styled(configuration: configuration) }

    private struct Styled: View {
        let configuration: Configuration
        @ThemePalette private var palette
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            // The accent color is light in dark mode, so rows can be read; white on it can't.
            let button = Button(configuration).buttonStyle(.borderedProminent).tint(palette.button)
            // A theme's text color is for its bright button, and can't be read on the gray of one that's off.
            if let text = palette.buttonText, isEnabled { button.foregroundStyle(text) } else { button }
        }
    }
}

private struct CameraPanel: ViewModifier {
    let radius: CGFloat
    @Environment(\.darkTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(theme.palette.overCamera.opacity(0.72), in: shape)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder((theme.palette.accent ?? Color(.accent)).opacity(0.45)) }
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
