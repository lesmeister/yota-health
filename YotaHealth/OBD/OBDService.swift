import Foundation
import SwiftUI

// MARK: - Result types

struct Sample: Identifiable {
    let id = UUID()
    let t: Date
    let v: Double
}

struct ReadinessMonitor: Identifiable {
    let id = UUID()
    let name: String
    let supported: Bool
    let complete: Bool
}

struct ReadinessStatus {
    var milOn: Bool
    var dtcCount: Int
    var compressionIgnition: Bool
    var monitors: [ReadinessMonitor]
}

struct FreezeFrameData {
    var dtc: String?
    var values: [(def: PIDDef, value: Double)]
}

struct LogRow {
    let time: Date
    let values: [UInt8: Double]
}

/// Lets only one command talk to the adapter at a time.
actor CommandLock {
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !locked { locked = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { locked = false } else { waiters.removeFirst().resume() }
    }
}

// MARK: - Service

@MainActor
final class OBDService: ObservableObject {
    var transport: OBDTransport?

    @Published var isReady = false
    @Published var protocolName = ""
    @Published var isCAN = false
    @Published var supported: Set<UInt8> = []
    @Published var vin = ""
    @Published var batteryVoltage: Double?
    @Published var live: [UInt8: Double] = [:]
    @Published var history: [UInt8: [Sample]] = [:]
    @Published var isPolling = false
    @Published var pollRate = 0.0
    @Published var isRecording = false
    @Published var logRows: [LogRow] = []

    private let lock = CommandLock()
    private var pollTask: Task<Void, Never>?

    // MARK: Low level

    func command(_ cmd: String, timeout: TimeInterval = 4) async throws -> String {
        guard let t = transport, t.isConnected else { throw OBDError.notConnected }
        await lock.acquire()
        do {
            let r = try await t.send(cmd, timeout: timeout)
            await lock.release()
            return r
        } catch {
            await lock.release()
            throw error
        }
    }

    func reset() {
        stopPolling()
        isReady = false
        protocolName = ""
        isCAN = false
        supported = []
        vin = ""
        batteryVoltage = nil
        live = [:]
        history = [:]
        logRows = []
        isRecording = false
    }

    // MARK: Initialization

    /// protocolCode: "0" = automatic. Toyota 1996-2000 trucks normally use ISO 9141-2 ("3").
    func initialize(protocolCode: String = "0") async throws {
        isReady = false
        _ = try await command("ATZ", timeout: 6)
        for c in ["ATE0", "ATL0", "ATS0", "ATH0", "ATAT1"] {
            _ = try await command(c)
        }
        _ = try await command("ATSP\(protocolCode)")

        // First real request - triggers protocol detection / ECU wake-up (slow on ISO 9141: can take 5-30 s).
        let raw = try await command("0100", timeout: 45)
        guard ELMParser.response(raw, mode: 0x41, pid: 0x00) != nil else {
            let why = ELMParser.adapterError(raw) ?? (ELMParser.hasNoData(raw) ? "No data" : "No valid reply")
            throw OBDError.adapter("Adapter is connected, but the vehicle did not answer (\(why)). Turn the key to ON (or start the engine) and try again. If it keeps failing, pick the protocol manually on the Connect tab.")
        }

        if let dp = try? await command("ATDP") {
            protocolName = ELMParser.lines(dp).first.map { $0.replacingOccurrences(of: "AUTO, ", with: "") } ?? ""
        }
        if let n = try? await command("ATDPN") {
            let digit = ELMParser.lines(n).first?.replacingOccurrences(of: "A", with: "") ?? ""
            isCAN = (Int(digit) ?? 0) >= 6
        }
        isReady = true
    }

    func loadSupportedPIDs() async {
        var set = Set<UInt8>()
        var base: UInt8 = 0x00
        while true {
            guard let bytes = try? await mode01(base, timeout: 6), bytes.count >= 4 else { break }
            for i in 0..<32 {
                let bit = (bytes[i / 8] >> UInt8(7 - (i % 8))) & 1
                if bit == 1 { set.insert(base + UInt8(i + 1)) }
            }
            if !set.contains(base + 0x20) || base >= 0x60 { break }
            base += 0x20
        }
        supported = set
    }

