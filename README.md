# Yota Health

OBD-II diagnostics for a 1996 Toyota Tacoma and 2000 Toyota 4Runner, built around
a **Veepeak OBDCheck BLE** adapter. Reads live data and trouble codes, explains
the codes with fix guidance, and scores overall vehicle health.

## Active: Windows app -> [`windows/`](windows/)
A one-click Windows executable. A Python backend handles Bluetooth and serves a
local dashboard that opens in your browser. Live gauges, trouble-code library
with fix steps, a 0-100 health check, a maintenance garage, and optional
"Research with AI" that pulls fixes from the web.

Download the latest build from the **Actions** tab (the "Build Windows app" run
produces a `YotaHealth.exe` artifact) - no build tools needed. See
[`windows/README.md`](windows/README.md) for full instructions.

## Tabled: iOS app -> [`YotaHealth/`](YotaHealth/)
The original SwiftUI iPhone/iPad app. Paused in favor of the Windows app; kept
here to revisit later. Needs a Mac or a cloud macOS build to compile.

## Shared notes
- 1996-2000 Toyotas expose only a subset of generic OBD-II data; Toyota-specific
  systems (ABS, airbag, 4WD, transmission internals) aren't available through a
  generic adapter.
- All guidance is general information, not a substitute for the Toyota factory
  repair manual or a qualified mechanic.
