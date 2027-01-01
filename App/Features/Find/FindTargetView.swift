import SwiftUI
import WiFiMapperCore

/// Choosing what to look for: type an address or a name, and see which nearby devices it could be, and why.
struct FindTargetView: View {
    let bluetooth: RadioModel
    let wifi: RadioModel
    let hosts: [DeviceScanner.Host]
    @State var query = ""
    @Environment(\.darkTheme) private var theme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Address or name", text: $query, prompt: Text("00:1B:63:12:34:56 or Bedroom Lamp"))
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .foregroundStyle(.white)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .findCard()
                if let address = target.address { AddressCard(details: address.details()) }
                ForEach(bluetooth.problems + wifi.problems, id: \.self) {
                    Text($0).font(.footnote).foregroundStyle(colors.hot)
                }
                if !query.isEmpty { results }
                Text(Self.limits).font(.footnote).foregroundStyle(.white.opacity(0.55))
            }
            .padding()
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .findPage()
        .navigationTitle("Find a Device")
        .inlineTitle()
        .task { await bluetooth.listen() }
        .task { await wifi.listen() }
    }

    private var colors: FindColors { theme.palette.find }
    private var target: FindTarget { FindTarget(query: query) }

    @ViewBuilder
    private var results: some View {
        let heard = bluetooth.heard + wifi.heard
        let levels = Dictionary(heard.compactMap { h in h.level.map { (h.id, Int($0.rounded())) } }, uniquingKeysWith: { a, _ in a })
        let found = EmitterMatcher.rank(target, among: heard.map(\.emitter) + hosts.map(\.emitter), rssi: levels)
        Text(found.isEmpty ? "Nothing nearby matches yet" : "Could be").font(.headline).foregroundStyle(.white)
        if found.isEmpty {
            Text("Keep this open and walk around. Most devices are only heard from a room or two away, and some speak up only every few seconds.")
                .font(.callout).foregroundStyle(.white.opacity(0.7))
        }
        ForEach(found.prefix(20)) { c in
            if Finder.canFollow(c.emitter.kind) {
                NavigationLink { FindView(c.emitter) } label: { CandidateRow(candidate: c, level: levels[c.id]) }.buttonStyle(.plain)
            } else {
                CandidateRow(candidate: c, level: levels[c.id])
            }
        }
    }

    #if os(macOS)
    static let limits = "Apple hides Bluetooth LE addresses from apps, so those devices are matched by name, maker and what they broadcast. Zigbee, Z-Wave and Thread devices can't be heard at all."
    #else
    static let limits = "Apple hides Bluetooth LE addresses from apps, so devices are matched by name, maker and what they broadcast. On Wi-Fi, this device can follow only the access point it's connected to. A Mac can follow any of them, and older Bluetooth devices. Zigbee, Z-Wave and Thread devices can't be heard at all."
    #endif
}

private struct AddressCard: View {
    let details: AddressDetails
    @Environment(\.darkTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(details.address.description).font(.headline.monospaced()).foregroundStyle(theme.palette.find.cool)
            Text(details.maker.map { "Made by \($0)" }
                ?? (details.isLocallyAdministered ? "A made-up address, so it doesn't say who made the device" : "Maker unknown"))
                .foregroundStyle(.white)
            Text(details.radioHint).font(.footnote).foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .findCard()
    }
}

private struct CandidateRow: View {
    let candidate: MatchCandidate
    let level: Int?
    @Environment(\.darkTheme) private var theme
    private var colors: FindColors { theme.palette.find }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.emitter.name ?? "Unnamed").font(.headline).foregroundStyle(.white)
                ForEach(candidate.reasons, id: \.self) {
                    Text($0.explanation).font(.footnote).foregroundStyle(.white.opacity(0.75))
                }
                if candidate.emitter.kind == .networkHost {
                    Text("On your network, with no signal to follow. Unplug things one at a time and watch the Devices tab.")
                        .font(.footnote).foregroundStyle(colors.cool)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(confidence.text).font(.caption.bold()).foregroundStyle(confidence.color)
                Text(candidate.emitter.kind.displayName).font(.caption).foregroundStyle(.white.opacity(0.6))
                if let level { Text("\(level) dBm").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.6)) }
            }
        }
        .findCard()
        .contentShape(Rectangle())
    }

    private var confidence: (text: String, color: Color) {
        switch candidate.confidence {
        case .certain: ("That's it", colors.hot)
        case .likely: ("Likely", colors.warm)
        case .possible: ("Possible", colors.cool)
        }
    }
}
