import CoreBluetooth
import WiFiMapperCore

/// Bluetooth LE advertisements, with live signal strength. Apple replaces each device's address with a UUID made up for
/// this app, so an emitter from here never has a hardware address.
@MainActor
final class BluetoothLEScanner: NSObject, RadioScanner {
    let kinds: Set<RadioKind> = [.bluetoothLE]
    private(set) var status = RadioStatus.idle
    private var central: CBCentralManager?
    private var output: AsyncStream<Sighting>.Continuation?

    func sightings() -> AsyncStream<Sighting> {
        // Readings are only useful fresh: if the reader falls behind, the oldest go.
        AsyncStream(bufferingPolicy: .bufferingNewest(500)) { continuation in
            output = continuation
            // Creating the manager is what asks for permission, so it waits until someone wants to listen.
            central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            continuation.onTermination = { _ in Task { @MainActor in self.stop() } }
        }
    }

    private func stop() {
        if central?.state == .poweredOn { central?.stopScan() }
        central = nil
        output = nil
        status = .idle
    }

    static func problem(_ state: CBManagerState) -> String? {
        switch state {
        case .poweredOff: "Bluetooth is off."
        case .unauthorized: "Glowfield isn't allowed to use Bluetooth. You can change that in Settings, under Privacy & Security › Bluetooth."
        case .unsupported: "This device doesn't have Bluetooth."
        default: nil
        }
    }
}

extension BluetoothLEScanner: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            guard central === self.central else { return }
            if central.state == .poweredOn {
                status = .listening
                // Duplicates are the point: each repeat is another signal reading.
                central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            } else {
                status = Self.problem(central.state).map { .blocked($0) } ?? .idle
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
            let emitter = Emitter(kind: .bluetoothLE, platformID: peripheral.identifier.uuidString,
                                  name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name,
                                  manufacturerData: advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
                                  serviceUUIDs: services.map(\.uuidString))
            output?.yield(Sighting(emitter, rssi: RSSI.intValue,
                                   txPower: (advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber)?.intValue))
        }
    }
}