    // MARK: Mode 01

    func mode01(_ pid: UInt8, timeout: TimeInterval = 4) async throws -> [UInt8]? {
        let raw = try await command(String(format: "01%02X", Int(pid)), timeout: timeout)
        return ELMParser.response(raw, mode: 0x41, pid: pid)
    }

    func read(_ def: PIDDef) async -> Double? {
        guard let b = try? await mode01(def.id), b.count >= def.bytes else { return nil }
        return def.decode(b)
    }

    func readVoltage() async -> Double? {
        guard let raw = try? await command("ATRV", timeout: 3) else { return nil }
        let cleaned = raw.filter { "0123456789.".contains($0) }
        if let v = Double(cleaned), v > 0 { return v }
        return nil
    }

    // MARK: Live polling

    func startPolling(_ pids: [UInt8]) {
        stopPolling()
        guard !pids.isEmpty else { return }
        isPolling = true
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self = self else { return }
                if self.transport?.isConnected != true { break }
                let start = Date()
                var count = 0
                for pid in pids {
                    if Task.isCancelled { break }
                    guard let def = PIDCatalog.byID[pid] else { continue }
                    if let v = await self.read(def) { self.record(pid, v) }
                    count += 1
                }
                tick += 1
                if tick % 4 == 0, let v = await self.readVoltage() { self.batteryVoltage = v }
                if self.isRecording { self.logRows.append(LogRow(time: Date(), values: self.live)) }
                let dt = Date().timeIntervalSince(start)
                if dt > 0 { self.pollRate = Double(count) / dt }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            self?.isPolling = false
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        isPolling = false
    }

    private func record(_ pid: UInt8, _ v: Double) {
        live[pid] = v
        var h = history[pid] ?? []
        h.append(Sample(t: Date(), v: v))
        if h.count > 150 { h.removeFirst(h.count - 150) }
        history[pid] = h
    }

