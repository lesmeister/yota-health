import SwiftUI

struct CodesView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var service: OBDService
    @EnvironmentObject var store: DataStore

    @State private var stored: [String] = []
    @State private var pending: [String] = []
    @State private var permanent: [String] = []
    @State private var scanned = false
    @State private var busy = false
    @State private var message: String?
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Group {
                if !model.isReady {
                    NotConnectedView()
                } else {
                    List {
                        Section {
                            Button { Task { await scan() } } label: {
                                HStack {
                                    Label("Scan for trouble codes", systemImage: "magnifyingglass")
                                    Spacer()
                                    if busy { ProgressView() }
                                }
                            }
                            .disabled(busy)
                            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                        }

                        if scanned {
                            codeSection("Stored codes (confirmed)", codes: stored, empty: "No stored codes.")
                            codeSection("Pending codes (detected, not yet confirmed)", codes: pending, empty: "No pending codes.")
                            if !permanent.isEmpty {
                                codeSection("Permanent codes", codes: permanent, empty: "")
                            }
                        }

                        Section("More diagnostics") {
                            NavigationLink { FreezeFrameView() } label: { Label("Freeze frame data", systemImage: "snowflake") }
                            NavigationLink { ReadinessView() } label: { Label("Emissions readiness monitors", systemImage: "checklist") }
                        }

                        if scanned && !(stored.isEmpty && pending.isEmpty) {
                            Section {
                                Button(role: .destructive) { confirmClear = true } label: {
                                    Label("Clear codes & turn off check-engine light", systemImage: "trash")
                                }
                                .disabled(busy)
                            } footer: {
                                Text("Clearing also erases freeze-frame data and resets the emissions monitors. The light will come back if the fault is still there. Write the codes down first.")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Trouble Codes")
            .confirmationDialog("Clear all codes?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear codes", role: .destructive) { Task { await clear() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Emissions monitors will reset and need a drive cycle before the truck can pass an emissions test.")
            }
        }
    }

    @ViewBuilder
    private func codeSection(_ title: String, codes: [String], empty: String) -> some View {
        Section(title) {
            if codes.isEmpty {
                Label(empty, systemImage: "checkmark.circle").foregroundStyle(.green)
            } else {
                ForEach(codes, id: \.self) { code in
                    let info = DTCDatabase.info(for: code, vehicle: store.active)
                    NavigationLink {
                        DTCDetailView(code: code)
                    } label: {
                        HStack(alignment: .top) {
                            Image(systemName: info.severity.icon).foregroundStyle(info.severity.color)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(code).font(.headline.monospaced())
                                Text(info.title).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private func scan() async {
        busy = true
        message = nil
        service.stopPolling()
        defer { busy = false }
        do {
            stored = try await service.readDTCs(mode: 0x03)
            pending = (try? await service.readDTCs(mode: 0x07)) ?? []
            permanent = (try? await service.readDTCs(mode: 0x0A)) ?? []
            scanned = true
            if let v = store.active {
                store.scans.append(ScanLogEntry(vehicleID: v.id, stored: stored, pending: pending))
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func clear() async {
        busy = true
        defer { busy = false }
        do {
            let ok = try await service.clearDTCs()
            message = ok ? "Codes cleared. Drive normally and re-scan to see whether any come back." : "The ECU didn't confirm the clear. Try again with the key ON and the engine off."
            if ok { stored = []; pending = []; permanent = [] }
        } catch {
            message = error.localizedDescription
        }
    }
}

struct DTCDetailView: View {
    let code: String
    @EnvironmentObject var store: DataStore

    var body: some View {
        let info = DTCDatabase.info(for: code, vehicle: store.active)
        List {
            Section {
                HStack {
                    Text(code).font(.largeTitle.monospaced().bold())
                    Spacer()
                    SeverityBadge(severity: info.severity)
                }
                Text(info.title).font(.headline)
            }
            Section("Can I keep driving?") {
                Text(info.drive)
            }
            Section("Most likely causes") {
                ForEach(Array(info.causes.enumerated()), id: \.offset) { _, c in
                    Label(c, systemImage: "circle.fill").labelStyle(BulletLabelStyle())
                }
            }
            Section("What to do, in order") {
                ForEach(Array(info.fixes.enumerated()), id: \.offset) { i, fix in
                    HStack(alignment: .top, spacing: 10) {
                        Text("\(i + 1)").font(.caption.bold())
                            .frame(width: 22, height: 22)
                            .background(Color.orange.opacity(0.2), in: Circle())
                        Text(fix)
                    }
                }
            }
            if let t = info.toyota {
                Section("Toyota note") { Text(t) }
            }
            Section {
                if let v = store.active, let url = searchURL(vehicle: v) {
                    Link(destination: url) { Label("Search this code for your truck", systemImage: "safari") }
                }
            } footer: {
                Text("Guidance is general. Diagnose before replacing parts - a code points to a circuit or system, not always to a failed part.")
            }
        }
        .navigationTitle(code)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func searchURL(vehicle: VehicleProfile) -> URL? {
        let q = "\(code) \(vehicle.year) Toyota \(vehicle.model) \(vehicle.engine.rawValue)"
        guard let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return nil }
        return URL(string: "https://www.google.com/search?q=\(enc)")
    }
}

struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\u{2022}")
            configuration.title
        }
    }
}

struct FreezeFrameView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var service: OBDService
    @State private var data: FreezeFrameData?
    @State private var loading = true

    var body: some View {
        List {
            if loading {
                HStack { ProgressView(); Text("Reading freeze frame...") }
            } else if let d = data, let dtc = d.dtc {
                Section("Code that triggered it") {
                    NavigationLink { DTCDetailView(code: dtc) } label: {
                        Text(dtc).font(.headline.monospaced())
                    }
                }
                Section("Conditions when the fault happened") {
                    ForEach(Array(d.values.enumerated()), id: \.offset) { _, item in
                        LabeledContent(item.def.name, value: Units.string(item.value, unit: item.def.unit, system: model.unitSystem))
                    }
                }
                Section {
                    Text("Use this to recreate the fault: warm engine? at idle or cruising? lean or rich trims? That points you to the cause.")
                        .font(.footnote)
                }
            } else {
                Text("No freeze-frame data stored (or this ECU doesn't support it).").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Freeze Frame")
        .task {
            service.stopPolling()
            data = await service.readFreezeFrame()
            loading = false
        }
    }
}

struct ReadinessView: View {
    @EnvironmentObject var service: OBDService
    @State private var status: ReadinessStatus?
    @State private var loading = true

    var body: some View {
        List {
            if loading {
                HStack { ProgressView(); Text("Reading monitors...") }
            } else if let s = status {
                Section {
                    LabeledContent("Check-engine light", value: s.milOn ? "ON" : "Off")
                    LabeledContent("Stored code count", value: "\(s.dtcCount)")
                }
                Section("Monitors") {
                    ForEach(s.monitors.filter { $0.supported }) { m in
                        HStack {
                            Text(m.name)
                            Spacer()
                            Label(m.complete ? "Ready" : "Not ready", systemImage: m.complete ? "checkmark.circle.fill" : "clock")
                                .foregroundStyle(m.complete ? .green : .orange)
                                .font(.subheadline)
                        }
                    }
                }
                Section {
                    Text("Monitors reset after codes are cleared or the battery is disconnected. A mix of cold starts, city and highway driving over a few days completes them. Most emissions tests allow at most one or two monitors to be 'not ready' on this model year.")
                        .font(.footnote)
                }
            } else {
                Text("This ECU didn't report monitor status.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Readiness")
        .task {
            service.stopPolling()
            status = await service.readReadiness()
            loading = false
        }
    }
}
