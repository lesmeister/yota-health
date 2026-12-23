"use strict";
// Yota Health dashboard. Vanilla JS, no external deps (runs offline in a garage).

const S = {
  ws: null, connected: false, demo: false, state: null,
  pollPids: [0x0C, 0x0D, 0x05, 0x04, 0x11, 0x06, 0x07, 0x14, 0x10, 0x0B, 0x0F, 0x0E],
  history: {}, recording: false, lastFrame: 0, frameTimes: [], selectedCode: null,
};
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => Array.from(r.querySelectorAll(s));
const SEV_LABEL = ["Info", "Minor", "Moderate", "Severe"];

// ---- websocket -------------------------------------------------------------
function connectWS() {
  const url = (location.protocol === "https:" ? "wss://" : "ws://") + location.host + "/ws";
  const ws = new WebSocket(url);
  S.ws = ws;
  ws.onmessage = (e) => { try { handle(JSON.parse(e.data)); } catch (_) {} };
  ws.onclose = () => { setConn(false); setTimeout(connectWS, 1500); };
}
function send(obj) { if (S.ws && S.ws.readyState === 1) S.ws.send(JSON.stringify(obj)); }

function handle(m) {
  switch (m.type) {
    case "state": S.state = m.state; renderState(); break;
    case "status": setStatus(m.text); break;
    case "devices": renderDevices(m.devices, m.error); break;
    case "connected": onConnected(m.info); break;
    case "connect_failed": setStatus("Couldn't connect: " + m.error); toast(m.error); break;
    case "disconnected": setConn(false); setStatus("Disconnected."); break;
    case "live": onLive(m); break;
    case "codes": renderCodes(m); break;
    case "cleared": onCleared(m.ok); break;
    case "freeze": renderFreeze(m.data); break;
    case "readiness": renderReadiness(m.data); break;
    case "health_progress": setHealthProgress(m.value); break;
    case "health": renderHealth(m.report); break;
    case "research_start": onResearchStart(m.code); break;
    case "research": onResearch(m); break;
    case "dtc_info": break;
    case "error": toast(m.text); break;
  }
}

// ---- helpers ---------------------------------------------------------------
function toast(t) { const el = $("#toast"); el.textContent = t; el.classList.remove("hidden");
  clearTimeout(toast._t); toast._t = setTimeout(() => el.classList.add("hidden"), 4000); }
function imperial() { return !S.state || (S.state.settings.units || "imperial") === "imperial"; }
function pidDef(id) { return (S.state.pid_catalog || []).find(p => p.id === id); }
function engineLabel(key) { return (S.state && S.state.engines[key]) || key; }

function convert(v, unit) {
  if (!imperial()) return [v, unit];
  if (unit === "°C") return [v * 9 / 5 + 32, "°F"];
  if (unit === "km/h") return [v * 0.621371, "mph"];
  if (unit === "km") return [v * 0.621371, "mi"];
  if (unit === "kPa") return [v * 0.145038, "psi"];
  return [v, unit];
}
function fmtNum(v, unit) {
  if (unit === "V") return v.toFixed(2);
  if (Math.abs(v) >= 100) return v.toFixed(0);
  return v.toFixed(1);
}

// ---- nav -------------------------------------------------------------------
$$(".nav-item").forEach(btn => btn.addEventListener("click", () => {
  if (btn.disabled) return;
  const v = btn.dataset.view;
  $$(".nav-item").forEach(b => b.classList.toggle("active", b === btn));
  $$(".view").forEach(s => s.classList.toggle("active", s.id === "view-" + v));
  if (v === "dashboard" && S.connected) send({ type: "live_start", pids: S.pollPids });
  else send({ type: "live_stop" });
}));
function goView(v) { const btn = $(`.nav-item[data-view="${v}"]`); if (btn) btn.click(); }

