import Foundation

enum OBDError: LocalizedError {
    case notConnected
    case timeout(String)
    case adapter(String)

    var errorDescription: String? {
        switch self {
        case .notConnected: return "Not connected to an OBD adapter."
        case .timeout(let cmd): return "The adapter did not answer \(cmd) in time."
        case .adapter(let msg): return msg
        }
    }
}

/// Anything that can send an ELM327 command and return the raw text reply
/// (the real Bluetooth adapter, or the built-in demo simulator).
@MainActor
protocol OBDTransport: AnyObject {
    var isConnected: Bool { get }
    func send(_ command: String, timeout: TimeInterval) async throws -> String
    func disconnect()
}

/// Turns raw ELM327 text into bytes and trouble codes.
enum ELMParser {
    static func lines(_ raw: String) -> [String] {
        raw.replacingOccurrences(of: "\n", with: "\r")
            .split(separator: "\r", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
            .filter { !$0.isEmpty }
    }

    /// Every line of the reply that is made only of hex bytes, as byte arrays.
    /// Noise such as "SEARCHING...", "BUS INIT: OK" and "NO DATA" is dropped.
    static func payloadLines(_ raw: String) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for original in lines(raw) {
            var line = original
            // CAN multi-frame lines look like "0: 49 02 01 ..."
            if line.count > 2, line[line.index(after: line.startIndex)] == ":" {
                line = String(line.dropFirst(2))
            }
            line = line.replacingOccurrences(of: " ", with: "")
            guard !line.isEmpty, line.count % 2 == 0, line.allSatisfy({ $0.isHexDigit }) else { continue }
            var bytes: [UInt8] = []
            var idx = line.startIndex
            while idx < line.endIndex {
                let next = line.index(idx, offsetBy: 2)
                if let b = UInt8(line[idx..<next], radix: 16) { bytes.append(b) }
                idx = next
            }
            out.append(bytes)
        }
        return out
    }

    /// Data bytes of a service reply, e.g. mode 0x41, pid 0x0C -> the bytes after "41 0C".
    static func response(_ raw: String, mode: UInt8, pid: UInt8?) -> [UInt8]? {
        for line in payloadLines(raw) {
            guard line.first == mode else { continue }
            if let pid = pid {
                if line.count >= 2 && line[1] == pid { return Array(line.dropFirst(2)) }
            } else {
                return Array(line.dropFirst())
            }
        }
        return nil
    }

    static func hasNoData(_ raw: String) -> Bool {
        raw.uppercased().contains("NO DATA")
    }

    static func adapterError(_ raw: String) -> String? {
        let u = raw.uppercased()
        for key in ["UNABLE TO CONNECT", "CAN ERROR", "BUS ERROR", "BUS BUSY", "FB ERROR", "DATA ERROR", "BUFFER FULL"] {
            if u.contains(key) { return key.capitalized }
        }
        return nil
    }

    /// SAE J2012 two-byte trouble code -> "P0171".
    static func decodeDTC(_ a: UInt8, _ b: UInt8) -> String? {
        if a == 0 && b == 0 { return nil }
        let letters = ["P", "C", "B", "U"]
        let letter = letters[Int(a >> 6)]
        let d1 = Int((a >> 4) & 0x03)
        let d2 = Int(a & 0x0F)
        return letter + String(d1) + String(format: "%X%02X", d2, Int(b))
    }
}
