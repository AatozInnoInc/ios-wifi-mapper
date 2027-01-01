import SwiftUI

/// The owner's themes, shared with their other apps. Their ids are saved in settings, so don't change one.
extension DarkTheme {
    static let presets = [
        DarkTheme("dracula", "Dracula", .classics, "Purple and pink on midnight",
                  ThemeColors(base: 0x282A36, 0x1D1E28, panel: 0x2F3142, raised: 0x3A3C52, field: 0x21222C,
                              text: 0xF8F8F2, accent: 0xBD93F9, glow: 0xFF79C6, signal: 0x8BE9FD)),
        DarkTheme("one-dark-pro", "One Dark Pro", .classics, "Atom's calm blue-grey with sky-blue accents",
                  ThemeColors(base: 0x282C34, 0x21252B, panel: 0x2C313A, raised: 0x353B45, field: 0x1E2227,
                              text: 0xE6E9EF, accent: 0x61AFEF, glow: 0xC678DD, signal: 0xE5C07B)),
        DarkTheme("synthwave", "Synthwave", .classics, "Neon magenta and cyan, turned down a notch",
                  ThemeColors(base: 0x241B3A, 0x150E25, panel: 0x2B2046, raised: 0x362857, field: 0x1A1230,
                              text: 0xFDF4FF, accent: 0xFF5FD2, glow: 0xFF8A3D, signal: 0x36F9F6)),
        DarkTheme("cyberpunk", "Cyberpunk", .classics, "Acid yellow and hot cyan on a night-city blue",
                  ThemeColors(base: 0x0D0F1A, 0x07080F, panel: 0x141829, raised: 0x1C2138, field: 0x0A0C15,
                              text: 0xEAF2FF, accent: 0xFCEE0A, glow: 0x00F0FF, signal: 0xFF2A6D)),
        // Nord's own cards are 0x3B4252, where gray captions are too faint.
        DarkTheme("nord", "Nord", .classics, "Arctic frost blues",
                  ThemeColors(base: 0x2E3440, 0x272C36, panel: 0x353B49, raised: 0x434C5E, field: 0x2A2F3A,
                              text: 0xECEFF4, accent: 0x88C0D0, glow: 0x81A1C1, signal: 0xB48EAD)),
        DarkTheme("gruvbox", "Gruvbox", .classics, "Retro warm browns with golden yellow",
                  ThemeColors(base: 0x282828, 0x1D2021, panel: 0x32302F, raised: 0x3C3836, field: 0x1D2021,
                              text: 0xFBF1C7, accent: 0xFABD2F, glow: 0xFE8019, signal: 0x83A598)),
        DarkTheme("catppuccin-mocha", "Catppuccin Mocha", .classics, "Soothing pastels on deep mocha",
                  ThemeColors(base: 0x1E1E2E, 0x181825, panel: 0x262637, raised: 0x313244, field: 0x181825,
                              text: 0xCDD6F4, accent: 0xCBA6F7, glow: 0xF5C2E7, signal: 0x89DCEB)),
        DarkTheme("ember", "Ember", .halo, "Amber light on warm black",
                  ThemeColors(base: 0x16130F, 0x0C0A08, panel: 0x1E1A15, raised: 0x28221B, field: 0x0F0D0A,
                              text: 0xF3EDE4, accent: 0xFFBD6C, glow: 0xFFAA50, signal: 0xFF6B3D)),
        DarkTheme("jade", "Jade", .halo, "Mint-green light on forest black",
                  ThemeColors(base: 0x0D1512, 0x070C0A, panel: 0x12201A, raised: 0x192B23, field: 0x0A110E,
                              text: 0xE8F4ED, accent: 0x7AF0B8, glow: 0x5ADCA0, signal: 0xFFD166)),
        DarkTheme("orchid", "Orchid", .halo, "Violet bloom on aubergine",
                  ThemeColors(base: 0x140F1A, 0x0A070E, panel: 0x1C1525, raised: 0x261D32, field: 0x0E0A13,
                              text: 0xEFE8F6, accent: 0xE296FF, glow: 0xBE78FF, signal: 0x6BE4FF)),
        DarkTheme("copper", "Copper", .halo, "Salmon-copper light on smoked wood",
                  ThemeColors(base: 0x16110E, 0x0B0807, panel: 0x1F1814, raised: 0x2A211B, field: 0x0F0B09,
                              text: 0xF4EBE5, accent: 0xFFA07A, glow: 0xE67850, signal: 0x7AD7F0)),
        DarkTheme("sulfur", "Sulfur", .halo, "Electric yellow on olive black",
                  ThemeColors(base: 0x14140D, 0x0A0A06, panel: 0x1C1C12, raised: 0x262619, field: 0x0D0D08,
                              text: 0xF2F1E4, accent: 0xF5E05C, glow: 0xDCD246, signal: 0xA99BFF)),
        DarkTheme("rose", "Rose", .halo, "Pink neon on dusk",
                  ThemeColors(base: 0x170F13, 0x0B070A, panel: 0x20151B, raised: 0x2B1D24, field: 0x10090D,
                              text: 0xF6E9EE, accent: 0xFF96B4, glow: 0xF06E96, signal: 0x8CF0D2)),
        DarkTheme("moss", "Moss", .halo, "Lantern amber over green moss",
                  ThemeColors(base: 0x12150F, 0x080A07, panel: 0x191E14, raised: 0x22291C, field: 0x0C0F0A,
                              text: 0xEEF2E7, accent: 0xFFC86E, glow: 0x96C86E, signal: 0x96C86E)),
        DarkTheme("mono", "Mono", .halo, "Pure white light, no hue",
                  ThemeColors(base: 0x131313, 0x080808, panel: 0x1B1B1B, raised: 0x252525, field: 0x0C0C0C,
                              text: 0xF0F0F0, accent: 0xECECEC, glow: 0xC8C8C8, signal: 0x7FD1FF)),
        DarkTheme("chroled", "CHROLED", .darkness, "True-black OLED with an electric-blue accent",
                  ThemeColors(base: 0x000000, 0x000000, panel: 0x0B0C0E, raised: 0x15171B, field: 0x050506,
                              text: 0xF2F4F7, accent: 0x4D94FF, glow: 0x8FB8FF, signal: 0xC9D1DC)),
        DarkTheme("blackout", "Blackout", .darkness, "Pure black, maximum contrast, one neon",
                  ThemeColors(base: 0x000000, 0x000000, panel: 0x080808, raised: 0x131313, field: 0x000000,
                              text: 0xFFFFFF, accent: 0x39FF88, glow: 0x39FF88, signal: 0xFF3DF2)),
        DarkTheme("avoid-pure-black", "Avoid Pure Black", .darkness, "Soft charcoal for long sessions, periwinkle accent",
                  ThemeColors(base: 0x16161B, 0x121216, panel: 0x1D1D23, raised: 0x26262E, field: 0x101014,
                              text: 0xE7E7EE, accent: 0x7AA2FF, glow: 0x9D7AFF, signal: 0x5EE0C4)),
        DarkTheme("morpheon-dark", "Morpheon Dark", .darkness, "Dream-state indigo with a teal pulse",
                  ThemeColors(base: 0x141A33, 0x0B0F23, panel: 0x1A2142, raised: 0x232B55, field: 0x0B0F22,
                              text: 0xE6EBFF, accent: 0x2EE6C5, glow: 0x6F7CFF, signal: 0xFF7AD9)),
        DarkTheme("slinky-elegant", "Slinky Elegant", .darkness, "Plum-black satin with champagne gold",
                  ThemeColors(base: 0x1A1218, 0x110B10, panel: 0x231921, raised: 0x2E212B, field: 0x140D12,
                              text: 0xF5ECE6, accent: 0xE8C58A, glow: 0xD4A5C9, signal: 0x9FD6C9)),
        DarkTheme("lozenge", "Lozenge", .structural, "Warm graphite and amber",
                  ThemeColors(base: 0x141317, 0x0F0E12, panel: 0x1D1C21, raised: 0x27262C, field: 0x100F13,
                              text: 0xECEAE6, accent: 0xFFC46B, glow: 0xF0A03C, signal: 0x7FC8FF)),
        DarkTheme("deck", "Deck", .structural, "Cassette-futurism graphite with amber phosphor",
                  ThemeColors(base: 0x221F1D, 0x171514, panel: 0x2B2724, raised: 0x353029, field: 0x0E0D0C,
                              text: 0xF4E6CD, accent: 0xFFB545, glow: 0xFF6B3D, signal: 0xFF5B42)),
        DarkTheme("strata", "Strata", .structural, "Near-black navy with cyan depth",
                  ThemeColors(base: 0x0C1018, 0x07090F, panel: 0x111826, raised: 0x172032, field: 0x070A10,
                              text: 0xDBE7F5, accent: 0x4FE3FF, glow: 0x8FF6FF, signal: 0xFFD16B)),
    ]
}

