import Foundation
import Observation
import WiFiMapperCore
#if os(iOS)
import UIKit
#endif

/// Where measured readings arrive: from the Glowfield Signal shortcut through `SendWiFiSignalIntent`, or from the Mac's own
/// Wi-Fi. Whoever is waiting for a reading gets it.
@MainActor
@Observable
final class SignalBridge {
    static let shared = SignalBridge()

    private(set) var latest: SignalReading?
    /// Recent readings, newest last, for the Signal tab's history.
    private(set) var history: [SignalReading] = []
    private var waiters: [UUID: CheckedContinuation<SignalReading?, Never>] = [:]

    func deliver(_ reading: SignalReading) {
        latest = reading
        history.append(reading)
        if history.count > 200 { history.removeFirst(history.count - 200) }
        let pending = waiters
        waiters.removeAll()
        for (_, c) in pending { c.resume(returning: reading) }
    }

    /// Waits for the next reading, or nil after `timeout`.
    func next(timeout: Duration) async -> SignalReading? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<SignalReading?, Never>) in
                waiters[id] = c
                Task { @MainActor in
                    try? await Task.sleep(for: timeout)
                    self.expire(id)
                }
            }
        } onCancel: {
            Task { @MainActor in self.expire(id) }
        }
    }

    /// The latest reading if it's recent enough to stand for "now".
    func fresh(within seconds: TimeInterval) -> SignalReading? {
        guard let latest, Date().timeIntervalSince(latest.timestamp) <= seconds else { return nil }
        return latest
    }

    // MARK: Pacing the shortcut

    private var watchers = 0
    private var runs: [String] = []

    /// Asks for a reading a second for as long as the calling view's task lives.
    func watch() async {
        watchers += 1
        defer { watchers -= 1 }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
    }

    /// Seconds the shortcut should wait before its next reading: one while something is waiting for a reading or showing the
    /// signal, three otherwise. Nil tells it to stop, because the app is no longer open, or because a newer run has taken
    /// over (iOS starts one each time the app opens).
    ///
    /// The shortcut does the waiting, not the app: iOS shows "Automation failed" if the app is closed during a call.
    func pause(run: String, isOpen: Bool = SignalBridge.appIsOpen()) -> Int? {
        if !runs.contains(run) { runs.append(run) }
        guard isOpen, run == runs.last else { return nil }
        return watchers > 0 || !waiters.isEmpty ? 1 : 3
    }

    static func appIsOpen() -> Bool {
        #if os(iOS)
        UIApplication.shared.applicationState != .background
        #else
        true
        #endif
    }

    private func expire(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume(returning: nil)
    }
}
