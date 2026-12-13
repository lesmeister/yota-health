import Foundation
import SwiftUI

/// Saves vehicles, service history and code-scan history as JSON in the app's Documents folder.
@MainActor
final class DataStore: ObservableObject {
    @Published var vehicles: [VehicleProfile] { didSet { save() } }
    @Published var records: [ServiceRecord] { didSet { save() } }
    @Published var scans: [ScanLogEntry] { didSet { save() } }
    @Published var activeID: UUID? { didSet { save() } }

    private struct Payload: Codable {
        var vehicles: [VehicleProfile]
        var records: [ServiceRecord]
        var scans: [ScanLogEntry]
        var activeID: UUID?
    }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("truckdoc.json")
    }

    init() {
        if let data = try? Data(contentsOf: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("truckdoc.json")),
           let p = try? JSONDecoder().decode(Payload.self, from: data) {
            vehicles = p.vehicles
            records = p.records
            scans = p.scans
            activeID = p.activeID ?? p.vehicles.first?.id
        } else {
            // Defaults - pick the right engine for each truck in the Garage tab.
            let tacoma = VehicleProfile(nickname: "Tacoma", year: 1996, model: "Tacoma", engine: .rz27, odometer: 0)
            let runner = VehicleProfile(nickname: "4Runner", year: 2000, model: "4Runner", engine: .vz34, odometer: 0)
            vehicles = [tacoma, runner]
            records = []
            scans = []
            activeID = tacoma.id
        }
    }

    var active: VehicleProfile? {
        vehicles.first { $0.id == activeID } ?? vehicles.first
    }

    var activeIndex: Int? {
        vehicles.firstIndex { $0.id == activeID } ?? (vehicles.isEmpty ? nil : 0)
    }

    private func save() {
        let payload = Payload(vehicles: vehicles, records: records, scans: scans, activeID: activeID)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
