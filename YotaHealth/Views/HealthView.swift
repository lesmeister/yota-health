import SwiftUI

struct HealthView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var service: OBDService
    @EnvironmentObject var store: DataStore

    @State private var running = false
    @State private var progress = 0.0
    @State private var report: HealthReport?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                vehicleSection

                Section {
                    if model.isReady {
                        Button { Task { await run() } } label: {
                            Label(report == nil ? "Run Health Check" : "Run again", systemImage: "heart.text.square")
                        }
                        .disabled(running)
                        if running {
                            VStack(alignment: .leading) {
                                ProgressView(value: progress)
                                Text("Keep the engine idling - about 45 seconds...").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                    } else {
                        Text("Connect to the truck first (Connect tab).").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("For best results: engine fully warm, parked, transmission in Park/Neutral, A/C and accessories off. The check reads sensors for 45 seconds, then your codes and monitors, and compares everything against healthy ranges for your engine.")
                }

                if let r = report { reportSections(r) }

                Section("Habits for a long-lived truck") {
                    ForEach(KnownIssues.generalTips, id: \.self) { tip in
                        Label(tip, systemImage: "leaf").font(.footnote)
                    }
                }
            }
            .navigationTitle("Health")
        }
    }

    private var vehicleSection: some View {
        Section {
            Picker("Vehicle", selection: Binding(get: { store.activeID ?? UUID() }, set: { store.activeID = $0 })) {
                ForEach(store.vehicles) { Text($0.title).tag($0.id) }
            }
            if let v = store.active {
                Text("\(v.engine.rawValue)").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func reportSections(_ r: HealthReport) -> some View {
        Section {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.gray.opacity(0.2), lineWidth: 10)
                    Circle().trim(from: 0, to: CGFloat(r.score) / 100)
                        .stroke(scoreColor(r.score), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(r.score)").font(.system(size: 32, weight: .bold, design: .rounded))
                }
                .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(scoreTitle(r.score)).font(.headline)
                    Text("\(r.sampleCount) readings" + (r.warmedUp ? "" : " - engine not fully warm"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        let problems = r.findings.filter { !$0.good }
        let goods = r.findings.filter { $0.good }
        if !problems.isEmpty {
            Section("Needs attention") {
                ForEach(problems) { FindingRow(finding: $0) }
            }
        }
        if !goods.isEmpty {
            Section("Looks good") {
                ForEach(goods) { FindingRow(finding: $0) }
            }
        }
    }

    private func scoreColor(_ s: Int) -> Color { s >= 85 ? .green : (s >= 60 ? .orange : .red) }
    private func scoreTitle(_ s: Int) -> String {
        s >= 85 ? "Healthy" : (s >= 60 ? "Some issues to address" : "Needs attention soon")
    }

    private func run() async {
        guard let vehicle = store.active else { return }
        running = true
        progress = 0
        error = nil
        service.stopPolling()
        let collector = await service.runHealthCheck(duration: 45) { p in progress = p }
        if collector.totalSamples == 0 {
            error = "No sensor data came back. Check the connection and try again."
            running = false
            return
        }
        let dtcs = (try? await service.readDTCs(mode: 0x03)) ?? []
        let pend = (try? await service.readDTCs(mode: 0x07)) ?? []
        let ready = await service.readReadiness()
        let maint = MaintenanceCatalog.statuses(for: vehicle, records: store.records)
        let hasHistory = store.records.contains { $0.vehicleID == vehicle.id }
        report = HealthEngine.evaluate(collector: collector, dtcs: dtcs, pending: pend, readiness: ready,
                                       vehicle: vehicle, maintenance: maint, hasServiceHistory: hasHistory,
                                       system: model.unitSystem)
        running = false
    }
}

struct FindingRow: View {
    let finding: HealthFinding

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Image(systemName: finding.good ? "checkmark.circle.fill" : finding.severity.icon)
                    .foregroundStyle(finding.good ? Color.green : finding.severity.color)
                Text(finding.title).font(.subheadline.weight(.semibold))
            }
            if !finding.detail.isEmpty {
                Text(finding.detail).font(.footnote).foregroundStyle(.secondary)
            }
            if !finding.good && !finding.action.isEmpty {
                Text("Next step: \(finding.action)").font(.footnote)
            }
        }
        .padding(.vertical, 2)
    }
}