function setConn(on) {
  S.connected = on;
  $("#connPill").className = "conn-pill " + (on ? "on" : "off");
  $("#connText").textContent = on ? (S.demo ? "Demo truck" : "Connected") : "Not connected";
  ["dashboard", "codes", "health"].forEach(v => {
    const b = $(`.nav-item[data-view="${v}"]`); if (b) b.disabled = !on;
  });
  $("#btnClear").disabled = !on;
}
function setStatus(t) { $("#connStatus").textContent = t; $("#codesStatus").textContent = t; }

// ---- connect ---------------------------------------------------------------
$("#btnScan").addEventListener("click", () => {
  $("#deviceList").innerHTML = ""; send({ type: "scan_devices" });
});
$("#btnDemo").addEventListener("click", () => send({ type: "connect", demo: true, protocol: $("#protocolSel").value }));
$("#btnDisconnect").addEventListener("click", () => send({ type: "disconnect" }));

function renderDevices(devices, error) {
  const el = $("#deviceList");
  if (error) { setStatus("Scan error: " + error); return; }
  if (!devices.length) { el.innerHTML = `<p class="muted">No adapters found. Make sure it's plugged in, powered (key on), and paired in Windows Bluetooth settings.</p>`; return; }
  el.innerHTML = "";
  devices.forEach(d => {
    const row = document.createElement("div");
    row.className = "device";
    row.innerHTML = `<div><div class="d-name">${esc(d.name)}</div><div class="d-sub">Signal ${d.rssi} dBm</div></div>` +
      (d.likely_obd ? `<span class="badge">OBD</span>` : "");
    row.addEventListener("click", () => send({ type: "connect", address: d.address, name: d.name, protocol: $("#protocolSel").value }));
    el.appendChild(row);
  });
  setStatus("Select your adapter.");
}

function onConnected(info) {
  S.demo = info.demo; setConn(true);
  setStatus(info.demo ? "Connected to the demo truck." : "Connected.");
  $("#linkInfo").classList.remove("hidden");
  const rows = [
    ["Protocol", info.protocol || "-"],
    ["Supported data items", (info.supported || []).length],
    ["VIN", info.vin || "Not reported (normal for these years)"],
    ["Mode", info.demo ? "Demo" : "Live adapter"],
  ];
  $("#linkTable").innerHTML = rows.map(r => `<tr><td>${r[0]}</td><td>${esc(String(r[1]))}</td></tr>`).join("");
  if (info.supported && info.supported.length)
    S.pollPids = S.pollPids.filter(p => info.supported.includes(p));
  buildGaugePicker(info.supported || []);
  goView("dashboard");
}

// ---- dashboard / live ------------------------------------------------------
function onLive(m) {
  const now = performance.now();
  S.frameTimes.push(now); if (S.frameTimes.length > 20) S.frameTimes.shift();
  if (S.frameTimes.length > 1) {
    const dt = (now - S.frameTimes[0]) / 1000 / (S.frameTimes.length - 1);
    $("#pollRate").textContent = dt > 0 ? `~${(1 / dt).toFixed(1)} updates/sec` : "";
  }
  for (const [k, v] of Object.entries(m.values)) {
    const pid = parseInt(k, 10);
    (S.history[pid] = S.history[pid] || []).push(v);
    if (S.history[pid].length > 60) S.history[pid].shift();
  }
  if (m.voltage != null) { (S.history[-1] = S.history[-1] || []).push(m.voltage); if (S.history[-1].length > 60) S.history[-1].shift(); }
  renderGauges(m.values, m.voltage);
}

