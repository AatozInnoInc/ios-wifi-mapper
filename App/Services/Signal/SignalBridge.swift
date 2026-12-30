import Foundation
import Observation
import WiFiMapperCore

/// Where measured readings arrive. The companion Shortcut calls an App Intent (or opens a
/// wifimapper:// URL), which delivers here; whoever is waiting for a reading gets it.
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

    private func expire(_ id: UUID) {
        waiters.removeValue(forKey: id)?.resume(returning: nil)
    }
}
