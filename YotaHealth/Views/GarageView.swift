import SwiftUI

struct GarageView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: DataStore

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Vehicle", selection: Binding(get: { store.activeID ?? UUID() }, set: { store.activeID = $0 })) {
                        ForEach(store.vehicles) { Text($0.nickname).tag($0.id) }
                    }
                    .pickerStyle(.segmented)
                }

                if let idx = store.activeIndex {
                    vehicleSection(idx)
                    maintenanceSection
                    knownIssuesSection
                    historySection
                }

                Section("Settings") {
                    Picker("Units", selection: $model.unitSystem) {
                        ForEach(UnitSystem.allCases) { Text($0.rawValue).tag($0) }
                    }
                }

                Section("About") {
                    Text("Yota Health reads generic OBD-II data. 1996-2000 Toyotas expose far less than modern cars, and Toyota-specific data (ABS, airbag, 4WD, injector-level data) is not available through a generic adapter. Guidance is general information, not a substitute for a Toyota factory manual or a qualified mechanic.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Garage")
        }
    }

    private func vehicleSection(_ idx: Int) -> some View {
        Section("Vehicle") {
            TextField("Nickname", text: $store.vehicles[idx].nickname)
            Picker("Engine", selection: $store.vehicles[idx].engine) {
                ForEach(EngineType.allCases) { Text($0.rawValue).tag($0) }
            }
            HStack {
                Text("Odometer (mi)")
                Spacer()
                TextField("0", value: $store.vehicles[idx].odometer, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
            }
            if store.vehicles[idx].odometer == 0 {
                Text("Enter the current odometer so maintenance reminders work. These trucks don't report mileage over OBD.")
                    .font(.footnote).foregroundStyle(.orange)
            }
            Text("Not sure which engine? Check the underhood emissions sticker or the 4th/5th VIN characters.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var maintenanceSection: some View {
        let v = store.active
        let statuses = v.map { MaintenanceCatalog.statuses(for: $0, records: store.records) } ?? []
        return Section {
            ForEach(statuses) { s in
                MaintenanceRow(status: s) { markDone(s.item) }
            }
        } header: {
            Text("Maintenance")
        } footer: {
            Text("Tap \"Done\" after a service to log it at the current odometer and today's date. Update the odometer first.")
        }
    }

    private var knownIssuesSection: some View {
        let issues = store.active.map { KnownIssues.items(for: $0) } ?? []
        return Section("Known age-related issues") {
            ForEach(issues) { issue in
                DisclosureGroup(issue.title) {
                    Text(issue.detail).font(.footnote)
                }
            }
        }
    }

    private var historySection: some View {
        let recent = store.scans
            .filter { $0.vehicleID == store.activeID }
            .sorted { $0.date > $1.date }
            .prefix(10)
        return Section("Recent code scans") {
            if recent.isEmpty {
                Text("No scans yet.").foregroundStyle(.secondary)
            }
            ForEach(Array(recent)) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.date.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
                    Text(s.stored.isEmpty && s.pending.isEmpty ? "No codes" :
                            (s.stored + s.pending.map { $0 + " (pending)" }).joined(separator: ", "))
                        .font(.subheadline.monospaced())
                }
            }
        }
    }

    private func markDone(_ item: MaintenanceItem) {
        guard let v = store.active else { return }
        store.records.append(ServiceRecord(vehicleID: v.id, itemID: item.id, date: Date(), odometer: v.odometer))
    }
}

struct MaintenanceRow: View {
    let status: MaintenanceStatus
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(status.item.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(label).font(.caption.bold()).foregroundStyle(color)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary)
            Text(status.item.note).font(.caption2).foregroundStyle(.secondary)
            Button("Done", action: onDone).buttonStyle(.bordered).controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private var label: String {
        switch status.state {
        case .overdue: return "OVERDUE"
        case .soon: return "DUE SOON"
        case .ok: return "OK"
        case .unknown: return "NO RECORD"
        }
    }

    private var color: Color {
        switch status.state {
        case .overdue: return .red
        case .soon: return .orange
        case .ok: return .green
        case .unknown: return .gray
        }
    }

    private var detail: String {
        guard let last = status.last else {
            var parts: [String] = []
            if let m = status.item.miles { parts.append("every \(m.formatted()) mi") }
            if let mo = status.item.months { parts.append("every \(mo) months") }
            return "Interval: " + parts.joined(separator: " or ") + ". Tap Done if you've done it recently."
        }
        var parts: [String] = ["Last: \(last.date.formatted(date: .abbreviated, time: .omitted)) at \(last.odometer.formatted()) mi"]
        if let m = status.milesLeft { parts.append(m >= 0 ? "\(m.formatted()) mi left" : "\((-m).formatted()) mi over") }
        if let mo = status.monthsLeft { parts.append(mo >= 0 ? "\(mo) mo left" : "\(-mo) mo over") }
        return parts.joined(separator: " - ")
    }
}