function renderGauges(values, voltage) {
  const grid = $("#gaugeGrid");
  const items = [];
  if (voltage != null || S.history[-1]) items.push({ id: -1, name: "Battery", short: "Battery", unit: "V", val: voltage });
  S.pollPids.forEach(pid => {
    const d = pidDef(pid); if (!d) return;
    const val = values[String(pid)] != null ? values[String(pid)] : (S.history[pid] ? S.history[pid].slice(-1)[0] : null);
    items.push({ id: pid, name: d.short, unit: d.unit, val });
  });
  if (grid.childElementCount !== items.length) grid.innerHTML = items.map(it => gaugeHTML(it)).join("");
  items.forEach(it => updateGauge(it));
}
function gaugeHTML(it) {
  return `<div class="gauge" data-g="${it.id}">
    <div class="g-name">${esc(it.name)}</div>
    <div><span class="g-val" id="gv${it.id}">--</span><span class="g-unit" id="gu${it.id}"></span></div>
    <canvas id="gc${it.id}" width="300" height="68"></canvas>
  </div>`;
}
function updateGauge(it) {
  const vEl = $("#gv" + it.id), uEl = $("#gu" + it.id);
  if (!vEl) return;
  if (it.val == null) { vEl.textContent = "--"; return; }
  const [cv, cu] = convert(it.val, it.unit);
  vEl.textContent = fmtNum(cv, cu); uEl.textContent = cu;
  drawSpark("gc" + it.id, S.history[it.id] || [], it.unit);
}
function drawSpark(id, data, unit) {
  const c = document.getElementById(id); if (!c) return;
  const ctx = c.getContext("2d"), W = c.width, H = c.height;
  ctx.clearRect(0, 0, W, H);
  if (data.length < 2) return;
  const conv = data.map(v => convert(v, unit)[0]);
  let lo = Math.min(...conv), hi = Math.max(...conv);
  if (hi - lo < 1e-6) { hi += 1; lo -= 1; }
  const pad = (hi - lo) * 0.12; lo -= pad; hi += pad;
  ctx.beginPath();
  conv.forEach((v, i) => {
    const x = (i / (conv.length - 1)) * W, y = H - ((v - lo) / (hi - lo)) * H;
    i ? ctx.lineTo(x, y) : ctx.moveTo(x, y);
  });
  ctx.strokeStyle = "#ff8a3d"; ctx.lineWidth = 2; ctx.lineJoin = "round"; ctx.stroke();
  ctx.lineTo(W, H); ctx.lineTo(0, H); ctx.closePath();
  ctx.fillStyle = "rgba(255,138,61,.10)"; ctx.fill();
}

$("#btnRecord").addEventListener("click", () => {
  S.recording = !S.recording;
  $("#btnRecord").textContent = S.recording ? "Recording..." : "Record";
  if (S.recording) { S.recordRows = []; S.recordStart = Date.now(); toast("Recording live data. Click again to export CSV."); }
  else exportCSV();
});
function exportCSV() {
  if (!S.recordRows || !S.recordRows.length) { toast("No data recorded."); return; }
  const pidsIn = S.pollPids.slice();
  let csv = "seconds," + pidsIn.map(p => { const d = pidDef(p); return d ? d.short : p; }).join(",") + "\n";
  S.recordRows.forEach(r => {
    csv += [(r.t / 1000).toFixed(1)].concat(pidsIn.map(p => r.v[p] != null ? r.v[p].toFixed(2) : "")).join(",") + "\n";
  });
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([csv], { type: "text/csv" }));
  a.download = "yota-health-log.csv"; a.click();
}

$("#btnGauges").addEventListener("click", () => $("#gaugePicker").classList.toggle("hidden"));
function buildGaugePicker(supported) {
  const list = (S.state.pid_catalog || []).filter(d => !supported.length || supported.includes(d.id));
  $("#gaugePicker").innerHTML = `<div class="pbox"><h2>Choose gauges</h2>` +
    list.map(d => `<label class="${supported.length && !supported.includes(d.id) ? "off" : ""}">
      <input type="checkbox" value="${d.id}" ${S.pollPids.includes(d.id) ? "checked" : ""}> ${esc(d.name)}</label>`).join("") +
    `<div class="row-btns"><button class="btn" id="pickDone">Done</button></div></div>`;
  $("#pickDone").addEventListener("click", () => {
    S.pollPids = $$("#gaugePicker input:checked").map(i => parseInt(i.value, 10));
    $("#gaugePicker").classList.add("hidden");
    $("#gaugeGrid").innerHTML = "";
    if (S.connected) send({ type: "live_start", pids: S.pollPids });
  });
}

