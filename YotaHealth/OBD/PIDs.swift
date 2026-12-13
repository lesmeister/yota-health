import Foundation

enum UnitSystem: String, CaseIterable, Identifiable {
    case imperial = "Imperial"
    case metric = "Metric"
    var id: String { rawValue }
}

/// One OBD-II Mode 01 parameter and how to decode it.
struct PIDDef: Identifiable {
    let id: UInt8
    let name: String
    let short: String
    let unit: String       // SI-ish base unit
    let bytes: Int         // bytes of data expected
    let min: Double
    let max: Double
    let decode: ([UInt8]) -> Double
}

enum PIDCatalog {
    static let all: [PIDDef] = [
        PIDDef(id: 0x04, name: "Calculated Engine Load", short: "Load", unit: "%", bytes: 1, min: 0, max: 100) { Double($0[0]) * 100 / 255 },
        PIDDef(id: 0x05, name: "Coolant Temperature", short: "Coolant", unit: "°C", bytes: 1, min: -40, max: 130) { Double($0[0]) - 40 },
        PIDDef(id: 0x06, name: "Short Term Fuel Trim (Bank 1)", short: "STFT B1", unit: "%", bytes: 1, min: -25, max: 25) { Double($0[0]) * 100 / 128 - 100 },
        PIDDef(id: 0x07, name: "Long Term Fuel Trim (Bank 1)", short: "LTFT B1", unit: "%", bytes: 1, min: -25, max: 25) { Double($0[0]) * 100 / 128 - 100 },
        PIDDef(id: 0x08, name: "Short Term Fuel Trim (Bank 2)", short: "STFT B2", unit: "%", bytes: 1, min: -25, max: 25) { Double($0[0]) * 100 / 128 - 100 },
        PIDDef(id: 0x09, name: "Long Term Fuel Trim (Bank 2)", short: "LTFT B2", unit: "%", bytes: 1, min: -25, max: 25) { Double($0[0]) * 100 / 128 - 100 },
        PIDDef(id: 0x0A, name: "Fuel Pressure (gauge)", short: "Fuel PSI", unit: "kPa", bytes: 1, min: 0, max: 765) { Double($0[0]) * 3 },
        PIDDef(id: 0x0B, name: "Intake Manifold Pressure", short: "MAP", unit: "kPa", bytes: 1, min: 0, max: 105) { Double($0[0]) },
        PIDDef(id: 0x0C, name: "Engine RPM", short: "RPM", unit: "rpm", bytes: 2, min: 0, max: 7000) { (Double($0[0]) * 256 + Double($0[1])) / 4 },
        PIDDef(id: 0x0D, name: "Vehicle Speed", short: "Speed", unit: "km/h", bytes: 1, min: 0, max: 200) { Double($0[0]) },
        PIDDef(id: 0x0E, name: "Ignition Timing Advance", short: "Timing", unit: "°", bytes: 1, min: -20, max: 60) { Double($0[0]) / 2 - 64 },
        PIDDef(id: 0x0F, name: "Intake Air Temperature", short: "IAT", unit: "°C", bytes: 1, min: -40, max: 100) { Double($0[0]) - 40 },
        PIDDef(id: 0x10, name: "Mass Air Flow", short: "MAF", unit: "g/s", bytes: 2, min: 0, max: 50) { (Double($0[0]) * 256 + Double($0[1])) / 100 },
        PIDDef(id: 0x11, name: "Throttle Position", short: "Throttle", unit: "%", bytes: 1, min: 0, max: 100) { Double($0[0]) * 100 / 255 },
        PIDDef(id: 0x14, name: "O2 Sensor B1S1 (upstream)", short: "O2 B1S1", unit: "V", bytes: 1, min: 0, max: 1.0) { Double($0[0]) / 200 },
        PIDDef(id: 0x15, name: "O2 Sensor B1S2 (downstream)", short: "O2 B1S2", unit: "V", bytes: 1, min: 0, max: 1.0) { Double($0[0]) / 200 },
        PIDDef(id: 0x18, name: "O2 Sensor B2S1 (upstream)", short: "O2 B2S1", unit: "V", bytes: 1, min: 0, max: 1.0) { Double($0[0]) / 200 },
        PIDDef(id: 0x19, name: "O2 Sensor B2S2 (downstream)", short: "O2 B2S2", unit: "V", bytes: 1, min: 0, max: 1.0) { Double($0[0]) / 200 },
        PIDDef(id: 0x1F, name: "Run Time Since Start", short: "Run time", unit: "s", bytes: 2, min: 0, max: 3600) { Double($0[0]) * 256 + Double($0[1]) },
        PIDDef(id: 0x21, name: "Distance With MIL On", short: "MIL km", unit: "km", bytes: 2, min: 0, max: 1000) { Double($0[0]) * 256 + Double($0[1]) },
        PIDDef(id: 0x2F, name: "Fuel Level", short: "Fuel", unit: "%", bytes: 1, min: 0, max: 100) { Double($0[0]) * 100 / 255 },
        PIDDef(id: 0x33, name: "Barometric Pressure", short: "Baro", unit: "kPa", bytes: 1, min: 60, max: 105) { Double($0[0]) },
        PIDDef(id: 0x42, name: "Control Module Voltage", short: "ECU volts", unit: "V", bytes: 2, min: 8, max: 16) { (Double($0[0]) * 256 + Double($0[1])) / 1000 },
        PIDDef(id: 0x43, name: "Absolute Load Value", short: "Abs load", unit: "%", bytes: 2, min: 0, max: 100) { (Double($0[0]) * 256 + Double($0[1])) * 100 / 255 },
        PIDDef(id: 0x46, name: "Ambient Air Temperature", short: "Ambient", unit: "°C", bytes: 1, min: -40, max: 50) { Double($0[0]) - 40 },
        PIDDef(id: 0x5C, name: "Engine Oil Temperature", short: "Oil temp", unit: "°C", bytes: 1, min: -40, max: 150) { Double($0[0]) - 40 }
    ]

    static let byID: [UInt8: PIDDef] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    static let defaultLive: [UInt8] = [0x0C, 0x0D, 0x05, 0x04, 0x11, 0x06, 0x07, 0x14, 0x10, 0x0B, 0x0F, 0x0E]
}

enum Units {
    static func convert(_ v: Double, unit: String, system: UnitSystem) -> (value: Double, unit: String) {
        guard system == .imperial else { return (v, unit) }
        switch unit {
        case "°C": return (v * 9 / 5 + 32, "°F")
        case "km/h": return (v * 0.621371, "mph")
        case "km": return (v * 0.621371, "mi")
        case "kPa": return (v * 0.145038, "psi")
        default: return (v, unit)
        }
    }

    static func numberText(_ v: Double, unit: String) -> String {
        if unit == "V" { return String(format: "%.2f", v) }
        if abs(v) >= 100 { return String(format: "%.0f", v) }
        return String(format: "%.1f", v)
    }

    /// "1,234" and "rpm", already converted for the chosen unit system.
    static func text(_ v: Double, unit: String, system: UnitSystem) -> (number: String, unit: String) {
        let c = convert(v, unit: unit, system: system)
        return (numberText(c.value, unit: c.unit), c.unit)
    }

    static func string(_ v: Double, unit: String, system: UnitSystem) -> String {
        let t = text(v, unit: unit, system: system)
        return "\(t.number) \(t.unit)"
    }
}
