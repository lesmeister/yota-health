// Minimal offline cache so the app loads without a connection.
// Bumped on each release to refresh cached assets.
const CACHE = "yota-health-v1";
const ASSETS = [
  "./", "index.html", "css/style.css",
  "js/obd.js", "js/sim.js", "js/knowledge.js", "js/app.js",
  "manifest.webmanifest", "icons/icon-192.png", "icons/icon-512.png",
];
self.addEventListener("install", e => {
  e.waitUntil(caches.open(CACHE).then(c => c.addAll(ASSETS)).then(() => self.skipWaiting()).catch(() => {}));
});
self.addEventListener("activate", e => {
  e.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener("fetch", e => {
  const url = new URL(e.request.url);
  // Never cache API calls; always go to network.
  if (url.hostname.endsWith("anthropic.com")) return;
  if (e.request.method !== "GET") return;
  e.respondWith(
    caches.match(e.request).then(hit => hit || fetch(e.request).then(res => {
      if (res && res.ok && url.origin === location.origin) { const copy = res.clone(); caches.open(CACHE).then(c => c.put(e.request, copy)); }
      return res;
    }).catch(() => hit))
  );
});