// ---- codes -----------------------------------------------------------------
$("#btnScanCodes").addEventListener("click", () => { send({ type: "live_stop" }); send({ type: "scan_codes" }); $("#codesStatus").textContent = "Scanning..."; });
$("#btnClear").addEventListener("click", () => {
  if (confirm("Clear all codes? This also erases freeze-frame data and resets emissions monitors. Write the codes down first.")) send({ type: "clear_codes" });
});
$("#btnFreeze").addEventListener("click", () => send({ type: "freeze" }));
$("#btnReadiness").addEventListener("click", () => send({ type: "readiness" }));

function renderCodes(m) {
  S.lastCodes = m;
  const groups = [["Stored codes (confirmed)", m.stored], ["Pending codes", m.pending]];
  if (m.permanent && m.permanent.length) groups.push(["Permanent codes", m.permanent]);
  let html = "";
  groups.forEach(([title, list]) => {
    html += `<div class="code-group"><h3>${title}</h3>`;
    if (!list.length) html += `<div class="good-line">${check()} None</div>`;
    else list.forEach(info => { html += codeRow(info); });
    html += `</div>`;
  });
  $("#codeLists").innerHTML = html;
  $("#codesStatus").textContent = `Scan complete - ${m.stored.length} stored, ${m.pending.length} pending.`;
  $$(".code-row").forEach(r => r.addEventListener("click", () => showCodeDetail(r.dataset.code)));
}
function codeRow(info) {
  return `<div class="code-row" data-code="${info.code}">
    <span class="sev sev-${info.severity}"></span>
    <div style="flex:1"><div class="c-code">${info.code}</div><div class="c-title">${esc(info.title)}</div></div>
  </div>`;
}
function findCodeInfo(code) {
  const m = S.lastCodes || {};
  for (const g of ["stored", "pending", "permanent"]) if (m[g]) { const f = m[g].find(x => x.code === code); if (f) return f; }
  return null;
}
function showCodeDetail(code) {
  S.selectedCode = code;
  $$(".code-row").forEach(r => r.classList.toggle("sel", r.dataset.code === code));
  const info = findCodeInfo(code); if (!info) return;
  const d = $("#codeDetail"); d.className = "card detail";
  const aiReady = S.state && S.state.settings.ai_api_key_set;
  d.innerHTML = `
    <h2>${info.code}<span class="sev-badge sev-${info.severity}" style="background:rgba(255,255,255,.07)">
      <span class="sev-text-${info.severity}">${SEV_LABEL[info.severity]}</span></span></h2>
    <div style="font-weight:600;margin-bottom:4px">${esc(info.title)}</div>
    <div class="drive"><strong>Can I keep driving?</strong><br>${esc(info.drive)}</div>
    <h3>Most likely causes</h3>
    <ul class="causes">${info.causes.map(c => `<li>${esc(c)}</li>`).join("")}</ul>
    <h3>What to do, in order</h3>
    <ol class="fixes">${info.fixes.map(f => `<li><span>${esc(f)}</span></li>`).join("")}</ol>
    ${info.toyota ? `<div class="toyota"><strong>Toyota note:</strong> ${esc(info.toyota)}</div>` : ""}
    <div class="ai-box">
      <button class="btn ${aiReady ? "" : "ghost"}" id="btnResearch">${aiReady ? "Research with AI" : "AI research (add API key in Settings)"}</button>
      <div id="aiOut"></div>
    </div>`;
  $("#btnResearch").addEventListener("click", () => {
    if (!aiReady) { goView("settings"); return; }
    send({ type: "research", code });
  });
}
function onResearchStart(code) {
  if (S.selectedCode === code) $("#aiOut").innerHTML = `<div class="ai-out">Searching the web and writing a guide... this can take up to a minute.</div>`;
}
function onResearch(m) {
  if (S.selectedCode !== m.code) return;
  if (!m.ok) { $("#aiOut").innerHTML = `<div class="ai-out">${esc(m.error)}</div>`; return; }
  let html = `<div class="ai-out">${esc(m.text)}</div>`;
  if (m.citations && m.citations.length)
    html += `<div class="ai-cites"><strong>Sources</strong>${m.citations.map(c => `<a href="${esc(c.url)}" target="_blank" rel="noopener">${esc(c.title)}</a>`).join("")}</div>`;
  $("#aiOut").innerHTML = html;
}
function onCleared(ok) {
  toast(ok ? "Codes cleared. Drive and re-scan to see if any return." : "The ECU didn't confirm the clear. Try key ON, engine off.");
  if (ok) send({ type: "scan_codes" });
}
function renderFreeze(data) {
  const p = $("#extraPanel");
  if (!data || !data.dtc) { p.innerHTML = `<div class="card"><h2>Freeze frame</h2><p class="muted">No freeze-frame data stored.</p></div>`; return; }
  const rows = data.values.map(v => { const [cv, cu] = convert(v.value, v.unit); return `<tr><td>${esc(v.name)}</td><td>${fmtNum(cv, cu)} ${cu}</td></tr>`; }).join("");
  p.innerHTML = `<div class="card"><h2>Freeze frame - triggered by ${data.dtc}</h2>
    <p class="muted">Conditions captured when the fault set. Use them to recreate it.</p>
    <table class="kv"><tbody>${rows}</tbody></table></div>`;
}
function renderReadiness(data) {
  const p = $("#extraPanel");
  if (!data) { p.innerHTML = `<div class="card"><h2>Readiness</h2><p class="muted">This ECU didn't report monitor status.</p></div>`; return; }
  const mons = data.monitors.filter(m => m.supported).map(m =>
    `<tr><td>${esc(m.name)}</td><td class="${m.complete ? "sev-text-0" : "sev-text-2"}" style="color:${m.complete ? "var(--green)" : "var(--orange)"}">${m.complete ? "Ready" : "Not ready"}</td></tr>`).join("");
  p.innerHTML = `<div class="card"><h2>Emissions readiness</h2>
    <p class="muted">Check-engine light: ${data.mil_on ? "ON" : "Off"} - stored codes: ${data.dtc_count}</p>
    <table class="kv"><tbody>${mons}</tbody></table>
    <p class="hint">Monitors reset after codes are cleared or the battery is disconnected. A mix of city and highway driving completes them; needed before an emissions test.</p></div>`;
}

