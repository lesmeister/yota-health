import Foundation

/// A pretend adapter + truck so you can try every screen without being at the vehicle.
/// It answers real ELM327 commands with real-looking OBD-II replies, so the same parsing code is exercised.
@MainActor
final class SimulatedTransport: OBDTransport {
    private(set) var isConnected = true
    private let t0 = Date()
    private var cleared = false

    private let supportedPIDs: [UInt8] = [0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x11, 0x14, 0x15, 0x1C]

    func disconnect() { isConnected = false }

    func send(_ command: String, timeout: TimeInterval) async throws -> String {
        try await Task.sleep(nanoseconds: 70_000_000)
        guard isConnected else { throw OBDError.notConnected }
        let cmd = command.uppercased().replacingOccurrences(of: " ", with: "")
        let t = Date().timeIntervalSince(t0)

        switch cmd {
        case "ATZ": return "\r\rELM327 v1.5 (demo)\r\r"
        case "ATDP": return "ISO 9141-2\r\r"
        case "ATDPN": return "A3\r\r"
        case "ATRV": return String(format: "%.1fV\r\r", 13.9 + 0.1 * sin(t))
        case "04":
            cleared = true
            return "44\r\r"
        case "03":
            return cleared ? "43 00 00 00 00 00 00\r\r" : "43 01 71 04 20 00 00\r\r"
        case "07":
            return cleared ? "47 00 00 00 00 00 00\r\r" : "47 03 00 00 00 00 00\r\r"
        case "0A":
            return "NO DATA\r\r"
        case "0101":
            return cleared ? "41 01 00 07 65 04\r\r" : "41 01 82 07 65 04\r\r"
        case "0202":
            return cleared ? "NO DATA\r\r" : "42 02 00 01 71\r\r"
        case "0902":
            return "49 02 01 00 00 00 4A\r\r49 02 02 54 34 44 45\r\r49 02 03 4D 4F 30 30\r\r49 02 04 30 30 30 30\r\r49 02 05 30 30 30 30\r\r"
        default: break
        }

        // Supported-PID bitmasks
        if cmd.count == 4, cmd.hasPrefix("01"), let pid = UInt8(cmd.dropFirst(2), radix: 16), pid % 0x20 == 0 {
            var mask: UInt32 = 0
            for p in supportedPIDs where p > pid && p <= pid + 0x20 {
                mask |= UInt32(1) << UInt32(32 - Int(p - pid))
            }
            return "41 \(String(format: "%02X", Int(pid))) " + hex([UInt8((mask >> 24) & 0xFF), UInt8((mask >> 16) & 0xFF), UInt8((mask >> 8) & 0xFF), UInt8(mask & 0xFF)]) + "\r\r"
        }

        // Mode 01 / Mode 02 data
        if cmd.count == 4, cmd.hasPrefix("01"), let pid = UInt8(cmd.dropFirst(2), radix: 16) {
            guard let bytes = value(for: pid, t: t) else { return "NO DATA\r\r" }
            return "41 \(String(format: "%02X", Int(pid))) " + hex(bytes) + "\r\r"
        }
        if cmd.count == 6, cmd.hasPrefix("02"), let pid = UInt8(cmd.dropFirst(2).prefix(2), radix: 16) {
            if cleared { return "NO DATA\r\r" }
            guard let bytes = value(for: pid, t: 5) else { return "NO DATA\r\r" }
            return "42 \(String(format: "%02X", Int(pid))) 00 " + hex(bytes) + "\r\r"
        }
        return "OK\r\r"
    }

    private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", Int($0)) }.joined(separator: " ") }

    /// Simulated idling, slightly lean (+11% LTFT) 3.4L truck.
    private func value(for pid: UInt8, t: Double) -> [UInt8]? {
        func clamp(_ v: Double) -> UInt8 { UInt8(max(0, min(255, v.rounded()))) }
        switch pid {
        case 0x04: return [clamp((24 + 3 * sin(t * 0.7)) * 255 / 100)]
        case 0x05: return [clamp(90 + 40)]
        case 0x06: return [clamp((4 * sin(t * 1.9) + 100) * 128 / 100)]
        case 0x07: return [clamp((11 + 100) * 128 / 100)]
        case 0x0B: return [clamp(33 + 2 * sin(t))]
        case 0x0C:
            let rpm = 760 + 22 * sin(t * 1.3) + 9 * sin(t * 4.1)
            let raw = Int(rpm * 4)
            return [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)]
        case 0x0D: return [0]
        case 0x0E: return [clamp((11 + 64) * 2)]
        case 0x0F: return [clamp(38 + 40)]
        case 0x11: return [clamp(14 * 255 / 100)]
        case 0x14: return [clamp((0.45 + 0.38 * sin(t * 5.3)) * 200), 0xFF]
        case 0x15: return [clamp((0.68 + 0.04 * sin(t * 0.9)) * 200), 0xFF]
        case 0x1C: return [0x01]
        default: return nil
        }
    }
}
