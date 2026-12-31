import IOBluetooth
import WiFiMapperCore

/// Classic Bluetooth on the Mac: speakers, headsets, keyboards and older gadgets, with their real addresses. Only ones in
/// pairing mode, or already connected to this Mac, answer. Signal strength comes from connected ones alone.
@MainActor
final class ClassicBluetoothScanner: NSObject, RadioScanner {
    let kinds: Set<RadioKind> = [.bluetoothClassic]
    private(set) var status = RadioStatus.idle
    private var inquiry: IOBluetoothDeviceInquiry?
    private var output: AsyncStream<Sighting>.Continuation?

    func sightings() -> AsyncStream<Sighting> {
        AsyncStream(bufferingPolicy: .bufferingNewest(100)) { continuation in
            output = continuation
            let inquiry = IOBluetoothDeviceInquiry(delegate: self)
            inquiry?.updateNewDeviceNames = true
            self.inquiry = inquiry
            // The LE scanner reports Bluetooth being off or refused; saying it twice wouldn't help.
            status = inquiry?.start() == kIOReturnSuccess ? .listening : .idle
            let connected = Task { @MainActor in
                while !Task.isCancelled {
                    for case let device as IOBluetoothDevice in IOBluetoothDevice.pairedDevices() ?? [] where device.isConnected() {
                        self.report(device)
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            continuation.onTermination = { _ in
                connected.cancel()
                Task { @MainActor in self.stop() }
            }
        }
    }

    private func stop() {
        output = nil
        inquiry?.stop()
        inquiry = nil
        status = .idle
    }

    private func report(_ device: IOBluetoothDevice) {
        guard let text = device.addressString, let address = HardwareAddress(text) else { return }
        // 127 means "not connected"; 0 means "no reading".
        let rssi = Int(device.rawRSSI())
        output?.yield(Sighting(Emitter(kind: .bluetoothClassic, platformID: address.description, address: address, name: device.name),
                               rssi: rssi < 0 ? rssi : nil))
    }
}

extension ClassicBluetoothScanner: IOBluetoothDeviceInquiryDelegate {
    nonisolated func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!) {
        MainActor.assumeIsolated { if let device { report(device) } }
    }

    nonisolated func deviceInquiryDeviceNameUpdated(_ sender: IOBluetoothDeviceInquiry!, device: IOBluetoothDevice!, devicesRemaining: UInt32) {
        MainActor.assumeIsolated { if let device { report(device) } }
    }

    nonisolated func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry!, error: IOReturn, aborted: Bool) {
        MainActor.assumeIsolated {
            guard !aborted, output != nil, sender === inquiry else { return }
            // One inquiry lasts about ten seconds; carry on while someone is listening.
            sender.clearFoundDevices()
            sender.start()
        }
    }
}