// ---- health ----------------------------------------------------------------
$("#btnHealth").addEventListener("click", () => {
  send({ type: "live_stop" });
  $("#healthProgress").classList.remove("hidden");
  setHealthProgress(0);
  $("#healthResult").innerHTML = "";
  send({ type: "health", duration: 45 });
});
function setHealthProgress(v) {
  $("#healthProgress .bar>div").style.width = (v * 100).toFixed(0) + "%";
  if (v >= 1) $("#healthProgress").classList.add("hidden");
}
function renderHealth(rep) {
  $("#healthProgress").classList.add("hidden");
  const color = rep.score >= 85 ? "var(--green)" : rep.score >= 60 ? "var(--orange)" : "var(--red)";
  const title = rep.score >= 85 ? "Healthy" : rep.score >= 60 ? "Some issues to address" : "Needs attention soon";
  const probs = rep.findings.filter(f => !f.good), goods = rep.findings.filter(f => f.good);
  const ring = scoreRing(rep.score, color);
  let html = `<div class="card score-card">${ring}
    <div><div class="score-title">${title}</div>
    <div class="muted">${rep.sample_count} readings${rep.warmed_up ? "" : " - engine not fully warm"}</div></div></div>`;
  if (probs.length) { html += `<div class="sec-label">Needs attention</div>`; probs.forEach(f => html += findingHTML(f)); }
  if (goods.length) { html += `<div class="sec-label">Looks good</div>`; goods.forEach(f => html += findingHTML(f)); }
  $("#healthResult").innerHTML = html;
}
function findingHTML(f) {
  const dot = f.good ? `<span class="sev" style="background:var(--green)"></span>` : `<span class="sev sev-${f.severity}"></span>`;
  return `<div class="finding"><div class="f-head">${dot}${esc(f.title)}</div>
    ${f.detail ? `<div class="f-detail">${esc(f.detail)}</div>` : ""}
    ${!f.good && f.action ? `<div class="f-action"><strong>Next step:</strong> ${esc(f.action)}</div>` : ""}</div>`;
}
function scoreRing(score, color) {
  const r = 46, c = 2 * Math.PI * r, off = c * (1 - score / 100);
  return `<svg class="ring" viewBox="0 0 104 104"><circle cx="52" cy="52" r="${r}" fill="none" stroke="var(--panel2)" stroke-width="9"/>
    <circle cx="52" cy="52" r="${r}" fill="none" stroke="${color}" stroke-width="9" stroke-linecap="round"
      stroke-dasharray="${c}" stroke-dashoffset="${off}" transform="rotate(-90 52 52)"/>
    <text x="52" y="52" text-anchor="middle" dominant-baseline="central" font-size="26" font-weight="700" fill="var(--text)">${score}</text></svg>`;
}

