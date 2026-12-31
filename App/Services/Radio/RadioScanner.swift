import Foundation
import Observation
import WiFiMapperCore

/// One thing heard once: what it is, and how loud it was.
struct Sighting: Sendable {
    var emitter: Emitter
    var observation: EmitterObservation

    init(_ emitter: Emitter, rssi: Int?, channel: Int? = nil, txPower: Int? = nil) {
        self.emitter = emitter
        observation = EmitterObservation(emitterID: emitter.id, rssi: rssi, channel: channel, txPower: txPower)
    }
}

enum RadioStatus: Equatable {
    case idle, listening
    /// Can't listen, and what to do about it.
    case blocked(String)
}

/// A source of sightings. Bluetooth and Wi-Fi are built in; a plug-in receiver would be another one of these.
@MainActor
protocol RadioScanner: AnyObject {
    var kinds: Set<RadioKind> { get }
    var status: RadioStatus { get }
    /// Listens for as long as something is reading the stream.
    func sightings() -> AsyncStream<Sighting>
}

/// What the radios have heard, refreshed for the screen twice a second however fast readings arrive.
@MainActor
@Observable
final class RadioModel {
    private(set) var heard: [HeardEmitter] = []
    private(set) var statuses: [RadioStatus] = []
    @ObservationIgnored private let scanners: [any RadioScanner]
    @ObservationIgnored private var catalog = EmitterCatalog()

    private var kinds: Set<RadioKind> { scanners.reduce(into: []) { $0.formUnion($1.kinds) } }
    /// Why nothing, or not everything, can be heard.
    var problems: [String] { statuses.compactMap { if case .blocked(let why) = $0 { why } else { nil } } }

    init(_ scanners: [any RadioScanner]) {
        self.scanners = scanners
    }

    /// Runs until the task is cancelled, which a screen's `.task` does when it goes away.
    func listen() async {
        #if DEBUG
        if ScreenshotMode.isOn {
            for s in SampleData.sightings { catalog.record(s.emitter, s.observation) }
            heard = catalog.list(kinds)
            return
        }
        #endif
        await withTaskGroup(of: Void.self) { group in
            for scanner in scanners {
                group.addTask { @MainActor in
                    for await s in scanner.sightings() { self.catalog.record(s.emitter, s.observation) }
                }
            }
            group.addTask { @MainActor in
                while !Task.isCancelled {
                    self.catalog.forget(quietSince: Date().addingTimeInterval(-60))
                    self.heard = self.catalog.list(self.kinds)
                    self.statuses = self.scanners.map(\.status)
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }
    }

    static func bluetooth() -> RadioModel {
        #if os(macOS)
        RadioModel([BluetoothLEScanner(), ClassicBluetoothScanner()])
        #else
        RadioModel([BluetoothLEScanner()])
        #endif
    }

    static func wifi() -> RadioModel { RadioModel([AccessPointScanner()]) }
}