/// A theme as the other apps describe it. They also have more text colors, and success, warning
/// and danger colors, which aren't used here: signal colors mean the same thing in every theme.
struct ThemeColors {
    /// The page, from top to bottom; cards; raised surfaces; and wells.
    let base1, base2, panel, raised, field: UInt32
    /// Used on floor plans. Elsewhere text stays the system's white: coloring it takes the accent color off tappable rows.
    let text: UInt32
    /// The standout color, the light it casts, and a second standout color.
    let accent, glow, signal: UInt32

    init(base base1: UInt32, _ base2: UInt32, panel: UInt32, raised: UInt32, field: UInt32,
         text: UInt32, accent: UInt32, glow: UInt32, signal: UInt32) {
        (self.base1, self.base2, self.panel, self.raised, self.field) = (base1, base2, panel, raised, field)
        (self.text, self.accent, self.glow, self.signal) = (text, accent, glow, signal)
    }

    /// One rule for every theme. Far to near on the Find screens runs from the signal color, through the accent, to white-hot.
    var palette: Palette {
        Palette(page: Color(hex: base1), pageBottom: Color(hex: base2), row: Color(hex: panel),
                accent: Color(hex: accent), button: Color(hex: accent), buttonText: Color(hex: base2),
                plan: PlanColors(background: Color(hex: field), room: Color(hex: raised), wall: Color(hex: text), text: Color(hex: text),
                                 window: Color(hex: signal)),
                find: FindColors(top: Color(hex: base1), bottom: Color(hex: Self.mix(glow, into: base2, 0.18)), cool: Color(hex: signal),
                                 mild: Color(hex: Self.mix(signal, into: accent, 0.5)), warm: Color(hex: accent), hot: Color(hex: text),
                                 buttonText: Color(hex: base2)))
    }

    private static func mix(_ a: UInt32, into b: UInt32, _ share: Double) -> UInt32 {
        [16, 8, 0].reduce(0) { mixed, shift in
            let (x, y) = (Double(a >> shift & 0xFF), Double(b >> shift & 0xFF))
            return mixed | UInt32((x * share + y * (1 - share)).rounded()) << shift
        }
    }
}