// ---- garage ----------------------------------------------------------------
function renderGarage() {
  const st = S.state; if (!st) return;
  $("#vehicleTabs").innerHTML = st.vehicles.map(v =>
    `<button class="${v.id === st.active_id ? "active" : ""}" data-id="${v.id}">${esc(v.nickname)}</button>`).join("");
  $$("#vehicleTabs button").forEach(b => b.addEventListener("click", () => send({ type: "set_active", id: b.dataset.id })));
  const v = st.vehicles.find(x => x.id === st.active_id) || st.vehicles[0];
  $("#vehicleForm").innerHTML = `
    <label class="field"><span>Nickname</span><input id="vfNick" value="${esc(v.nickname)}"></label>
    <div style="display:flex;gap:12px">
      <label class="field" style="flex:1"><span>Year</span><input id="vfYear" type="number" value="${v.year}"></label>
      <label class="field" style="flex:2"><span>Model</span><input id="vfModel" value="${esc(v.model || "")}" placeholder="Tacoma, 4Runner, Tundra..."></label>
    </div>
    <label class="field"><span>Engine</span><select id="vfEngine">${Object.entries(st.engines).map(([k, l]) => `<option value="${k}" ${k === v.engine ? "selected" : ""}>${esc(l)}</option>`).join("")}</select></label>
    <label class="field"><span>Odometer (mi)</span><input id="vfOdo" type="number" value="${v.odometer}"></label>
    ${v.odometer === 0 ? `<p class="hint" style="color:var(--orange)">Enter the odometer so maintenance reminders work. These trucks don't report mileage over OBD.</p>` : ""}
    <p class="hint">Not sure which engine? Check the underhood emissions sticker or the 4th/5th VIN characters.</p>
    <div class="row-btns"><button class="btn" id="vfSave">Save vehicle</button>
      <button class="btn danger" id="vfRemove" ${st.vehicles.length <= 1 ? "disabled" : ""}>Remove</button></div>`;
  $("#vfSave").addEventListener("click", () => send({ type: "update_vehicle", id: v.id, fields: {
    nickname: $("#vfNick").value, engine: $("#vfEngine").value,
    year: parseInt($("#vfYear").value || "0", 10), model: $("#vfModel").value.trim(),
    odometer: parseInt($("#vfOdo").value || "0", 10) } }));
  const rm = $("#vfRemove");
  if (rm) rm.addEventListener("click", () => {
    if (confirm(`Remove ${v.nickname}? Its service log and scan history will be deleted.`)) send({ type: "remove_vehicle", id: v.id });
  });

  $("#knownIssues").innerHTML = (st.known_issues || []).map(i =>
    `<details class="issue"><summary>${esc(i.title)}</summary><p>${esc(i.detail)}</p></details>`).join("");

  $("#maintList").innerHTML = (st.maintenance || []).map(m => {
    const sub = maintSub(m);
    return `<div class="maint-row"><div><div class="m-name">${esc(m.name)}</div><div class="m-sub">${esc(sub)}</div></div>
      <div style="display:flex;gap:10px;align-items:center"><span class="pill ${m.state}">${m.state.toUpperCase()}</span>
      <button class="btn ghost" data-item="${m.id}" style="padding:6px 11px">Done</button></div></div>`;
  }).join("");
  $$("#maintList button[data-item]").forEach(b => b.addEventListener("click", () => send({ type: "mark_service", item_id: b.dataset.item })));

  const sh = st.scan_history || [];
  $("#scanHistory").innerHTML = sh.length ? sh.map(s => {
    const codes = (s.stored || []).concat((s.pending || []).map(c => c + " (pending)"));
    return `<div class="scan-item"><div class="s-date">${new Date(s.date).toLocaleString()}</div>
      <div class="s-codes">${codes.length ? esc(codes.join(", ")) : "No codes"}</div></div>`;
  }).join("") : `<p class="muted">No scans yet.</p>`;
}
function maintSub(m) {
  if (!m.last) {
    const parts = [];
    if (m.miles) parts.push(`every ${m.miles.toLocaleString()} mi`);
    if (m.months) parts.push(`every ${m.months} months`);
    return "Interval: " + parts.join(" or ") + ". Tap Done if done recently.";
  }
  const parts = [`Last: ${new Date(m.last.date).toLocaleDateString()} at ${Number(m.last.odometer).toLocaleString()} mi`];
  if (m.miles_left != null) parts.push(m.miles_left >= 0 ? `${m.miles_left.toLocaleString()} mi left` : `${(-m.miles_left).toLocaleString()} mi over`);
  if (m.months_left != null) parts.push(m.months_left >= 0 ? `${m.months_left} mo left` : `${-m.months_left} mo over`);
  return parts.join(" - ");
}

// ---- settings --------------------------------------------------------------
$("#btnAddVehicle").addEventListener("click", () => send({ type: "add_vehicle" }));
$("#unitsSel").addEventListener("change", () => send({ type: "settings", fields: { units: $("#unitsSel").value } }));
$("#btnSaveAI").addEventListener("click", () => {
  send({ type: "settings", fields: { ai_api_key: $("#aiKey").value, ai_model: $("#aiModel").value.trim(), ai_tool: $("#aiTool").value.trim() } });
  $("#aiKey").value = ""; toast("Settings saved.");
});
$("#btnClearKey").addEventListener("click", () => { send({ type: "settings", clear_api_key: true }); toast("API key removed."); });

// ---- state render ----------------------------------------------------------
function renderState() {
  const st = S.state; if (!st) return;
  if (typeof st.connected === "boolean") { S.demo = st.demo; }
  $("#brandSub").textContent = "v" + (st.version || "1.0");
  $("#unitsSel").value = st.settings.units || "imperial";
  $("#aiModel").value = st.settings.ai_model || "";
  $("#aiTool").value = st.settings.ai_tool || "";
  $("#aiKeyState").textContent = st.settings.ai_api_key_set ? "A key is saved on this computer." : "No key saved - AI research is off.";
  $("#tips").innerHTML = (st.tips || []).map(t => `<li>${esc(t)}</li>`).join("");
  renderGarage();
}

function esc(s) { return String(s).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c])); }
function check() { return `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>`; }

// record live frames when recording
const _onLive = onLive;
onLive = function (m) {
  _onLive(m);
  if (S.recording) {
    const row = { t: Date.now() - S.recordStart, v: {} };
    for (const [k, v] of Object.entries(m.values)) row.v[parseInt(k, 10)] = v;
    S.recordRows.push(row);
  }
};

connectWS();
