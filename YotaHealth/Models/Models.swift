import Foundation

// MARK: - Severity

enum Severity: Int, Codable, Comparable, CaseIterable {
    case info = 0
    case minor = 1
    case moderate = 2
    case severe = 3

    static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }

    var label: String {
        switch self {
        case .info: return "Info"
        case .minor: return "Minor"
        case .moderate: return "Moderate"
        case .severe: return "Severe"
        }
    }

    /// Points deducted from the 0-100 health score.
    var penalty: Int {
        switch self {
        case .info: return 0
        case .minor: return 5
        case .moderate: return 12
        case .severe: return 25
        }
    }
}

// MARK: - Vehicles

enum EngineType: String, Codable, CaseIterable, Identifiable {
    case rz24 = "2.4L 2RZ-FE (I4)"
    case rz27 = "2.7L 3RZ-FE (I4)"
    case vz34 = "3.4L 5VZ-FE (V6)"

    var id: String { rawValue }

    var displacement: Double {
        switch self {
        case .rz24: return 2.4
        case .rz27: return 2.7
        case .vz34: return 3.4
        }
    }

    var isV6: Bool { self == .vz34 }
    var hasTimingBelt: Bool { self == .vz34 }   // 2RZ/3RZ use a timing chain
}

struct VehicleProfile: Identifiable, Codable, Hashable {
    var id = UUID()
    var nickname: String
    var year: Int
    var model: String
    var engine: EngineType
    var odometer: Int
    var vin: String = ""

    var title: String { "\(year) Toyota \(model)" }
}

struct ServiceRecord: Identifiable, Codable, Hashable {
    var id = UUID()
    var vehicleID: UUID
    var itemID: String
    var date: Date
    var odometer: Int
    var notes: String = ""
}

struct ScanLogEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var vehicleID: UUID
    var date = Date()
    var stored: [String]
    var pending: [String]
}
