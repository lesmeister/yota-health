"use strict";
// Demo simulator: a pretend adapter + warm, slightly-lean idling 3.4L V6 with a
// stored P0171 + P0401, so every screen works with no hardware.
window.YH = window.YH || {};
(function (YH) {
  const SUP = [0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x11, 0x14, 0x15, 0x1C];
  const clamp = v => Math.max(0, Math.min(255, Math.round(v)));
  const hex = arr => arr.map(x => x.toString(16).padStart(2, "0").toUpperCase()).join(" ");

  class SimTransport {
    constructor() { this._connected = true; this._t0 = performance.now() / 1000; this._cleared = false; this.name = "Demo truck"; }
    get isConnected() { return this._connected; }
    async disconnect() { this._connected = false; }

    value(pid, t) {
      switch (pid) {
        case 0x04: return [clamp((24 + 3 * Math.sin(t * 0.7)) * 255 / 100)];
        case 0x05: return [clamp(90 + 40)];
        case 0x06: return [clamp((4 * Math.sin(t * 1.9) + 100) * 128 / 100)];
        case 0x07: return [clamp((11 + 100) * 128 / 100)];
        case 0x0B: return [clamp(33 + 2 * Math.sin(t))];
        case 0x0C: { const raw = Math.round((760 + 22 * Math.sin(t * 1.3) + 9 * Math.sin(t * 4.1)) * 4); return [(raw >> 8) & 0xFF, raw & 0xFF]; }
        case 0x0D: return [0];
        case 0x0E: return [clamp((11 + 64) * 2)];
        case 0x0F: return [clamp(38 + 40)];
        case 0x11: return [clamp(14 * 255 / 100)];
        case 0x14: return [clamp((0.45 + 0.38 * Math.sin(t * 5.3)) * 200), 0xFF];
        case 0x15: return [clamp((0.68 + 0.04 * Math.sin(t * 0.9)) * 200), 0xFF];
        case 0x1C: return [0x01];
        default: return null;
      }
    }

    async send(command) {
      await YH.sleep(45);
      if (!this._connected) throw new Error("not connected");
      const cmd = command.toUpperCase().replace(/ /g, "");
      const t = performance.now() / 1000 - this._t0;
      const fixed = { ATZ: "\r\rELM327 v1.5 (demo)\r\r", ATE0: "OK\r\r", ATL0: "OK\r\r", ATS0: "OK\r\r",
        ATH0: "OK\r\r", ATAT1: "OK\r\r", ATSP0: "OK\r\r", ATSP3: "OK\r\r", ATDP: "ISO 9141-2\r\r", ATDPN: "A3\r\r", "0A": "NO DATA\r\r" };
      if (cmd in fixed) return fixed[cmd];
      if (cmd === "ATRV") return (13.9 + 0.1 * Math.sin(t)).toFixed(1) + "V\r\r";
      if (cmd === "04") { this._cleared = true; return "44\r\r"; }
      if (cmd === "03") return this._cleared ? "43 00 00 00 00 00 00\r\r" : "43 01 71 04 01 00 00\r\r";
      if (cmd === "07") return this._cleared ? "47 00 00 00 00 00 00\r\r" : "47 03 00 00 00 00 00\r\r";
      if (cmd === "0100") return "41 00 BE 3E B8 10\r\r";
      if (cmd === "0101") return this._cleared ? "41 01 00 07 65 04\r\r" : "41 01 82 07 65 04\r\r";
      if (cmd === "0202") return this._cleared ? "NO DATA\r\r" : "42 02 00 01 71\r\r";
      if (cmd === "0902") return "49 02 01 00 00 00 4A\r\r49 02 02 54 34 44 45\r\r49 02 03 4D 4F 30 30\r\r49 02 04 30 30 30 30\r\r49 02 05 30 30 30 30\r\r";
      if (cmd.length === 4 && cmd.startsWith("01")) {
        const pid = parseInt(cmd.slice(2), 16);
        if (pid % 0x20 === 0) {
          let mask = 0;
          for (const p of SUP) if (p > pid && p <= pid + 0x20) mask |= 1 << (32 - (p - pid));
          const bb = [(mask >>> 24) & 0xFF, (mask >>> 16) & 0xFF, (mask >>> 8) & 0xFF, mask & 0xFF];
          return "41 " + pid.toString(16).padStart(2, "0").toUpperCase() + " " + hex(bb) + "\r\r";
        }
        const data = this.value(pid, t); if (!data) return "NO DATA\r\r";
        return "41 " + pid.toString(16).padStart(2, "0").toUpperCase() + " " + hex(data) + "\r\r";
      }
      if (cmd.length === 6 && cmd.startsWith("02")) {
        if (this._cleared) return "NO DATA\r\r";
        const pid = parseInt(cmd.slice(2, 4), 16); const data = this.value(pid, 5);
        if (!data) return "NO DATA\r\r";
        return "42 " + pid.toString(16).padStart(2, "0").toUpperCase() + " 00 " + hex(data) + "\r\r";
      }
      return "OK\r\r";
    }
  }
  YH.SimTransport = SimTransport;
})(window.YH);
