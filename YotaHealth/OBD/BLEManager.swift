import Foundation
import CoreBluetooth

struct DiscoveredDevice: Identifiable, Equatable {
    let id: UUID
    let name: String
    var rssi: Int
    let peripheral: CBPeripheral

    static func == (lhs: DiscoveredDevice, rhs: DiscoveredDevice) -> Bool { lhs.id == rhs.id }

    var looksLikeOBD: Bool {
        let n = name.uppercased()
        return ["OBD", "VEEPEAK", "ELM", "VLINK", "V-LINK"].contains { n.contains($0) }
    }
}

/// Talks to a BLE ELM327-style adapter (Veepeak OBDCheck BLE and similar).
/// The Veepeak BLE adapters expose a serial-style service (commonly FFF0 with FFF1 notify / FFF2 write);
/// this class discovers whichever notify + write characteristics the adapter offers.
@MainActor
final class BLEManager: NSObject, ObservableObject, OBDTransport, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var bluetoothState: CBManagerState = .unknown
    @Published var devices: [DiscoveredDevice] = []
    @Published var isScanning = false
    @Published var status = "Not connected"
    @Published private(set) var isConnected = false

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var servicesPending = 0
    private var rxBuffer = ""

    private var pending: CheckedContinuation<String, Error>?
    private var pendingID = 0
    private var connectCont: CheckedContinuation<Void, Error>?
    private var connectID = 0

    private let skipServices: Set<CBUUID> = [CBUUID(string: "1800"), CBUUID(string: "1801"), CBUUID(string: "180A"), CBUUID(string: "180F")]
    private let fff1 = CBUUID(string: "FFF1"), fff2 = CBUUID(string: "FFF2"), ffe1 = CBUUID(string: "FFE1")

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Scanning / connecting

    func startScan() {
        guard bluetoothState == .poweredOn else { return }
        devices.removeAll()
        isScanning = true
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            self?.stopScan()
        }
    }

    func stopScan() {
        if isScanning { central.stopScan() }
        isScanning = false
    }

    func connect(to device: DiscoveredDevice) async throws {
        guard bluetoothState == .poweredOn else { throw OBDError.adapter("Bluetooth is off or not allowed for this app.") }
        stopScan()
        resetLink()
        connectID += 1
        let myID = connectID
        status = "Connecting to \(device.name)..."
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connectCont = cont
            let p = device.peripheral
            p.delegate = self
            peripheral = p
            central.connect(p, options: nil)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self = self, self.connectID == myID, let c = self.connectCont else { return }
                self.connectCont = nil
                self.central.cancelPeripheralConnection(p)
                c.resume(throwing: OBDError.adapter("Connection timed out. Make sure the adapter is plugged in and the key is on."))
            }
        }
    }

    func disconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        failPending(OBDError.notConnected)
        resetLink()
        status = "Not connected"
    }

    private func resetLink() {
        isConnected = false
        writeChar = nil
        notifyChar = nil
        servicesPending = 0
        rxBuffer = ""
        peripheral = nil
    }

    private func failPending(_ error: Error) {
        if let c = pending { pending = nil; c.resume(throwing: error) }
        if let c = connectCont { connectCont = nil; c.resume(throwing: error) }
    }

    // MARK: OBDTransport

    func send(_ command: String, timeout: TimeInterval = 4) async throws -> String {
        guard isConnected, let p = peripheral, let w = writeChar else { throw OBDError.notConnected }
        rxBuffer = ""
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            pendingID += 1
            let id = pendingID
            pending = cont

            let data = Data((command + "\r").utf8)
            let type: CBCharacteristicWriteType = w.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            let chunk = max(20, p.maximumWriteValueLength(for: type))
            var offset = 0
            while offset < data.count {
                let end = min(offset + chunk, data.count)
                p.writeValue(data.subdata(in: offset..<end), for: w, type: type)
                offset = end
            }

            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self = self, self.pendingID == id, let c = self.pending else { return }
                self.pending = nil
                c.resume(throwing: OBDError.timeout(command))
            }
        }
    }

    private func receive(_ data: Data) {
        guard let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else { return }
        rxBuffer += s
        if rxBuffer.contains(">") {
            let full = rxBuffer.replacingOccurrences(of: ">", with: "")
            rxBuffer = ""
            if let c = pending {
                pending = nil
                c.resume(returning: full)
            }
        }
    }

    // MARK: Characteristic selection

    private func chooseCharacteristics() {
        guard servicesPending == 0, let p = peripheral else { return }
        var chars: [CBCharacteristic] = []
        for s in p.services ?? [] where !skipServices.contains(s.uuid) {
            chars.append(contentsOf: s.characteristics ?? [])
        }
        func canNotify(_ c: CBCharacteristic) -> Bool { c.properties.contains(.notify) || c.properties.contains(.indicate) }
        func canWrite(_ c: CBCharacteristic) -> Bool { c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse) }

        let notify = chars.first { $0.uuid == fff1 && canNotify($0) }
            ?? chars.first { $0.uuid == ffe1 && canNotify($0) }
            ?? chars.first { canNotify($0) }
        let write = chars.first { $0.uuid == fff2 && canWrite($0) }
            ?? chars.first { $0.uuid == ffe1 && canWrite($0) }
            ?? chars.first { canWrite($0) }

        guard let n = notify, let w = write else {
            let err = OBDError.adapter("Connected, but this device doesn't expose a serial (notify + write) characteristic.")
            failPending(err)
            if let p = peripheral { central.cancelPeripheralConnection(p) }
            return
        }
        notifyChar = n
        writeChar = w
        p.setNotifyValue(true, for: n)
    }

    private func markReady() {
        isConnected = true
        status = "Connected to \(peripheral?.name ?? "adapter")"
        if let c = connectCont { connectCont = nil; c.resume() }
    }

    // MARK: CBCentralManagerDelegate

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            self.bluetoothState = central.state
            if central.state == .poweredOn && self.devices.isEmpty && !self.isConnected { self.startScan() }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let rssi = RSSI.intValue
        MainActor.assumeIsolated {
            guard !name.isEmpty, rssi != 127 else { return }
            let d = DiscoveredDevice(id: peripheral.identifier, name: name, rssi: rssi, peripheral: peripheral)
            if let i = self.devices.firstIndex(where: { $0.id == d.id }) {
                self.devices[i].rssi = rssi
            } else {
                self.devices.append(d)
                self.devices.sort { ($0.looksLikeOBD ? 0 : 1, -$0.rssi) < ($1.looksLikeOBD ? 0 : 1, -$1.rssi) }
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            self.status = "Discovering services..."
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            self.failPending(OBDError.adapter("Could not connect: \(error?.localizedDescription ?? "unknown error")"))
            self.resetLink()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            self.failPending(OBDError.notConnected)
            self.resetLink()
            self.status = "Disconnected"
        }
    }

    // MARK: CBPeripheralDelegate

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            let services = (peripheral.services ?? []).filter { !self.skipServices.contains($0.uuid) }
            self.servicesPending = services.count
            if services.isEmpty { self.chooseCharacteristics() }
            for s in services { peripheral.discoverCharacteristics(nil, for: s) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            self.servicesPending = max(0, self.servicesPending - 1)
            self.chooseCharacteristics()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let notifying = characteristic.isNotifying
        MainActor.assumeIsolated {
            if let error = error {
                self.failPending(OBDError.adapter("Could not subscribe to adapter data: \(error.localizedDescription)"))
            } else if notifying {
                self.markReady()
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        MainActor.assumeIsolated { self.receive(data) }
    }
}
