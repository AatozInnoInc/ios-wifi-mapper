import SwiftUI
import WiFiMapperCore

/// Setting up live signal strength: add the Glowfield Signal shortcut, and turn on the automation that starts it.
struct LiveSignalView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SignalBridge.self) private var bridge
    @Environment(\.openURL) private var openURL
    /// False once iOS has refused to hand the file straight to Shortcuts; the share sheet always can.
    @State private var canOpen = true

    var body: some View {
        PageList {
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { _ in status }
            } footer: {
                Text("Apple doesn't let apps read Wi-Fi signal strength, but a shortcut can. This one runs in the background while Glowfield is open, and stops when you leave.")
            }

            Section(settings.hasLiveSignal ? "Set it up again" : "Set it up") {
                step(1, "Add the shortcut to Apple's Shortcuts app.")
                if let file = ShortcutFile.url {
                    Button("Add the Shortcut", systemImage: "plus.app") {
                        openURL(file) { opened in canOpen = opened }
                    }
                    if !canOpen { ShareLink("Share It to Shortcuts", item: file) }
                }
                if #available(iOS 27, *) {
                    step(2, "Tap **Edit**. Tap the arrow next to **When Glowfield is Opened**, then turn on **Enabled**.")
                } else {
                    step(2, "In Shortcuts, open **Automation**, tap **+**, then **App**. Choose Glowfield, **Is Opened** and **Run Immediately**, tap Next, and pick **Glowfield Signal**.")
                }
                step(3, "Come back here. If iOS asks about sharing Wi-Fi details with Glowfield, choose **Always Allow**.")
            }
        }
        .navigationTitle("Live Signal")
        .task { await bridge.watch() }
    }

    @ViewBuilder
    private var status: some View {
        if let r = bridge.fresh(within: 8) {
            HStack(spacing: 12) {
                SignalBarsView(bars: r.bars(settings.grade), estimated: false, size: 28)
                VStack(alignment: .leading) {
                    Text(r.strengthText).font(.title2.bold().monospacedDigit())
                    Text("Live").font(.subheadline).foregroundStyle(.green)
                }
            }
        } else {
            Label(settings.hasLiveSignal ? "Not receiving. Close Glowfield and open it again." : "Not set up yet", systemImage: "antenna.radiowaves.left.and.right.slash")
                .foregroundStyle(.secondary)
        }
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Text("\(n)").font(.headline).frame(width: 26, height: 26).background(Circle().fill(.tint.opacity(0.2)))
            Text(text)
        }
    }
}

/// The signed shortcut that comes with the app (scripts/make-shortcut.py).
enum ShortcutFile {
    static let url = Bundle.main.url(forResource: "Glowfield Signal", withExtension: "shortcut")
}
