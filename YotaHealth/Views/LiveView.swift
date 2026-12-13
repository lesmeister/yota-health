import SwiftUI
import Charts

struct LiveView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var service: OBDService
    @State private var selected: [UInt8] = PIDCatalog.defaultLive
    @State private var showPicker = false
    @State private var exportURL: URL?

    private var pool: [UInt8] {
        service.supported.isEmpty ? selected : selected.filter { service.supported.contains($0) }
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        NavigationStack {
            Group {
                if !model.isReady {
                    NotConnectedView()
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            LazyVGrid(columns: columns, spacing: 12) {
                                if let v = service.batteryVoltage {
                                    GaugeTileValue(title: "Battery", number: String(format: "%.1f", v), unit: "V",
                                                   fraction: (v - 10) / 6)
                                }
                                ForEach(pool.compactMap { PIDCatalog.byID[$0] }) { def in
                                    NavigationLink {
                                        PIDDetailView(def: def)
                                    } label: {
                                        GaugeTile(def: def, value: service.live[def.id], system: model.unitSystem)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            Text(String(format: "Updating about %.1f readings/sec. Older Toyota ECUs are slow - that's normal.", service.pollRate))
                                .font(.caption).foregroundStyle(.secondary)
                            if service.isRecording {
                                Label("Recording - \(service.logRows.count) rows", systemImage: "record.circle")
                                    .font(.footnote).foregroundStyle(.red)
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Live Data")
            .toolbar {
                if model.isReady {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showPicker = true } label: { Image(systemName: "slider.horizontal.3") }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if let url = exportURL {
                            ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                        }
                        Button {
                            toggleRecording()
                        } label: {
                            Image(systemName: service.isRecording ? "stop.circle.fill" : "record.circle")
                                .foregroundStyle(service.isRecording ? .red : .primary)
                        }
                    }
                }
            }
            .sheet(isPresented: $showPicker) {
                PIDPickerView(selected: $selected)
                    .presentationDetents([.medium, .large])
            }
            .onAppear { if model.isReady { service.startPolling(pool) } }
            .onDisappear { service.stopPolling() }
            .onChange(of: selected) { _, _ in if model.isReady { service.startPolling(pool) } }
            .onChange(of: model.connectState) { _, new in
                if new == .ready { service.startPolling(pool) } else { service.stopPolling() }
            }
        }
    }

    private func toggleRecording() {
        if service.isRecording {
            service.isRecording = false
            exportURL = service.exportCSV(system: model.unitSystem)
        } else {
            service.logRows = []
            exportURL = nil
            service.isRecording = true
        }
    }
}

struct GaugeTile: View {
    let def: PIDDef
    let value: Double?
    let system: UnitSystem

    var body: some View {
        let lo = Units.convert(def.min, unit: def.unit, system: system).value
        let hi = Units.convert(def.max, unit: def.unit, system: system).value
        if let v = value {
            let t = Units.text(v, unit: def.unit, system: system)
            let c = Units.convert(v, unit: def.unit, system: system).value
            GaugeTileValue(title: def.short, number: t.number, unit: t.unit, fraction: hi > lo ? (c - lo) / (hi - lo) : 0)
        } else {
            GaugeTileValue(title: def.short, number: "--", unit: Units.convert(0, unit: def.unit, system: system).unit, fraction: 0)
        }
    }
}

struct GaugeTileValue: View {
    let title: String
    let number: String
    let unit: String
    let fraction: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(number)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, max(0, fraction)))
                .tint(.orange)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct PIDPickerView: View {
    @Binding var selected: [UInt8]
    @EnvironmentObject var service: OBDService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(PIDCatalog.all) { def in
                    let supported = service.supported.isEmpty || service.supported.contains(def.id)
                    Button {
                        if let i = selected.firstIndex(of: def.id) {
                            selected.remove(at: i)
                        } else {
                            selected.append(def.id)
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(def.name)
                                if !supported {
                                    Text("Not supported by this vehicle").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if selected.contains(def.id) { Image(systemName: "checkmark").foregroundStyle(.orange) }
                        }
                    }
                    .disabled(!supported)
                    .foregroundStyle(supported ? Color.primary : Color.secondary)
                }
            }
            .navigationTitle("Choose gauges")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct PIDDetailView: View {
    let def: PIDDef
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var service: OBDService

    var body: some View {
        let samples = service.history[def.id] ?? []
        let unit = Units.convert(0, unit: def.unit, system: model.unitSystem).unit
        List {
            Section {
                if let v = service.live[def.id] {
                    Text(Units.string(v, unit: def.unit, system: model.unitSystem))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                }
                if samples.count > 1 {
                    Chart(samples) { s in
                        LineMark(x: .value("Time", s.t),
                                 y: .value(def.short, Units.convert(s.v, unit: def.unit, system: model.unitSystem).value))
                    }
                    .frame(height: 220)
                    .chartYAxisLabel(unit)
                } else {
                    Text("Collecting data...").foregroundStyle(.secondary)
                }
            }
            Section("About this reading") {
                Text(explanation(for: def.id))
            }
        }
        .navigationTitle(def.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func explanation(for pid: UInt8) -> String {
        switch pid {
        case 0x04: return "How hard the engine is working, as a percentage of its maximum. Warm idle is typically 15-40%."
        case 0x05: return "Engine coolant temperature. Normal operating range is roughly 80-95 \u{00B0}C (176-203 \u{00B0}F)."
        case 0x06: return "Quick fuel correction from the O2 sensor. It should bounce around 0% constantly."
        case 0x07: return "Learned fuel correction. Steady values beyond \u{00B1}10% mean the engine is consistently lean (+) or rich (-)."
        case 0x08, 0x09: return "Same as bank 1 trims, for the second cylinder bank on V6 engines."
        case 0x0B: return "Manifold pressure. About 30-40 kPa at warm idle; near atmospheric (100 kPa) at wide-open throttle."
        case 0x0C: return "Engine speed. Warm idle is roughly 600-850 rpm on these trucks."
        case 0x0D: return "Vehicle speed from the speed sensor."
        case 0x0E: return "Spark timing in degrees before top dead centre."
        case 0x0F: return "Temperature of air entering the engine."
        case 0x10: return "Air entering the engine. Rule of thumb: about 1 g/s per litre of displacement at warm idle."
        case 0x11: return "How far the throttle is open."
        case 0x14, 0x18: return "Upstream O2 sensor. A healthy narrowband sensor swings quickly between about 0.1 V (lean) and 0.9 V (rich)."
        case 0x15, 0x19: return "Downstream O2 sensor. It should read steadier than the upstream sensor; if it mirrors it, the catalytic converter may be worn."
        case 0x1F: return "Seconds since the engine started."
        default: return def.name
        }
    }
}
