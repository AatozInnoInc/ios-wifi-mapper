import Foundation
import Observation
import WiFiMapperCore

/// Follows one device: listens for it, drives the meter, and works out where it is from readings with a known position.
@MainActor
@Observable
final class Finder {
    let emitter: Emitter
    private(set) var level: Double?
    private(set) var closeness: Double?
    private(set) var advice = FindGuide.Advice.listening
    private(set) var problem: String?
    private(set) var estimate: FindEstimate?
    /// Where readings were taken, and how strong they were (dBm).
    private(set) var samples: [(point: PlanPoint, rssi: Double)] = []
    var spots: [PlanPoint] { samples.map(\.point) }
    var cellSize: Double { session.cellSize }
    var sound = true

    @ObservationIgnored private var session: FindSession
    @ObservationIgnored private var plan = FloorPlan()
    @ObservationIgnored private var lastHeard = Date.distantPast
    @ObservationIgnored private var needsEstimate = false
    /// The phone has left the access point being followed for another, and only hears that one now.
    @ObservationIgnored private var hasSwitched = false
    #if os(macOS)
    private static let wifiInterval = 4.0
    #else
    private static let wifiInterval = 1.0
    #endif
    /// Where the device is now, when something such as AR knows.
    @ObservationIgnored var position: () -> WorldPoint? = { nil }

    /// Whether this device gives a steady enough signal from this kind of radio to walk by. iPhone and iPad only learn the
    /// level of the access point they've joined, and only once live signal is set up.
    static func canFollow(_ kind: RadioKind) -> Bool {
        #if os(macOS)
        [.bluetoothLE, .bluetoothClassic, .wifiAccessPoint].contains(kind)
        #else
        kind == .bluetoothLE || (kind == .wifiAccessPoint && AppSettings.shared.hasLiveSignal)
        #endif
    }

    init(_ emitter: Emitter) {
        self.emitter = emitter
        session = FindSession(target: FindTarget(address: emitter.address, name: emitter.name), emitterID: emitter.id,
                              filter: FindGuide.filter(for: emitter.kind, interval: Self.wifiInterval))
    }

    /// Runs until the task is cancelled.
    func run() async {
        #if DEBUG
        if ScreenshotMode.isOn {
            use(SampleData.plan)
            for o in SampleData.walk(to: emitter) { hear(o) }
            await locate()
            refresh()
            return
        }
        #endif
        guard let scanner = Self.scanner(for: emitter.kind) else { return }
        let clicker = Clicker()
        defer { clicker.stop() }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                for await s in scanner.sightings() {
                    #if os(iOS)
                    if self.emitter.kind == .wifiAccessPoint { self.hasSwitched = s.emitter.id != self.emitter.id }
                    #endif
                    guard s.emitter.id == self.emitter.id else { continue }
                    var o = s.observation
                    o.position = self.position()
                    self.hear(o)
                }
            }
            group.addTask { @MainActor in
                while !Task.isCancelled {
                    if case .blocked(let why) = scanner.status {
                        self.problem = why
                    } else {
                        self.problem = self.hasSwitched ? Self.switched : nil
                    }
                    self.refresh()
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            group.addTask { @MainActor in
                while !Task.isCancelled {
                    if let c = self.closeness, self.advice != .lost { clicker.click(closeness: c, sound: self.sound) }
                    try? await Task.sleep(for: .seconds(FindGuide.clickInterval(closeness: self.closeness ?? 0)))
                }
            }
            group.addTask { @MainActor in
                while !Task.isCancelled {
                    await self.locate()
                    try? await Task.sleep(for: .seconds(1.5))
                }
            }
        }
    }

    /// Positions from now on are on this plan. An empty one means open space, as in AR.
    func use(_ plan: FloorPlan) {
        self.plan = plan
        session.forgetPositions()
        samples = []
        estimate = nil
        needsEstimate = false
    }

    /// The user says where they are; the smoothed level counts as heard there.
    func markHere(_ p: PlanPoint) {
        guard let level, advice != .lost else { return }
        hear(EmitterObservation(emitterID: emitter.id, rssi: Int(level.rounded()), position: WorldPoint(p.x, 1.2, p.y)))
    }

    private func hear(_ o: EmitterObservation) {
        guard session.record(o) != nil else { return }
        lastHeard = max(lastHeard, o.timestamp)
        if o.position != nil {
            samples = session.samples
            needsEstimate = true
        }
    }

    private func refresh() {
        level = session.filter.value
        closeness = session.filter.closeness
        #if DEBUG
        let now = ScreenshotMode.isOn ? lastHeard : Date()
        #else
        let now = Date()
        #endif
        advice = FindGuide.advice(closeness: closeness, trend: session.filter.trend, silence: now.timeIntervalSince(lastHeard),
                                  patience: FindGuide.patience(for: emitter.kind, interval: Self.wifiInterval))
    }

    /// Searching the whole floor takes a moment, so it happens off the main thread.
    private func locate() async {
        guard needsEstimate else { return }
        needsEstimate = false
        let session = session, plan = plan
        let found = await Task.detached(priority: .userInitiated) { session.estimate(plan: plan) }.value
        // Positions may have started over meanwhile.
        if !samples.isEmpty { estimate = found }
    }

    private static let switched = "Your device has switched to another access point. Walk back until it reconnects, or go back and follow the new one."

    private static func scanner(for kind: RadioKind) -> (any RadioScanner)? {
        switch kind {
        case .bluetoothLE: BluetoothLEScanner()
        case .wifiAccessPoint: AccessPointScanner()
        #if os(macOS)
        case .bluetoothClassic: ClassicBluetoothScanner()
        #endif
        default: nil
        }
    }
}
