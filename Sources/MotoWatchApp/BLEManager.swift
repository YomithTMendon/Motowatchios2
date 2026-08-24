import Foundation
import CoreBluetooth

/// Drives the connection to the watch and exposes manual step buttons for
/// the handshake rather than trying to fully automate it — several parts
/// of the real sequence (exact OOBE steps, when iOS's own pairing prompt
/// fires) were never confirmed against real hardware, so stepping through
/// by hand while watching the log is safer than a rigid auto-sequence that
/// might fire things in the wrong order.
final class BLEManager: NSObject, ObservableObject {

    @Published var log: [String] = []
    @Published var discovered: [CBPeripheral] = []
    @Published var connectedPeripheral: CBPeripheral?
    @Published var candidateCharacteristics: [CBCharacteristic] = []
    @Published var isScanning = false

    private var central: CBCentralManager!
    /// Index into candidateCharacteristics used as the "control" channel
    /// for the handshake (the 0x001c-equivalent from the capture). Change
    /// this in the UI if the first guess turns out to be wrong — discovery
    /// order isn't guaranteed to match the original ATT handle order.
    @Published var handshakeCharIndex: Int = 0

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func addLog(_ s: String) {
        let ts = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        DispatchQueue.main.async { self.log.append("[\(ts)] \(s)") }
    }

    func startScan() {
        guard central.state == .poweredOn else {
            addLog("Central not powered on yet (state=\(central.state.rawValue)); waiting.")
            return
        }
        discovered.removeAll()
        addLog("Scanning for all peripherals (no service filter — we don't have a confirmed advertised service UUID)...")
        isScanning = true
        // No known advertised name/service to filter on yet — see README.
        // Watch the RSSI + name column in the UI and pick the watch manually.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
    }

    func connect(_ peripheral: CBPeripheral) {
        stopScan()
        addLog("Connecting to \(peripheral.name ?? peripheral.identifier.uuidString)...")
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    // MARK: - Manual handshake steps

    func sendDeviceIdRequest() {
        send(MotoProtocol.deviceIdRequest(), label: "device ID request (0x10,0x03)")
    }

    func sendKeyExchange() {
        let random = MotoProtocol.randomBytes32()
        addLog("Generated random32: \(hex(random))")
        send(MotoProtocol.keyExchange(myRandom32: random), label: "key exchange (0x10,0x04)")
    }

    func sendEmptyRequest(type1: UInt8, type2: UInt8) {
        send(MotoProtocol.emptyRequest(type1: type1, type2: type2),
             label: String(format: "empty request (0x%02x,0x%02x)", type1, type2))
    }

    /// Escape hatch: paste raw hex for the *inner* AA-frame payload bytes
    /// (i.e. what MotoProtocol.frame(payload:) expects — seq+type1+type2+body,
    /// NOT including the AA/len/checksum wrapper) to try any message from
    /// the reference transcript without writing new Swift for each one.
    func sendRawInnerHex(_ hexString: String) {
        guard let bytes = bytesFromHex(hexString) else {
            addLog("⚠️ couldn't parse hex: \(hexString)")
            return
        }
        send(MotoProtocol.frame(payload: bytes), label: "raw (\(hexString))")
    }

    private func send(_ data: Data, label: String) {
        guard let p = connectedPeripheral,
              candidateCharacteristics.indices.contains(handshakeCharIndex) else {
            addLog("⚠️ not connected or no handshake characteristic selected")
            return
        }
        let char = candidateCharacteristics[handshakeCharIndex]
        addLog("→ sending \(label): \(hex([UInt8](data)))")
        p.writeValue(data, for: char, type: .withResponse)
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }

    private func bytesFromHex(_ s: String) -> [UInt8]? {
        let clean = s.replacingOccurrences(of: " ", with: "")
        guard clean.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        return bytes
    }

    /// A UUID matching the Bluetooth SIG base UUID pattern is a standard,
    /// well-known characteristic (Service Changed, Battery Level, etc).
    /// Anything else is custom to this device — those are our candidates.
    private func isStandardUUID(_ uuid: CBUUID) -> Bool {
        uuid.uuidString.count <= 4 || uuid.uuidString.uppercased().hasSuffix("-0000-1000-8000-00805F9B34FB")
    }
}

// MARK: - CBCentralManagerDelegate

extension BLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        addLog("Central state: \(central.state.rawValue)")
        if central.state == .poweredOn {
            startScan()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                         advertisementData: [String: Any], rssi RSSI: NSNumber) {
        if !discovered.contains(where: { $0.identifier == peripheral.identifier }) {
            DispatchQueue.main.async { self.discovered.append(peripheral) }
            let name = peripheral.name ?? "(no name)"
            addLog("Found: \(name)  rssi=\(RSSI)  id=\(peripheral.identifier.uuidString)  adv=\(advertisementData)")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        addLog("Connected. Discovering services...")
        connectedPeripheral = peripheral
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        addLog("⚠️ Failed to connect: \(error?.localizedDescription ?? "unknown")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        addLog("Disconnected: \(error?.localizedDescription ?? "clean")")
        connectedPeripheral = nil
        candidateCharacteristics.removeAll()
    }
}

// MARK: - CBPeripheralDelegate

extension BLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        addLog("Discovered \(services.count) service(s).")
        for service in services {
            addLog("  service \(service.uuid.uuidString)")
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for c in chars {
            var props: [String] = []
            if c.properties.contains(.read) { props.append("read") }
            if c.properties.contains(.write) { props.append("write") }
            if c.properties.contains(.writeWithoutResponse) { props.append("writeNR") }
            if c.properties.contains(.notify) { props.append("notify") }
            addLog("    char \(c.uuid.uuidString)  [\(props.joined(separator: ","))]")

            let isCustom = !isStandardUUID(c.uuid)
            let canWrite = c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse)
            let canNotify = c.properties.contains(.notify)
            if isCustom && canWrite && canNotify {
                DispatchQueue.main.async { self.candidateCharacteristics.append(c) }
                addLog("    ^ candidate handshake characteristic (custom UUID, write+notify)")
                peripheral.setNotifyValue(true, for: c)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let rawHex = data.map { String(format: "%02x", $0) }.joined(separator: " ")
        if let parsed = MotoProtocol.parse(data) {
            let innerHex = parsed.inner.map { String(format: "%02x", $0) }.joined(separator: " ")
            addLog(String(format: "← from %@: type=0x%02x,0x%02x checksumOK=%@ inner=[%@] raw=[%@]",
                           characteristic.uuid.uuidString, parsed.type1, parsed.type2,
                           "\(parsed.checksumOK)", innerHex, rawHex))
        } else {
            addLog("← from \(characteristic.uuid.uuidString): unparsed raw=[\(rawHex)]")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            addLog("⚠️ write failed: \(error.localizedDescription)")
        } else {
            addLog("write acknowledged (BLE-level ATT response, not app-level yet)")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        addLog("Notify \(characteristic.isNotifying ? "enabled" : "disabled") for \(characteristic.uuid.uuidString)")
    }
}
