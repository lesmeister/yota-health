"use strict";
// UI controller + localStorage persistence + optional AI research.
(function (YH) {
  const $ = (s, r = document) => r.querySelector(s);
  const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
  const esc = s => String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const uid = () => (crypto.randomUUID ? crypto.randomUUID() : "id" + Date.now() + Math.random().toString(16).slice(2));

  // ---- store ----------------------------------------------------------
  const KEY = "yotahealth.v1";
  const Store = {
    data: null,
    load() {
      let d = null;
      try { d = JSON.parse(localStorage.getItem(KEY) || "null"); } catch (e) {}
      if (!d || !d.vehicles) d = Store.defaults();
      d.settings = d.settings || {};
      Store.data = d; return d;
    },
    defaults() {
      const tacoma = { id: uid(), nickname: "Tacoma", year: 1996, model: "Tacoma", engine: "3rz", odometer: 0, vin: "" };
      const runner = { id: uid(), nickname: "4Runner", year: 2000, model: "4Runner", engine: "5vz", odometer: 0, vin: "" };
      return { vehicles: [tacoma, runner], records: [], scans: [], active_id: tacoma.id,
        settings: { units: "imperial", protocol: "0", ai_key: "", ai_model: "claude-sonnet-4-5", ai_tool: "web_search_20250305" } };
    },
    save() { try { localStorage.setItem(KEY, JSON.stringify(Store.data)); } catch (e) {} },
    active() { return Store.data.vehicles.find(v => v.id === Store.data.active_id) || Store.data.vehicles[0]; },
    setActive(id) { Store.data.active_id = id; Store.save(); },
    addVehicle() { const v = { id: uid(), nickname: "New vehicle", year: 2000, model: "", engine: "3rz", odometer: 0, vin: "" }; Store.data.vehicles.push(v); Store.data.active_id = v.id; Store.save(); },
    removeVehicle(id) { if (Store.data.vehicles.length <= 1) return; Store.data.vehicles = Store.data.vehicles.filter(v => v.id !== id); Store.data.records = Store.data.records.filter(r => r.vehicle_id !== id); Store.data.scans = Store.data.scans.filter(s => s.vehicle_id !== id); if (Store.data.active_id === id) Store.data.active_id = Store.data.vehicles[0].id; Store.save(); },
    updateVehicle(id, fields) { const v = Store.data.vehicles.find(x => x.id === id); if (!v) return; ["nickname", "year", "model", "engine", "odometer", "vin"].forEach(k => { if (k in fields) v[k] = fields[k]; }); Store.save(); },
    records(id) { return Store.data.records.filter(r => r.vehicle_id === id); },
    addRecord(id, item_id, odometer) { Store.data.records.push({ id: uid(), vehicle_id: id, item_id, date: new Date().toISOString(), odometer }); Store.save(); },
    addScan(id, stored, pending) { Store.data.scans.push({ id: uid(), vehicle_id: id, date: new Date().toISOString(), stored, pending }); Store.data.scans = Store.data.scans.slice(-100); Store.save(); },
    scans(id) { return Store.data.scans.filter(s => s.vehicle_id === id).sort((a, b) => b.date.localeCompare(a.date)).slice(0, 10); },
    settings() { return Store.data.settings; },
    saveSettings(f) { Object.assign(Store.data.settings, f); Store.save(); },
  };

  // ---- app state ------------------------------------------------------
  const S = { svc: null, transport: null, demo: false, connected: false,
    pollPids: YH.DEFAULT_LIVE.slice(), hist: {}, pollTimer: null, voltage: null,
    lastCodes: null, selectedCode: null, recording: false, recRows: [], recStart: 0, frameTimes: [] };

  function imperial() { return (Store.settings().units || "imperial") === "imperial"; }
  function toast(t) { const el = $("#toast"); el.textContent = t; el.classList.remove("hidden"); clearTimeout(toast._t); toast._t = setTimeout(() => el.classList.add("hidden"), 4200); }

  // ---- nav ------------------------------------------------------------
  function show(v) {
    $$(".view").forEach(s => s.classList.toggle("active", s.id === "v-" + v));
    $$("[data-tab]").forEach(b => b.classList.toggle("active", b.dataset.tab === v));
    if (v === "dashboard" && S.connected) startPolling(); else stopPolling();
    if (v === "garage") renderGarage();
    if (v === "settings") renderSettings();
  }

  // ---- connect --------------------------------------------------------
  function setConn(on) {
    S.connected = on;
    $("#connDot").className = "dot2 " + (on ? "on" : "off");
    $("#connLabel").textContent = on ? (S.demo ? "Demo truck" : "Connected") : "Not connected";
    ["dashboard", "codes", "health"].forEach(v => { const b = $(`[data-tab="${v}"]`); if (b) b.classList.toggle("locked", !on); });
  }
  function status(t) { $("#connStatus").textContent = t; }

  async function doConnect(demo) {
    stopPolling();
    const proto = $("#protoSel").value;
    try {
      if (demo) { S.demo = true; S.transport = new YH.SimTransport(); }
      else {
        if (!YH.BLETransport.supported()) { status("This browser has no Web Bluetooth. On iPhone/iPad, open this page in the Bluefy browser."); toast("Open in Bluefy for Bluetooth on iOS"); return; }
        status("Opening the Bluetooth chooser..."); S.demo = false;
        const t = new YH.BLETransport();
        t.onDisconnect = () => { if (!S.demo) { stopPolling(); setConn(false); status("The adapter disconnected."); } };
        await t.connect(); S.transport = t;
      }
      S.svc = new YH.OBDService(S.transport);
      status("Talking to the vehicle (older Toyotas can take 10-30 seconds)...");
      await S.svc.initialize(proto);
      status("Reading supported data...");
      await S.svc.loadSupportedPIDs();
      const vin = await S.svc.readVIN(); if (vin) S.svc.vin = vin;
      S.voltage = await S.svc.readVoltage();
      if (S.svc.supported.size) S.pollPids = S.pollPids.filter(p => S.svc.supported.has(p));
      setConn(true);
      renderLink();
      status(S.demo ? "Connected to the demo truck." : "Connected.");
      show("dashboard");
    } catch (e) {
      status("Couldn't connect: " + (e.message || e));
      if (S.transport) { try { await S.transport.disconnect(); } catch (x) {} }
      S.transport = null; S.svc = null; setConn(false);
    }
  }
  async function doDisconnect() { stopPolling(); if (S.transport) { try { await S.transport.disconnect(); } catch (e) {} } S.transport = null; S.svc = null; S.demo = false; setConn(false); status("Disconnected."); $("#linkInfo").classList.add("hidden"); }

  function renderLink() {
    $("#linkInfo").classList.remove("hidden");
    const rows = [["Protocol", S.svc.protocolName || "-"], ["Supported data items", S.svc.supported.size],
      ["VIN", S.svc.vin || "Not reported (normal for these years)"], ["Mode", S.demo ? "Demo" : "Live adapter"]];
    $("#linkTable").innerHTML = rows.map(r => `<div class="kv"><span>${r[0]}</span><span>${esc(String(r[1]))}</span></div>`).join("");
  }

  // ---- dashboard / live ----------------------------------------------
  function startPolling() {
    stopPolling();
    if (!S.connected) return;
    let tick = 0, busyGuard = false;
    const order = () => S.svc.supported.size ? S.pollPids.filter(p => S.svc.supported.has(p)) : S.pollPids;
    const loop = async () => {
      if (busyGuard || !S.connected) return;
      busyGuard = true;
      try {
        const now = performance.now(); S.frameTimes.push(now); if (S.frameTimes.length > 15) S.frameTimes.shift();
        const vals = {};
        for (const pid of order()) { if (!S.connected) break; const v = await S.svc.read(pid); if (v != null) { vals[pid] = v; push(pid, v); } }
        tick++;
        if (tick % 4 === 0) { const volt = await S.svc.readVoltage(); if (volt != null) { S.voltage = volt; push(-1, volt); } }
        if (S.frameTimes.length > 1) { const dt = (now - S.frameTimes[0]) / 1000 / (S.frameTimes.length - 1); $("#pollRate").textContent = dt > 0 ? "~" + (1 / dt).toFixed(1) + " updates/sec" : ""; }
        if (S.recording) { const row = { t: Date.now() - S.recStart, v: Object.assign({}, vals) }; S.recRows.push(row); }
        renderGauges(vals);
      } catch (e) {} finally { busyGuard = false; }
    };
    S.pollTimer = setInterval(loop, 140); loop();
  }
  function stopPolling() { if (S.pollTimer) { clearInterval(S.pollTimer); S.pollTimer = null; } }
  function push(pid, v) { (S.hist[pid] = S.hist[pid] || []).push(v); if (S.hist[pid].length > 60) S.hist[pid].shift(); }

  function renderGauges(vals) {
    const grid = $("#gauges");
    const items = [];
    if (S.voltage != null) items.push({ id: -1, name: "Battery", unit: "V", val: S.voltage });
    (S.svc.supported.size ? S.pollPids.filter(p => S.svc.supported.has(p)) : S.pollPids).forEach(pid => {
      const d = YH.PID_BY_ID[pid]; if (!d) return;
      const val = vals[pid] != null ? vals[pid] : (S.hist[pid] ? S.hist[pid][S.hist[pid].length - 1] : null);
      items.push({ id: pid, name: d.short, unit: d.unit, val });
    });
    if (grid.childElementCount !== items.length) grid.innerHTML = items.map(it =>
      `<div class="gauge"><div class="gn">${esc(it.name)}</div><div><span class="gv" id="gv${it.id}">--</span><span class="gu" id="gu${it.id}"></span></div><canvas id="gc${it.id}" width="300" height="56"></canvas></div>`).join("");
    items.forEach(it => {
      const vEl = $("#gv" + it.id); if (!vEl) return;
      if (it.val == null) { vEl.textContent = "--"; return; }
      const [n, u] = YH.Units.display(it.val, it.unit, imperial()); vEl.textContent = n; $("#gu" + it.id).textContent = u;
      spark("gc" + it.id, (S.hist[it.id] || []).map(v => YH.Units.convert(v, it.unit, imperial())[0]));
    });
  }
  function spark(id, data) {
    const c = document.getElementById(id); if (!c) return; const x = c.getContext("2d"), W = c.width, H = c.height;
    x.clearRect(0, 0, W, H); if (data.length < 2) return;
    let lo = Math.min(...data), hi = Math.max(...data); if (hi - lo < 1e-6) { hi += 1; lo -= 1; } const p = (hi - lo) * .15; lo -= p; hi += p;
    x.beginPath(); data.forEach((v, i) => { const px = i / (data.length - 1) * W, py = H - (v - lo) / (hi - lo) * H; i ? x.lineTo(px, py) : x.moveTo(px, py); });
    x.strokeStyle = "#ff8a3d"; x.lineWidth = 2; x.lineJoin = "round"; x.stroke();
    x.lineTo(W, H); x.lineTo(0, H); x.closePath(); x.fillStyle = "rgba(255,138,61,.10)"; x.fill();
  }

  // gauge picker
  function openPicker() {
    const sup = S.svc ? S.svc.supported : new Set();
    $("#pickerBody").innerHTML = YH.PID_LIST.filter(d => !sup.size || sup.has(d.id)).map(d =>
      `<label><input type="checkbox" value="${d.id}" ${S.pollPids.includes(d.id) ? "checked" : ""}> ${esc(d.name)}</label>`).join("");
    $("#picker").classList.remove("hidden");
  }

  // recording
  function toggleRecord() {
    S.recording = !S.recording; $("#btnRecord").textContent = S.recording ? "Stop & export" : "Record";
    if (S.recording) { S.recRows = []; S.recStart = Date.now(); toast("Recording. Tap again to download CSV."); }
    else {
      if (!S.recRows.length) { toast("No data recorded."); return; }
      const pids = S.pollPids.slice();
      let csv = "seconds," + pids.map(p => { const d = YH.PID_BY_ID[p]; return d ? d.short : p; }).join(",") + "\n";
      S.recRows.forEach(r => { csv += [(r.t / 1000).toFixed(1)].concat(pids.map(p => r.v[p] != null ? r.v[p].toFixed(2) : "")).join(",") + "\n"; });
      const a = document.createElement("a"); a.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" })); a.download = "yota-health-log.csv"; a.click();
    }
  }

  // ---- codes ----------------------------------------------------------
  async function scanCodes() {
    if (!S.connected) return; stopPolling();
    $("#codesStatus").textContent = "Scanning...";
    try {
      const stored = await S.svc.readDTCs(0x03), pending = await S.svc.readDTCs(0x07);
      let permanent = []; try { permanent = await S.svc.readDTCs(0x0A); } catch (e) {}
      const engine = Store.active().engine;
      const pack = cs => cs.map(c => YH.dtcInfo(c, engine));
      S.lastCodes = { stored: pack(stored), pending: pack(pending), permanent: pack(permanent) };
      Store.addScan(Store.active().id, stored, pending);
      renderCodes();
      $("#btnClear").disabled = !(stored.length || pending.length);
      $("#codesStatus").textContent = `Scan complete - ${stored.length} stored, ${pending.length} pending.`;
    } catch (e) { $("#codesStatus").textContent = "Error: " + (e.message || e); }
  }
  function renderCodes() {
    const m = S.lastCodes; if (!m) return;
    const groups = [["Stored codes (confirmed)", m.stored], ["Pending codes", m.pending]];
    if (m.permanent.length) groups.push(["Permanent codes", m.permanent]);
    $("#codeLists").innerHTML = groups.map(([title, list]) =>
      `<div class="grp">${title}</div>` + (list.length ? list.map(info =>
        `<div class="crow" data-code="${info.code}"><span class="dot s${info.severity}"></span><div style="flex:1"><div class="ccode">${info.code}</div><div class="ctitle">${esc(info.title)}</div></div><span class="muted">&rsaquo;</span></div>`).join("")
        : `<div class="goodline">None</div>`)).join("");
    $$("#codeLists .crow").forEach(r => r.addEventListener("click", () => openCode(r.dataset.code)));
  }
  function findInfo(code) { const m = S.lastCodes || {}; for (const g of ["stored", "pending", "permanent"]) if (m[g]) { const f = m[g].find(x => x.code === code); if (f) return f; } return null; }
  function openCode(code) {
    S.selectedCode = code; const info = findInfo(code); if (!info) return;
    const aiReady = !!Store.settings().ai_key;
    $("#codesMain").style.display = "none"; const d = $("#codeDetail"); d.style.display = "block";
    d.innerHTML = `<button class="back" id="codeBack">&lsaquo; Back to codes</button>
      <div class="card"><div style="display:flex;align-items:center;gap:10px"><span class="ccode" style="font-size:22px">${info.code}</span><span class="sevbadge t${info.severity}">${YH.SEV_LABEL[info.severity]}</span></div>
      <div style="font-weight:600;margin-top:6px">${esc(info.title)}</div>
      <div class="drive"><strong>Can I keep driving?</strong><br>${esc(info.drive)}</div>
      <div class="grp" style="margin-top:0">Most likely causes</div><ul class="causes">${info.causes.map(c => `<li>${esc(c)}</li>`).join("")}</ul>
      <div class="grp">What to do, in order</div><ol class="fixes">${info.fixes.map(f => `<li><span>${esc(f)}</span></li>`).join("")}</ol>
      ${info.toyota ? `<div class="toyota"><strong>Toyota note:</strong> ${esc(info.toyota)}</div>` : ""}
      <div class="aibox"><button class="btn ${aiReady ? "" : "ghost"}" id="btnAI">${aiReady ? "Research with AI" : "AI research (add key in Settings)"}</button><div id="aiOut"></div></div></div>`;
    $("#codeBack").addEventListener("click", () => { d.style.display = "none"; $("#codesMain").style.display = "block"; });
    $("#btnAI").addEventListener("click", () => { if (!aiReady) { show("settings"); return; } researchCode(code, info); });
  }
  async function clearCodes() {
    if (!confirm("Clear all codes? This also erases freeze-frame data and resets emissions monitors. Write the codes down first.")) return;
    try { const ok = await S.svc.clearDTCs(); toast(ok ? "Codes cleared. Drive and re-scan." : "ECU didn't confirm. Try key ON, engine off."); if (ok) scanCodes(); } catch (e) { toast(e.message || e); }
  }
  async function showFreeze() {
    if (!S.connected) return; stopPolling(); const p = $("#extraPanel"); p.innerHTML = `<div class="card"><h2>Freeze frame</h2><p class="muted">Reading...</p></div>`;
    const data = await S.svc.freezeFrame();
    if (!data || !data.dtc) { p.innerHTML = `<div class="card"><h2>Freeze frame</h2><p class="muted">No freeze-frame data stored.</p></div>`; return; }
    const rows = data.values.map(v => { const [cv, cu] = YH.Units.convert(v.value, v.unit, imperial()); return `<div class="kv"><span>${esc(v.name)}</span><span>${YH.Units.fmt(cv, cu)} ${cu}</span></div>`; }).join("");
    p.innerHTML = `<div class="card"><h2>Freeze frame - triggered by ${data.dtc}</h2><p class="muted">Conditions captured when the fault set.</p>${rows}</div>`;
  }
  async function showReadiness() {
    if (!S.connected) return; stopPolling(); const p = $("#extraPanel"); p.innerHTML = `<div class="card"><h2>Readiness</h2><p class="muted">Reading...</p></div>`;
    const data = await S.svc.readiness();
    if (!data) { p.innerHTML = `<div class="card"><h2>Readiness</h2><p class="muted">This ECU didn't report monitor status.</p></div>`; return; }
    const mons = data.monitors.filter(m => m.supported).map(m => `<div class="kv"><span>${esc(m.name)}</span><span style="color:${m.complete ? "var(--green)" : "var(--orange)"}">${m.complete ? "Ready" : "Not ready"}</span></div>`).join("");
    p.innerHTML = `<div class="card"><h2>Emissions readiness</h2><p class="muted">Check-engine light: ${data.mil_on ? "ON" : "Off"} - stored codes: ${data.dtc_count}</p>${mons}<p class="hint">Monitors reset after codes are cleared or the battery is disconnected; a mix of city and highway driving completes them.</p></div>`;
  }

  // ---- AI research ----------------------------------------------------
  async function researchCode(code, info) {
    const st = Store.settings(); const v = Store.active();
    $("#aiOut").innerHTML = `<div class="aiout">Searching the web and writing a guide... up to a minute.</div>`;
    try {
      const prompt = `I have a ${v.year} Toyota ${v.model} with the ${YH.ENGINES[v.engine] ? YH.ENGINES[v.engine].label : v.engine} engine showing OBD-II code ${code} (${info.title}).\n\nSearch the web for how owners and mechanics diagnose and fix this specific code on this generation of Toyota truck. Prefer reputable sources: Toyota forums (YotaTech, Tacoma World, T4R.org, IH8MUD), repair databases, and well-regarded mechanic YouTube channels.\n\nWrite a practical guide: 1) what this code means on this engine, 2) most likely causes for THIS truck (most common first), 3) step-by-step diagnosis (cheapest/most likely first), 4) typical DIY vs shop cost, 5) specific parts owners recommend. Keep it concise and cite sources inline. Include a helpful YouTube link if you find one.`;
      const res = await fetch("https://api.anthropic.com/v1/messages", {
        method: "POST",
        headers: { "content-type": "application/json", "x-api-key": st.ai_key, "anthropic-version": "2023-06-01", "anthropic-dangerous-direct-browser-access": "true" },
        body: JSON.stringify({ model: st.ai_model || "claude-sonnet-4-5", max_tokens: 2048, messages: [{ role: "user", content: prompt }], tools: [{ type: st.ai_tool || "web_search_20250305", name: "web_search", max_uses: 5 }] }),
      });
      const payload = await res.json();
      if (!res.ok) { $("#aiOut").innerHTML = `<div class="aiout">${esc((payload.error && payload.error.message) || ("HTTP " + res.status))}</div>`; return; }
      let text = "", cites = [], seen = new Set();
      for (const b of payload.content || []) if (b.type === "text") { text += b.text || ""; for (const c of b.citations || []) if (c.url && !seen.has(c.url)) { seen.add(c.url); cites.push({ title: c.title || c.url, url: c.url }); } }
      if (!text.trim()) { $("#aiOut").innerHTML = `<div class="aiout">The model returned no text. Try again.</div>`; return; }
      let html = `<div class="aiout">${esc(text)}</div>`;
      if (cites.length) html += `<div class="aicites"><strong>Sources</strong>${cites.map(c => `<a href="${esc(c.url)}" target="_blank" rel="noopener">${esc(c.title)}</a>`).join("")}</div>`;
      $("#aiOut").innerHTML = html;
    } catch (e) { $("#aiOut").innerHTML = `<div class="aiout">Network error reaching the Anthropic API: ${esc(e.message || e)}. (If you're in Bluefy, check that outbound requests are allowed.)</div>`; }
  }

  // ---- health ---------------------------------------------------------
  async function runHealth() {
    if (!S.connected) return; stopPolling();
    $("#hprog").classList.remove("hidden"); $("#hbar").style.width = "0%"; $("#healthResult").innerHTML = "";
    const col = await S.svc.runHealthCheck(45000, p => { $("#hbar").style.width = (p * 100).toFixed(0) + "%"; });
    $("#hprog").classList.add("hidden");
    if (col.totalSamples === 0) { toast("No sensor data came back. Check the connection."); return; }
    const stored = await S.svc.readDTCs(0x03).catch(() => []), pending = await S.svc.readDTCs(0x07).catch(() => []);
    const readiness = await S.svc.readiness().catch(() => null);
    const v = Store.active(); const maint = YH.maintenanceStatus(v.engine, v.odometer | 0, Store.records(v.id));
    const rep = YH.Health.evaluate(col, stored, pending, readiness, v.engine, maint, Store.records(v.id).length > 0, imperial());
    renderHealth(rep);
  }
  function ring(score) { const color = score >= 85 ? "var(--green)" : score >= 60 ? "var(--orange)" : "var(--red)"; const r = 42, c = 2 * Math.PI * r, off = c * (1 - score / 100);
    return `<svg width="96" height="96" viewBox="0 0 96 96"><circle cx="48" cy="48" r="${r}" fill="none" stroke="var(--panel2)" stroke-width="8"/><circle cx="48" cy="48" r="${r}" fill="none" stroke="${color}" stroke-width="8" stroke-linecap="round" stroke-dasharray="${c}" stroke-dashoffset="${off}" transform="rotate(-90 48 48)"/><text x="48" y="48" text-anchor="middle" dominant-baseline="central" font-size="24" font-weight="700" fill="var(--text)">${score}</text></svg>`; }
  function fRow(f) { const dot = f.good ? `<span class="dot" style="background:var(--green)"></span>` : `<span class="dot s${f.severity}"></span>`;
    return `<div class="finding"><div class="fhead">${dot}${esc(f.title)}</div>${f.detail ? `<div class="fdetail">${esc(f.detail)}</div>` : ""}${!f.good && f.action ? `<div class="faction"><strong>Next step:</strong> ${esc(f.action)}</div>` : ""}</div>`; }
  function renderHealth(rep) {
    const probs = rep.findings.filter(f => !f.good), goods = rep.findings.filter(f => f.good);
    const title = rep.score >= 85 ? "Healthy" : rep.score >= 60 ? "Some issues to address" : "Needs attention soon";
    let h = `<div class="card scorecard">${ring(rep.score)}<div><div style="font-size:17px;font-weight:700">${title}</div><div class="muted">${rep.sample_count} readings${rep.warmed_up ? "" : " - engine not fully warm"}</div></div></div>`;
    if (probs.length) h += `<div class="seclabel">Needs attention</div>` + probs.map(fRow).join("");
    if (goods.length) h += `<div class="seclabel">Looks good</div>` + goods.map(fRow).join("");
    $("#healthResult").innerHTML = h;
  }

  // ---- garage ---------------------------------------------------------
  function renderGarage() {
    const d = Store.data;
    $("#vtabs").innerHTML = d.vehicles.map(v => `<button class="${v.id === d.active_id ? "active" : ""}" data-vid="${v.id}">${esc(v.nickname)}</button>`).join("");
    $$("#vtabs [data-vid]").forEach(b => b.addEventListener("click", () => { Store.setActive(b.dataset.vid); renderGarage(); }));
    const v = Store.active();
    $("#vinfo").innerHTML = `
      <label class="field"><span>Nickname</span><input id="vfNick" value="${esc(v.nickname)}"></label>
      <div style="display:flex;gap:10px"><label class="field" style="flex:1"><span>Year</span><input id="vfYear" type="number" value="${v.year}"></label>
      <label class="field" style="flex:2"><span>Model</span><input id="vfModel" value="${esc(v.model || "")}" placeholder="Tacoma, 4Runner, Tundra..."></label></div>
      <label class="field"><span>Engine</span><select id="vfEngine">${Object.entries(YH.ENGINES).map(([k, e]) => `<option value="${k}" ${k === v.engine ? "selected" : ""}>${esc(e.label)}</option>`).join("")}</select></label>
      <label class="field"><span>Odometer (mi)</span><input id="vfOdo" type="number" value="${v.odometer}"></label>
      ${v.odometer === 0 ? `<p class="hint" style="color:var(--orange)">Enter the odometer so maintenance reminders work. These trucks don't report mileage over OBD.</p>` : ""}
      <div class="rowbtns"><button class="btn" id="vfSave">Save</button><button class="btn danger" id="vfRemove" ${d.vehicles.length <= 1 ? "disabled" : ""}>Remove</button></div>`;
    $("#vfSave").addEventListener("click", () => { Store.updateVehicle(v.id, { nickname: $("#vfNick").value, year: parseInt($("#vfYear").value || "0", 10), model: $("#vfModel").value.trim(), engine: $("#vfEngine").value, odometer: parseInt($("#vfOdo").value || "0", 10) }); renderGarage(); toast("Saved."); });
    const rm = $("#vfRemove"); if (rm) rm.addEventListener("click", () => { if (confirm(`Remove ${v.nickname}? Its log and scan history will be deleted.`)) { Store.removeVehicle(v.id); renderGarage(); } });
    const maint = YH.maintenanceStatus(v.engine, v.odometer | 0, Store.records(v.id));
    $("#maint").innerHTML = maint.map(m => `<div class="mrow"><div><div class="mname">${esc(m.name)}</div><div class="msub">${esc(maintSub(m))}</div></div><div style="display:flex;gap:9px;align-items:center"><span class="pill p-${m.state}">${m.state.toUpperCase()}</span><button class="btn ghost small" data-item="${m.id}">Done</button></div></div>`).join("");
    $$("#maint [data-item]").forEach(b => b.addEventListener("click", () => { Store.addRecord(v.id, b.dataset.item, v.odometer | 0); renderGarage(); toast("Logged."); }));
    $("#issues").innerHTML = YH.knownIssues(v.engine, v.model).map(i => `<details class="issue"><summary>${esc(i.title)}</summary><p>${esc(i.detail)}</p></details>`).join("");
    const sh = Store.scans(v.id);
    $("#scanHistory").innerHTML = sh.length ? sh.map(s => { const codes = (s.stored || []).concat((s.pending || []).map(c => c + " (pending)")); return `<div class="scanitem"><div class="sdate">${new Date(s.date).toLocaleString()}</div><div class="scodes">${codes.length ? esc(codes.join(", ")) : "No codes"}</div></div>`; }).join("") : `<p class="muted">No scans yet.</p>`;
  }
  function maintSub(m) {
    if (!m.last) { const parts = []; if (m.miles) parts.push("every " + m.miles.toLocaleString() + " mi"); if (m.months) parts.push("every " + m.months + " months"); return "Interval: " + parts.join(" or ") + ". Tap Done if done recently."; }
    const parts = ["Last: " + new Date(m.last.date).toLocaleDateString() + " at " + Number(m.last.odometer).toLocaleString() + " mi"];
    if (m.miles_left != null) parts.push(m.miles_left >= 0 ? m.miles_left.toLocaleString() + " mi left" : (-m.miles_left).toLocaleString() + " mi over");
    if (m.months_left != null) parts.push(m.months_left >= 0 ? m.months_left + " mo left" : (-m.months_left) + " mo over");
    return parts.join(" - ");
  }

  // ---- settings -------------------------------------------------------
  function renderSettings() {
    const s = Store.settings();
    $("#unitsSel").value = s.units || "imperial";
    $("#protoSel2").value = s.protocol || "0";
    $("#aiModel").value = s.ai_model || "";
    $("#aiTool").value = s.ai_tool || "";
    $("#aiKeyState").textContent = s.ai_key ? "A key is saved on this device." : "No key saved - AI research is off.";
    $("#tips").innerHTML = YH.TIPS.map(t => `<li>${esc(t)}</li>`).join("");
  }

  // ---- boot -----------------------------------------------------------
  function boot() {
    Store.load();
    // nav
    $$("[data-tab]").forEach(b => b.addEventListener("click", () => { if (b.classList.contains("locked")) { toast("Connect first (Connect tab)."); return; } show(b.dataset.tab); }));
    $("#btnConnect").addEventListener("click", () => doConnect(false));
    $("#btnDemo").addEventListener("click", () => doConnect(true));
    $("#btnDisconnect").addEventListener("click", doDisconnect);
    $("#btnScan").addEventListener("click", scanCodes);
    $("#btnClear").addEventListener("click", clearCodes);
    $("#btnFreeze").addEventListener("click", showFreeze);
    $("#btnReadiness").addEventListener("click", showReadiness);
    $("#btnHealth").addEventListener("click", runHealth);
    $("#btnGauges").addEventListener("click", openPicker);
    $("#btnRecord").addEventListener("click", toggleRecord);
    $("#pickDone").addEventListener("click", () => { S.pollPids = $$("#pickerBody input:checked").map(i => parseInt(i.value, 10)); $("#picker").classList.add("hidden"); $("#gauges").innerHTML = ""; if (S.connected) startPolling(); });
    $("#pickCancel").addEventListener("click", () => $("#picker").classList.add("hidden"));
    $("#btnAddVehicle").addEventListener("click", () => { Store.addVehicle(); renderGarage(); });
    $("#unitsSel").addEventListener("change", () => { Store.saveSettings({ units: $("#unitsSel").value }); });
    $("#protoSel2").addEventListener("change", () => { Store.saveSettings({ protocol: $("#protoSel2").value }); $("#protoSel").value = $("#protoSel2").value; });
    $("#btnSaveAI").addEventListener("click", () => { const f = { ai_model: $("#aiModel").value.trim(), ai_tool: $("#aiTool").value.trim() }; if ($("#aiKey").value) f.ai_key = $("#aiKey").value; Store.saveSettings(f); $("#aiKey").value = ""; renderSettings(); toast("Settings saved."); });
    $("#btnClearKey").addEventListener("click", () => { Store.saveSettings({ ai_key: "" }); renderSettings(); toast("API key removed."); });
    // sync protocol selects
    $("#protoSel").value = Store.settings().protocol || "0";
    if (!YH.BLETransport.supported()) $("#btEnv").classList.remove("hidden");
    setConn(false); renderSettings();
    show("connect");
  }
  document.addEventListener("DOMContentLoaded", boot);
})(window.YH);
