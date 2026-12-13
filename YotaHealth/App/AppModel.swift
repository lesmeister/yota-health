import Foundation
import SwiftUI
import Combine

enum ConnectState: Equatable {
    case idle
    case connecting(String)
    case ready
    case failed(String)
}

enum ProtocolChoice: String, CaseIterable, Identifiable {
    case auto = "Automatic"
    case iso9141 = "ISO 9141-2"
    case kwpSlow = "KWP2000 (slow init)"
    case kwpFast = "KWP2000 (fast init)"
    case vpw = "J1850 VPW"

    var id: String { rawValue }

    var code: String {
        switch self {
        case .auto: return "0"
        case .iso9141: return "3"
        case .kwpSlow: return "4"
        case .kwpFast: return "5"
        case .vpw: return "2"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    let ble = BLEManager()
    let service = OBDService()
    let store = DataStore()

    @Published var connectState: ConnectState = .idle
    @Published var isDemo = false

    @Published var unitSystem: UnitSystem {
        didSet { UserDefaults.standard.set(unitSystem.rawValue, forKey: "units") }
    }
    @Published var protocolChoice: ProtocolChoice {
        didSet { UserDefaults.standard.set(protocolChoice.rawValue, forKey: "protocol") }
    }

    private var cancellables = Set<AnyCancellable>()

    init() {
        unitSystem = UnitSystem(rawValue: UserDefaults.standard.string(forKey: "units") ?? "") ?? .imperial
        protocolChoice = ProtocolChoice(rawValue: UserDefaults.standard.string(forKey: "protocol") ?? "") ?? .auto

        ble.$isConnected
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] connected in
                guard let self = self, !connected, !self.isDemo, self.connectState == .ready else { return }
                self.service.stopPolling()
                self.service.isReady = false
                self.connectState = .failed("The adapter disconnected. Check that it's still plugged in, then reconnect.")
            }
            .store(in: &cancellables)
    }

    var isReady: Bool { connectState == .ready }

    func connect(_ device: DiscoveredDevice) async {
        service.reset()
        isDemo = false
        connectState = .connecting("Connecting to \(device.name)...")
        do {
            try await ble.connect(to: device)
            service.transport = ble
            try await finishConnecting()
        } catch {
            connectState = .failed(error.localizedDescription)
            ble.disconnect()
        }
    }

    func startDemo() async {
        service.reset()
        ble.disconnect()
        isDemo = true
        connectState = .connecting("Starting demo truck...")
        service.transport = SimulatedTransport()
        do {
            try await finishConnecting()
        } catch {
            connectState = .failed(error.localizedDescription)
        }
    }

    private func finishConnecting() async throws {
        connectState = .connecting("Talking to the vehicle (older Toyotas can take 10-30 seconds)...")
        try await service.initialize(protocolCode: protocolChoice.code)
        connectState = .connecting("Reading supported data...")
        await service.loadSupportedPIDs()
        if let v = await service.readVIN() { service.vin = v }
        if let volt = await service.readVoltage() { service.batteryVoltage = volt }
        connectState = .ready
    }

    func disconnect() {
        service.reset()
        service.transport?.disconnect()
        service.transport = nil
        ble.disconnect()
        isDemo = false
        connectState = .idle
    }
}