    func exportCSV(system: UnitSystem) -> URL? {
        guard !logRows.isEmpty else { return nil }
        let pids = Set(logRows.flatMap { $0.values.keys }).sorted()
        let defs = pids.compactMap { PIDCatalog.byID[$0] }
        let iso = ISO8601DateFormatter()
        var csv = "time," + defs.map { d -> String in
            let u = Units.convert(0, unit: d.unit, system: system).unit
            return "\(d.short) (\(u))"
        }.joined(separator: ",") + "\n"
        for row in logRows {
            var cells = [iso.string(from: row.time)]
            for d in defs {
                if let v = row.values[d.id] {
                    cells.append(String(format: "%.3f", Units.convert(v, unit: d.unit, system: system).value))
                } else {
                    cells.append("")
                }
            }
            csv += cells.joined(separator: ",") + "\n"
        }
        let stamp = Int(Date().timeIntervalSince1970)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("YotaHealth-log-\(stamp).csv")
        do { try csv.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }

    // MARK: Trouble codes

    /// mode 0x03 = stored, 0x07 = pending, 0x0A = permanent (permanent not supported before ~2010).
    func readDTCs(mode: UInt8) async throws -> [String] {
        let raw = try await command(String(format: "%02X", Int(mode)), timeout: 10)
        var codes: [String] = []
        for line in ELMParser.payloadLines(raw) where line.first == mode + 0x40 {
            var b = Array(line.dropFirst())
            if b.count % 2 == 1 { b.removeFirst() }     // CAN replies start with a count byte
            var i = 0
            while i + 1 < b.count {
                if let c = ELMParser.decodeDTC(b[i], b[i + 1]), !codes.contains(c) { codes.append(c) }
                i += 2
            }
        }
        return codes
    }

    func clearDTCs() async throws -> Bool {
        let raw = try await command("04", timeout: 10)
        return ELMParser.payloadLines(raw).contains { $0.first == 0x44 }
    }

    // MARK: Freeze frame

    func readFreezeFrame() async -> FreezeFrameData? {
        guard let raw = try? await command("0202", timeout: 8) else { return nil }
        guard let data = ELMParser.response(raw, mode: 0x42, pid: 0x02), data.count >= 3 else { return nil }
        let dtc = ELMParser.decodeDTC(data[1], data[2])
        var values: [(def: PIDDef, value: Double)] = []
        for pid: UInt8 in [0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0F, 0x11] {
            if !supported.isEmpty && !supported.contains(pid) { continue }
            guard let def = PIDCatalog.byID[pid],
                  let r = try? await command(String(format: "02%02X00", Int(pid))),
                  let b = ELMParser.response(r, mode: 0x42, pid: pid), b.count >= def.bytes + 1 else { continue }
            values.append((def, def.decode(Array(b.dropFirst()))))
        }
        return FreezeFrameData(dtc: dtc, values: values)
    }

    // MARK: Readiness

    func readReadiness() async -> ReadinessStatus? {
        guard let b = try? await mode01(0x01), b.count >= 4 else { return nil }
        let a = b[0], bb = b[1], c = b[2], d = b[3]
        let compression = (bb & 0x08) != 0
        var mons: [ReadinessMonitor] = []
        mons.append(ReadinessMonitor(name: "Misfire", supported: bb & 0x01 != 0, complete: bb & 0x10 == 0))
        mons.append(ReadinessMonitor(name: "Fuel system", supported: bb & 0x02 != 0, complete: bb & 0x20 == 0))
        mons.append(ReadinessMonitor(name: "Components", supported: bb & 0x04 != 0, complete: bb & 0x40 == 0))
        let names = ["Catalyst", "Heated catalyst", "EVAP system", "Secondary air", "A/C refrigerant", "O2 sensor", "O2 sensor heater", "EGR system"]
        for (i, n) in names.enumerated() {
            let mask = UInt8(1 << i)
            mons.append(ReadinessMonitor(name: n, supported: c & mask != 0, complete: d & mask == 0))
        }
        return ReadinessStatus(milOn: a & 0x80 != 0, dtcCount: Int(a & 0x7F), compressionIgnition: compression, monitors: mons)
    }

    // MARK: VIN

    func readVIN() async -> String? {
        guard let raw = try? await command("0902", timeout: 8) else { return nil }
        var chars: [UInt8] = []
        for line in ELMParser.payloadLines(raw) {
            if line.count >= 3 && line[0] == 0x49 && line[1] == 0x02 {
                chars += line.dropFirst(3)
            } else if line.first != 0x49 {
                chars += line
            }
        }
        let filtered = chars.filter { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x41 && $0 <= 0x5A) }
        let s = String(decoding: filtered, as: UTF8.self)
        return s.count == 17 ? s : nil
    }

    // MARK: Guided health-check capture

    func runHealthCheck(duration: TimeInterval, progress: (Double) -> Void) async -> DiagCollector {
        let collector = DiagCollector()
        // O2 sensors appear several times so their switching is sampled often.
        let wanted: [UInt8] = [0x14, 0x0C, 0x15, 0x05, 0x14, 0x04, 0x06, 0x14, 0x07, 0x18, 0x10, 0x14, 0x11,
                               0x0B, 0x19, 0x14, 0x0F, 0x08, 0x09, 0x0E]
        let list = supported.isEmpty ? wanted : wanted.filter { supported.contains($0) }
        guard !list.isEmpty else { return collector }
        let start = Date()
        var i = 0
        while Date().timeIntervalSince(start) < duration {
            let pid = list[i % list.count]
            i += 1
            if let def = PIDCatalog.byID[pid], let v = await read(def) {
                collector.add(pid, v)
                live[pid] = v
            }
            if i % 15 == 0, let volt = await readVoltage() { collector.voltage.append(volt); batteryVoltage = volt }
            progress(min(1, Date().timeIntervalSince(start) / duration))
            if transport?.isConnected != true { break }
        }
        progress(1)
        return collector
    }
}
