"use strict";
// OBD layer: ELM327 parsing, PID catalog + units, Web Bluetooth transport,
// demo simulator, and the OBD service. Ported from the Python/Swift app.
window.YH = window.YH || {};
(function (YH) {

  // ---- ELM327 parsing + DTC decode ------------------------------------
  const ELM = {
    lines(raw) {
      return raw.replace(/\n/g, "\r").split("\r")
        .map(s => s.trim().toUpperCase()).filter(Boolean);
    },
    isHex(s) { return s.length > 0 && /^[0-9A-F]+$/.test(s); },
    payloadLines(raw) {
      const out = [];
      for (const original of ELM.lines(raw)) {
        let line = original;
        if (line.length > 2 && line[1] === ":") line = line.slice(2); // CAN frame counter
        line = line.replace(/ /g, "");
        if (!line || line.length % 2 !== 0 || !ELM.isHex(line)) continue;
        const bytes = [];
        for (let i = 0; i < line.length; i += 2) bytes.push(parseInt(line.slice(i, i + 2), 16));
        out.push(bytes);
      }
      return out;
    },
    response(raw, mode, pid) {
      for (const line of ELM.payloadLines(raw)) {
        if (!line.length || line[0] !== mode) continue;
        if (pid != null) {
          if (line.length >= 2 && line[1] === pid) return line.slice(2);
        } else return line.slice(1);
      }
      return null;
    },
    hasNoData(raw) { return raw.toUpperCase().includes("NO DATA"); },
    adapterError(raw) {
      const u = raw.toUpperCase();
      for (const k of ["UNABLE TO CONNECT", "CAN ERROR", "BUS ERROR", "BUS BUSY", "FB ERROR", "DATA ERROR", "BUFFER FULL"])
        if (u.includes(k)) return k;
      return null;
    },
    decodeDTC(a, b) {
      if (a === 0 && b === 0) return null;
      const letter = ["P", "C", "B", "U"][a >> 6];
      const d1 = (a >> 4) & 0x03, d2 = a & 0x0F;
      return letter + d1 + d2.toString(16).toUpperCase() + b.toString(16).toUpperCase().padStart(2, "0");
    },
  };

  // ---- PID catalog -----------------------------------------------------
  const P = (id, name, short, unit, nbytes, min, max, decode) => ({ id, name, short, unit, nbytes, min, max, decode });
  const PID_LIST = [
    P(0x04, "Calculated Engine Load", "Load", "%", 1, 0, 100, b => b[0] * 100 / 255),
    P(0x05, "Coolant Temperature", "Coolant", "°C", 1, -40, 130, b => b[0] - 40),
    P(0x06, "Short Term Fuel Trim (Bank 1)", "STFT B1", "%", 1, -25, 25, b => b[0] * 100 / 128 - 100),
    P(0x07, "Long Term Fuel Trim (Bank 1)", "LTFT B1", "%", 1, -25, 25, b => b[0] * 100 / 128 - 100),
    P(0x08, "Short Term Fuel Trim (Bank 2)", "STFT B2", "%", 1, -25, 25, b => b[0] * 100 / 128 - 100),
    P(0x09, "Long Term Fuel Trim (Bank 2)", "LTFT B2", "%", 1, -25, 25, b => b[0] * 100 / 128 - 100),
    P(0x0A, "Fuel Pressure (gauge)", "Fuel P", "kPa", 1, 0, 765, b => b[0] * 3),
    P(0x0B, "Intake Manifold Pressure", "MAP", "kPa", 1, 0, 105, b => b[0]),
    P(0x0C, "Engine RPM", "RPM", "rpm", 2, 0, 7000, b => (b[0] * 256 + b[1]) / 4),
    P(0x0D, "Vehicle Speed", "Speed", "km/h", 1, 0, 200, b => b[0]),
    P(0x0E, "Ignition Timing Advance", "Timing", "°", 1, -20, 60, b => b[0] / 2 - 64),
    P(0x0F, "Intake Air Temperature", "IAT", "°C", 1, -40, 100, b => b[0] - 40),
    P(0x10, "Mass Air Flow", "MAF", "g/s", 2, 0, 50, b => (b[0] * 256 + b[1]) / 100),
    P(0x11, "Throttle Position", "Throttle", "%", 1, 0, 100, b => b[0] * 100 / 255),
    P(0x14, "O2 Sensor B1S1 (upstream)", "O2 B1S1", "V", 1, 0, 1.0, b => b[0] / 200),
    P(0x15, "O2 Sensor B1S2 (downstream)", "O2 B1S2", "V", 1, 0, 1.0, b => b[0] / 200),
    P(0x18, "O2 Sensor B2S1 (upstream)", "O2 B2S1", "V", 1, 0, 1.0, b => b[0] / 200),
    P(0x19, "O2 Sensor B2S2 (downstream)", "O2 B2S2", "V", 1, 0, 1.0, b => b[0] / 200),
    P(0x1F, "Run Time Since Start", "Run time", "s", 2, 0, 3600, b => b[0] * 256 + b[1]),
    P(0x21, "Distance With MIL On", "MIL dist", "km", 2, 0, 1000, b => b[0] * 256 + b[1]),
    P(0x2F, "Fuel Level", "Fuel", "%", 1, 0, 100, b => b[0] * 100 / 255),
    P(0x33, "Barometric Pressure", "Baro", "kPa", 1, 60, 105, b => b[0]),
    P(0x42, "Control Module Voltage", "ECU V", "V", 2, 8, 16, b => (b[0] * 256 + b[1]) / 1000),
    P(0x43, "Absolute Load Value", "Abs load", "%", 2, 0, 100, b => (b[0] * 256 + b[1]) * 100 / 255),
    P(0x46, "Ambient Air Temperature", "Ambient", "°C", 1, -40, 50, b => b[0] - 40),
    P(0x5C, "Engine Oil Temperature", "Oil temp", "°C", 1, -40, 150, b => b[0] - 40),
  ];
  const PID_BY_ID = {};
  PID_LIST.forEach(p => PID_BY_ID[p.id] = p);
  const DEFAULT_LIVE = [0x0C, 0x0D, 0x05, 0x04, 0x11, 0x06, 0x07, 0x14, 0x10, 0x0B, 0x0F, 0x0E];

  // ---- units -----------------------------------------------------------
  const Units = {
    convert(v, unit, imperial) {
      if (!imperial) return [v, unit];
      if (unit === "°C") return [v * 9 / 5 + 32, "°F"];
      if (unit === "km/h") return [v * 0.621371, "mph"];
      if (unit === "km") return [v * 0.621371, "mi"];
      if (unit === "kPa") return [v * 0.145038, "psi"];
      return [v, unit];
    },
    fmt(v, unit) {
      if (unit === "V") return v.toFixed(2);
      if (Math.abs(v) >= 100) return v.toFixed(0);
      return v.toFixed(1);
    },
    display(v, unit, imperial) {
      const [cv, cu] = Units.convert(v, unit, imperial);
      return [Units.fmt(cv, cu), cu];
    },
    string(v, unit, imperial) { const [n, u] = Units.display(v, unit, imperial); return n + " " + u; },
  };

  // ---- Web Bluetooth transport ----------------------------------------
  // Serial-style UUIDs seen on Veepeak / ELM327 BLE adapters.
  const UUID = {
    fff0: 0xfff0, fff1: 0xfff1, fff2: 0xfff2, ffe0: 0xffe0, ffe1: 0xffe1,
    full(x) { return "0000" + x.toString(16).padStart(4, "0") + "-0000-1000-8000-00805f9b34fb"; },
  };

  class BLETransport {
    constructor() { this.device = null; this.writeChar = null; this.notifyChar = null;
      this._buf = ""; this._resolve = null; this._connected = false; this.onDisconnect = null; }
    get isConnected() { return this._connected && this.device && this.device.gatt && this.device.gatt.connected; }

    static supported() { return typeof navigator !== "undefined" && !!navigator.bluetooth; }

    async connect() {
      if (!BLETransport.supported())
        throw new Error("This browser has no Web Bluetooth. On iPhone/iPad, open this page in the Bluefy browser.");
      // The service filter must be declared so the chooser lists the adapter and we can use the service.
      this.device = await navigator.bluetooth.requestDevice({
        optionalServices: [UUID.full(UUID.fff0), UUID.full(UUID.ffe0),
          "0000fff0-0000-1000-8000-00805f9b34fb", "0000ffe0-0000-1000-8000-00805f9b34fb"],
        acceptAllDevices: true,
      });
      this.device.addEventListener("gattserverdisconnected", () => {
        this._connected = false; if (this.onDisconnect) this.onDisconnect();
      });
      const server = await this.device.gatt.connect();
      const services = await server.getPrimaryServices();
      let notify = null, write = null;
      for (const svc of services) {
        const chars = await svc.getCharacteristics();
        for (const ch of chars) {
          const p = ch.properties;
          if (!notify && (p.notify || p.indicate)) {
            // prefer FFF1 / FFE1
            if (ch.uuid.startsWith("0000fff1") || ch.uuid.startsWith("0000ffe1")) notify = ch;
            else notify = notify || ch;
          }
          if (!write && (p.write || p.writeWithoutResponse)) {
            if (ch.uuid.startsWith("0000fff2") || ch.uuid.startsWith("0000ffe1")) write = ch;
            else write = write || ch;
          }
        }
      }
      // second pass: pick exact preferred if present
      for (const svc of services) {
        for (const ch of await svc.getCharacteristics()) {
          if (ch.uuid.startsWith("0000fff1") && (ch.properties.notify || ch.properties.indicate)) notify = ch;
          if (ch.uuid.startsWith("0000fff2") && (ch.properties.write || ch.properties.writeWithoutResponse)) write = ch;
        }
      }
      if (!notify || !write) throw new Error("Connected, but this device doesn't expose a serial (notify + write) characteristic.");
      this.notifyChar = notify; this.writeChar = write;
      this._writeNoResp = write.properties.writeWithoutResponse && !write.properties.write;
      await notify.startNotifications();
      notify.addEventListener("characteristicvaluechanged", e => this._onData(e.target.value));
      this._connected = true;
      this.name = this.device.name || "OBD adapter";
    }

    _onData(dv) {
      let s = "";
      for (let i = 0; i < dv.byteLength; i++) s += String.fromCharCode(dv.getUint8(i));
      this._buf += s;
      if (this._buf.includes(">") && this._resolve) {
        const full = this._buf.replace(/>/g, "");
        this._buf = ""; const r = this._resolve; this._resolve = null; r(full);
      }
    }

    async send(command, timeout = 4000) {
      if (!this.isConnected) throw new Error("Not connected.");
      this._buf = "";
      const payload = new TextEncoder().encode(command + "\r");
      return new Promise(async (resolve) => {
        this._resolve = resolve;
        let done = false;
        const finish = (v) => { if (!done) { done = true; resolve(v); } };
        this._resolve = finish;
        try {
          for (let i = 0; i < payload.length; i += 20) {
            const chunk = payload.slice(i, i + 20);
            if (this._writeNoResp && this.writeChar.writeValueWithoutResponse)
              await this.writeChar.writeValueWithoutResponse(chunk);
            else await this.writeChar.writeValue(chunk);
          }
        } catch (e) { finish(""); return; }
        setTimeout(() => { if (!done) { this._resolve = null; finish(this._buf.replace(/>/g, "")); } }, timeout);
      });
    }

    async disconnect() {
      this._connected = false;
      try { if (this.device && this.device.gatt && this.device.gatt.connected) this.device.gatt.disconnect(); } catch (e) {}
    }
  }

  // ---- OBD service -----------------------------------------------------
  const sleep = ms => new Promise(r => setTimeout(r, ms));

  class OBDService {
    constructor(transport) { this.t = transport; this.protocolName = ""; this.isCan = false;
      this.supported = new Set(); this.vin = ""; }

    async cmd(c, timeout = 4000) {
      if (!this.t || !this.t.isConnected) throw new Error("Not connected to an OBD adapter.");
      return this.t.send(c, timeout);
    }

    async initialize(protocolCode = "0") {
      await this.cmd("ATZ", 6000);
      for (const c of ["ATE0", "ATL0", "ATS0", "ATH0", "ATAT1"]) await this.cmd(c);
      await this.cmd("ATSP" + protocolCode);
      const raw = await this.cmd("0100", 45000);
      if (ELM.response(raw, 0x41, 0x00) == null) {
        const why = ELM.adapterError(raw) || (ELM.hasNoData(raw) ? "No data" : "No valid reply");
        throw new Error("Adapter is connected, but the vehicle did not answer (" + why +
          "). Turn the key to ON (or start the engine) and try again, or pick the protocol manually.");
      }
      try { const dp = ELM.lines(await this.cmd("ATDP")); this.protocolName = dp.length ? dp[0].replace("AUTO, ", "") : ""; } catch (e) {}
      try { const n = ELM.lines(await this.cmd("ATDPN")); const d = (n[0] || "").replace("A", ""); this.isCan = (parseInt(d) || 0) >= 6; } catch (e) {}
    }

    async loadSupportedPIDs() {
      const found = new Set(); let base = 0x00;
      while (true) {
        const b = await this.mode01(base, 6000);
        if (!b || b.length < 4) break;
        for (let i = 0; i < 32; i++) if ((b[(i / 8) | 0] >> (7 - (i % 8))) & 1) found.add(base + i + 1);
        if (!found.has(base + 0x20) || base >= 0x60) break;
        base += 0x20;
      }
      this.supported = found;
    }

    async mode01(pid, timeout = 4000) {
      const raw = await this.cmd("01" + pid.toString(16).padStart(2, "0").toUpperCase(), timeout);
      return ELM.response(raw, 0x41, pid);
    }
    async read(pid) {
      const d = PID_BY_ID[pid]; if (!d) return null;
      const b = await this.mode01(pid); if (!b || b.length < d.nbytes) return null;
      try { return d.decode(b); } catch (e) { return null; }
    }
    async readVoltage() {
      let raw; try { raw = await this.cmd("ATRV", 3000); } catch (e) { return null; }
      const v = parseFloat((raw.match(/[\d.]+/) || [])[0]); return v > 0 ? v : null;
    }
    async readDTCs(mode) {
      const raw = await this.cmd(mode.toString(16).padStart(2, "0").toUpperCase(), 10000);
      const codes = [];
      for (const line of ELM.payloadLines(raw)) {
        if (!line.length || line[0] !== mode + 0x40) continue;
        let b = line.slice(1); if (b.length % 2 === 1) b = b.slice(1);
        for (let i = 0; i + 1 < b.length; i += 2) { const c = ELM.decodeDTC(b[i], b[i + 1]); if (c && !codes.includes(c)) codes.push(c); }
      }
      return codes;
    }
    async clearDTCs() {
      const raw = await this.cmd("04", 10000);
      return ELM.payloadLines(raw).some(l => l.length && l[0] === 0x44);
    }
    async freezeFrame() {
      let raw; try { raw = await this.cmd("0202", 8000); } catch (e) { return null; }
      const data = ELM.response(raw, 0x42, 0x02); if (!data || data.length < 3) return null;
      const dtc = ELM.decodeDTC(data[1], data[2]); const values = [];
      for (const pid of [0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0F, 0x11]) {
        if (this.supported.size && !this.supported.has(pid)) continue;
        const d = PID_BY_ID[pid]; if (!d) continue;
        let r; try { r = await this.cmd("02" + pid.toString(16).padStart(2, "0").toUpperCase() + "00"); } catch (e) { continue; }
        const b = ELM.response(r, 0x42, pid); if (!b || b.length < d.nbytes + 1) continue;
        try { values.push({ name: d.name, unit: d.unit, value: d.decode(b.slice(1)) }); } catch (e) {}
      }
      return { dtc, values };
    }
    async readiness() {
      const b = await this.mode01(0x01); if (!b || b.length < 4) return null;
      const [a, bb, c, d] = b;
      const mons = [
        { name: "Misfire", supported: !!(bb & 0x01), complete: !(bb & 0x10) },
        { name: "Fuel system", supported: !!(bb & 0x02), complete: !(bb & 0x20) },
        { name: "Components", supported: !!(bb & 0x04), complete: !(bb & 0x40) },
      ];
      ["Catalyst", "Heated catalyst", "EVAP system", "Secondary air", "A/C refrigerant", "O2 sensor", "O2 sensor heater", "EGR system"]
        .forEach((name, i) => { const m = 1 << i; mons.push({ name, supported: !!(c & m), complete: !(d & m) }); });
      return { mil_on: !!(a & 0x80), dtc_count: a & 0x7F, monitors: mons };
    }
    async readVIN() {
      let raw; try { raw = await this.cmd("0902", 8000); } catch (e) { return null; }
      let chars = [];
      for (const line of ELM.payloadLines(raw)) {
        if (line.length >= 3 && line[0] === 0x49 && line[1] === 0x02) chars = chars.concat(line.slice(3));
        else if (line.length && line[0] !== 0x49) chars = chars.concat(line);
      }
      const filtered = chars.filter(x => (x >= 0x30 && x <= 0x39) || (x >= 0x41 && x <= 0x5A));
      const s = String.fromCharCode(...filtered);
      return s.length === 17 ? s : null;
    }
    async runHealthCheck(durationMs, onProgress) {
      const col = new YH.Health.DiagCollector();
      const wanted = [0x14, 0x0C, 0x15, 0x05, 0x14, 0x04, 0x06, 0x14, 0x07, 0x18, 0x10, 0x14, 0x11, 0x0B, 0x19, 0x14, 0x0F, 0x08, 0x09, 0x0E];
      const order = this.supported.size ? wanted.filter(p => this.supported.has(p)) : wanted;
      if (!order.length) return col;
      const start = performance.now(); let i = 0;
      while (performance.now() - start < durationMs) {
        const pid = order[i % order.length]; i++;
        const v = await this.read(pid); if (v != null) col.add(pid, v);
        if (i % 15 === 0) { const volt = await this.readVoltage(); if (volt != null) col.voltage.push(volt); }
        onProgress(Math.min(1, (performance.now() - start) / durationMs));
        if (!this.t.isConnected) break;
      }
      onProgress(1); return col;
    }
  }

  YH.ELM = ELM; YH.PID_LIST = PID_LIST; YH.PID_BY_ID = PID_BY_ID; YH.DEFAULT_LIVE = DEFAULT_LIVE;
  YH.Units = Units; YH.BLETransport = BLETransport; YH.OBDService = OBDService; YH.sleep = sleep;
})(window.YH);
