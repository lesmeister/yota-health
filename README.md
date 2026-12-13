# Yota Health - OBD-II diagnostics for a 1996 Tacoma and 2000 4Runner

SwiftUI app (iOS/iPadOS 17+) that talks to a **Veepeak OBDCheck BLE** adapter (or any BLE ELM327-style adapter).

## Features
- **Connect**: scans for the adapter, auto-discovers its serial characteristic, initializes the ELM327, detects the protocol (or lets you force ISO 9141-2, which older Toyotas use). Includes a **demo truck** so you can try everything without the vehicle.
- **Live data**: gauges for RPM, speed, coolant, load, throttle, fuel trims, O2 sensors, MAF, MAP, IAT, timing and battery voltage; tap a gauge for a live graph; choose which gauges to show; record a session and export it as CSV.
- **Trouble codes**: stored, pending and permanent codes with a built-in library of explanations (what it means, can you keep driving, likely causes, fix order, Toyota notes); clear codes (with a warning); freeze-frame data; emissions-readiness monitors.
- **Health check**: a 45-second guided test (engine warm, idling) that scores the truck 0-100 and flags overheating, lean/rich fuel trims, bank imbalance (V6), lazy or stuck O2 sensors, catalyst efficiency pattern, charging voltage, idle speed/stability, airflow, plus your codes, unready monitors and overdue maintenance.
- **Garage**: two vehicle profiles (pick the correct engine for each truck), odometer, a maintenance schedule tuned to these trucks (timing belt for the 5VZ-FE V6 only), service log, known age-related issues (frame rust, intake boot, vacuum hoses, EGR) and scan history.

## Build it
Builds from GitHub Actions (no Mac required). See `.github/workflows/build.yml`. A build produces either:
- an unsigned `.ipa` for sideloading with Sideloadly/AltStore, or
- a signed `.ipa` uploaded to TestFlight (needs an Apple Developer account's credentials in repo secrets).

**With a Mac (optional)**
1. `brew install xcodegen`
2. In this folder run `xcodegen generate`, then open `YotaHealth.xcodeproj`.

## Using it on the trucks
1. Plug the adapter into the 16-pin diagnostic port under the dash.
2. Key ON (engine running for live data). Open the app > Connect > tap the adapter.
3. The first connection to a 1996-2000 Toyota can take 10-30 seconds (slow ISO 9141-2 start-up). If Automatic fails, choose **ISO 9141-2** on the Connect tab.
4. Don't operate the app while driving.

## Honest limitations
- **Untested on hardware.** This was written without access to Xcode, an iPhone/iPad, an adapter or the trucks, so expect a few compile errors or adapter quirks on the first build - paste any error text back and it can be fixed quickly.
- 1996-2000 Toyotas support only a subset of generic OBD-II data (no VIN, no oxygen sensor voltages on some, no permanent codes, no odometer). The app only shows what your ECU reports.
- Toyota-specific data (ABS/airbag, 4WD, injector-level and knock counts) needs enhanced protocols and is not available through a generic ELM327 adapter.
- Older ECUs answer slowly, so live data updates only a few readings per second; O2 sensor switching in the Health Check is sampled and indicative, not a scope-grade measurement.
- The code library covers common generic and a few Toyota-specific codes; others show a generic explanation. Treat all advice as guidance, and use the Toyota factory repair manual for definitive procedures.

## Layout
- `OBD/` - Bluetooth (`BLEManager`), ELM327 protocol + parsing, PIDs, live polling, demo simulator
- `Knowledge/` - trouble-code library and the health-check rule engine
- `Models/` - vehicles, maintenance schedule, persistence
- `Views/`, `App/` - SwiftUI screens
