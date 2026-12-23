# Yota Health - Windows app

OBD-II diagnostics for a 1996 Tacoma and 2000 4Runner (and other OBD-II vehicles),
over a **Veepeak OBDCheck BLE** adapter. A Python backend does all the Bluetooth
work and serves a local dashboard that opens in your browser.

## What it does
- **Connect** - finds the Bluetooth adapter, initializes the ELM327, detects the
  protocol (or force ISO 9141-2, which these trucks use). Built-in **demo truck**
  needs no adapter.
- **Dashboard** - live gauges (RPM, speed, coolant, load, throttle, fuel trims,
  O2, MAF, MAP, IAT, timing, battery) with sparklines; record a session to CSV.
- **Trouble Codes** - stored/pending/permanent codes with an offline library
  (meaning, drive-safety, likely causes, fix order, Toyota notes), freeze frame,
  readiness monitors, and clear-codes. Optional **Research with AI** writes a
  fix guide from web sources when you add an Anthropic API key in Settings.
- **Health Check** - a 45-second capture that scores the truck 0-100 and flags
  overheating, lean/rich trims, bank imbalance (V6), lazy/stuck O2 sensors, a
  worn-catalyst pattern, charging voltage, idle quality, plus your codes and
  overdue maintenance.
- **Garage** - two vehicle profiles (pick the right engine), a maintenance
  schedule tuned to these trucks (timing belt for the 5VZ-FE V6 only), service
  log, known age-related issues, and scan history.

## Getting the app (no build tools needed)
Every push to `main` builds a one-file `YotaHealth.exe` on a GitHub Actions
Windows runner. To download it:
1. Open the repo's **Actions** tab, pick the latest "Build Windows app" run.
2. Download the **YotaHealth-windows** artifact and unzip it.
3. Double-click `YotaHealth.exe`. A small console window opens and your browser
   opens to the dashboard. Closing the console window quits the app.

Windows SmartScreen may warn about an unsigned app the first time ("More info"
-> "Run anyway"); that's expected for a self-built, unsigned executable.

## Using it on the trucks
1. Pair the adapter once in **Windows Settings -> Bluetooth & devices**.
2. Plug the adapter into the 16-pin port under the dash; key ON (engine running
   for live data).
3. Launch the app -> **Connect** -> **Scan for adapters** -> pick the OBDCheck.
   The first connection to a 1996-2000 Toyota can take 10-30 seconds. If
   Automatic detection fails, choose **ISO 9141-2** and reconnect.

## AI research (optional, costs money)
Settings -> paste an **Anthropic API key**. "Research with AI" on the Codes tab
then searches the web (forums, sites, videos) and writes a fix guide for your
exact code and truck. The key is stored only on this PC (in
`%APPDATA%\YotaHealth\data.json`). Web search must be enabled by your org admin
in the Anthropic Console, and searches are billed to your account. You can change
the model/tool version in Settings if a default is ever rejected.

## Build it yourself (optional)
Needs Python 3.10+ on Windows:
```
cd windows
pip install -r requirements.txt pyinstaller
pyinstaller yota_health.spec --noconfirm --clean
```
The exe lands in `windows/dist/YotaHealth.exe`. To run from source without
packaging: `python -m yotahealth`.

## Honest limitations
- 1996-2000 Toyotas expose only a subset of generic OBD-II (often no VIN, no
  permanent codes, no odometer). The app shows what your ECU reports.
- Toyota-specific systems (ABS, airbag, 4WD, transmission internals) need
  enhanced protocols and are **not** available through a generic adapter.
- Older ECUs answer slowly, so live data updates a few readings per second; the
  Health Check's O2 switching is sampled, not scope-grade.
- All guidance is general information, not a substitute for the Toyota factory
  manual or a qualified mechanic.
- The Bluetooth layer targets Windows (WinRT via bleak); the code is
  cross-platform but only the Windows build is produced here.

## Layout
- `yotahealth/obd/` - ELM327 parsing, PID catalog, BLE transport, demo
  simulator, OBD service
- `yotahealth/knowledge/` - trouble-code library, health rule engine, vehicles
  & maintenance
- `yotahealth/ai/` - optional Anthropic web-search research
- `yotahealth/server.py` - local web server + websocket bridge
- `web/` - dashboard (HTML/CSS/JS, no external dependencies)
