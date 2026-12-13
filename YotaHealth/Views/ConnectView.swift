import SwiftUI
import CoreBluetooth

struct ConnectView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ble: BLEManager
    @EnvironmentObject var service: OBDService
    @EnvironmentObject var store: DataStore

    var body: some View {
        NavigationStack {
            List {
                statusSection
                if model.connectState == .ready {
                    connectedSection
                } else {
                    deviceSection
                    protocolSection
                }
                Section("Before you connect") {
                    Label("Plug the adapter into the 16-pin port under the dash (driver side).", systemImage: "1.circle")
                    Label("Turn the key to ON - engine running is best for live data.", systemImage: "2.circle")
                    Label("Pick the adapter below (look for OBDCheck / Veepeak). Older Toyotas can take 10-30 seconds to answer the first time.", systemImage: "3.circle")
                    Label("Don't use the app while driving - have a passenger operate it.", systemImage: "exclamationmark.shield")
                }
                .font(.footnote)
            }
            .navigationTitle("Connect")
            .onAppear { if ble.bluetoothState == .poweredOn && !ble.isConnected && ble.devices.isEmpty { ble.startScan() } }
        }
    }

    // MARK: Sections

    private var statusSection: some View {
        Section {
            switch model.connectState {
            case .idle:
                Label(bluetoothMessage, systemImage: "antenna.radiowaves.left.and.right")
            case .connecting(let msg):
                HStack(spacing: 12) { ProgressView(); Text(msg) }
            case .ready:
                Label(model.isDemo ? "Connected to the demo truck" : "Connected - \(ble.status)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failed(let msg):
                VStack(alignment: .leading, spacing: 6) {
                    Label("Couldn't connect", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                    Text(msg).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var bluetoothMessage: String {
        switch ble.bluetoothState {
        case .poweredOn: return "Bluetooth is on. Select your adapter."
        case .poweredOff: return "Bluetooth is off - turn it on in Control Center."
        case .unauthorized: return "Bluetooth permission denied - allow it for Yota Health in Settings."
        case .unsupported: return "This device doesn't support Bluetooth LE."
        default: return "Starting Bluetooth..."
        }
    }

    private var deviceSection: some View {
        Section {
            ForEach(ble.devices) { d in
                Button {
                    Task { await model.connect(d) }
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(d.name).font(.headline)
                            Text("Signal \(d.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if d.looksLikeOBD { Image(systemName: "checkmark.seal.fill").foregroundStyle(.orange) }
                    }
                }
                .disabled(isBusy)
            }
            if ble.devices.isEmpty {
                Text(ble.isScanning ? "Searching for adapters..." : "No adapters found yet.")
                    .foregroundStyle(.secondary)
            }
            Button {
                ble.startScan()
            } label: {
                Label(ble.isScanning ? "Scanning..." : "Scan again", systemImage: "arrow.clockwise")
            }
            .disabled(ble.isScanning || isBusy)

            Button {
                Task { await model.startDemo() }
            } label: {
                Label("Try the demo truck (no adapter needed)", systemImage: "play.circle")
            }
            .disabled(isBusy)
        } header: {
            Text("Adapters")
        }
    }

    private var protocolSection: some View {
        Section {
            Picker("Protocol", selection: $model.protocolChoice) {
                ForEach(ProtocolChoice.allCases) { Text($0.rawValue).tag($0) }
            }
        } footer: {
            Text("Leave on Automatic first. 1996-2000 Toyota trucks normally use ISO 9141-2 - if automatic detection fails, choose it manually.")
        }
    }

    private var connectedSection: some View {
        Group {
            Section("Vehicle link") {
                LabeledContent("Protocol", value: service.protocolName.isEmpty ? "-" : service.protocolName)
                LabeledContent("Supported data items", value: "\(service.supported.count)")
                if let v = service.batteryVoltage {
                    LabeledContent("Battery voltage", value: String(format: "%.1f V", v))
                }
                if !service.vin.isEmpty {
                    LabeledContent("VIN", value: service.vin)
                } else {
                    Text("This ECU doesn't report a VIN (normal for 1996-2000 Toyotas).")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let v = store.active {
                    LabeledContent("Active vehicle", value: v.title)
                }
            }
            Section {
                Button(role: .destructive) { model.disconnect() } label: {
                    Label("Disconnect", systemImage: "bolt.slash")
                }
            }
        }
    }

    private var isBusy: Bool {
        if case .connecting = model.connectState { return true }
        return false
    }
}
