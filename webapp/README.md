# Yota Health - web app (for iPhone / iPad via Bluefy)

A static web app that reads the Veepeak OBDCheck BLE adapter directly from the
browser using the Web Bluetooth API - same diagnostics as the Windows app, no
install. Everything runs client-side; there is no server and no backend.

## Why Bluefy on iOS
Apple's Safari (and every browser on iOS, since they all use WebKit) does **not**
support Web Bluetooth. **Bluefy** is a free App Store browser that does. So on
iPhone/iPad you open this app's URL **inside Bluefy** to use the adapter. Demo
mode works in any browser. On Android (Chrome) and desktop Chrome/Edge, Web
Bluetooth works without Bluefy.

## Hosting (GitHub Pages)
Web Bluetooth needs an HTTPS URL, so the app is served from GitHub Pages. The
`Deploy web app` workflow publishes the `webapp/` folder on every push to `main`.

**GitHub Pages must be reachable over the public internet for Bluefy to load it.**
That means either:
- make this repository **public** (there are no secrets in it - the optional AI
  key is entered at runtime and stored only in the browser), or
- use a GitHub plan that allows public Pages on a private repo (Pro/Team/Enterprise).

Then, in the repo: **Settings -> Pages -> Build and deployment -> Source: GitHub
Actions**. After the workflow runs, your app is at
`https://<user>.github.io/yota-health/webapp/`.

## Using it
1. On iPhone/iPad: install **Bluefy** from the App Store. Pair the Veepeak in iOS
   Settings -> Bluetooth first.
2. Open the Pages URL in Bluefy (Android/desktop: Chrome or Edge).
3. Connect tab -> **Connect adapter** -> pick the OBDCheck in the chooser. First
   connection to a 1996-2000 Toyota can take 10-30 seconds; if Automatic fails,
   choose ISO 9141-2.
4. Add the app to your home screen for an app-like launch.

Tap **Demo truck** to try the whole thing with no adapter.

## Files
- `index.html`, `css/style.css` - shell and styles (no external dependencies)
- `js/obd.js` - ELM327 parsing, PID catalog, Web Bluetooth transport, OBD service
- `js/sim.js` - demo simulator
- `js/knowledge.js` - trouble-code library, health engine, vehicles & maintenance
- `js/app.js` - UI controller + localStorage + optional AI research
- `manifest.webmanifest`, `sw.js`, `icons/` - PWA bits (installable, offline)

## Limitations
Same as the other builds: 1996-2006 Toyotas expose only generic OBD-II; no
ABS/airbag/transmission-internal data through a generic adapter; guidance is
general information, not a substitute for the factory manual.
