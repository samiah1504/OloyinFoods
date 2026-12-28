// Oloyin Foods service worker. Business data is never cached here: only the app
// shell, so a shared phone cannot show one person's records to another.
const CACHE = "oloyin-" + (new URL(location.href).searchParams.get("v") || "1");
const SHELL = ["/offline", "/icons/icon.svg", "/icons/icon-192.png", "/icons/logo.png", "/manifest.webmanifest"];

self.addEventListener("install", (e) => {
  e.waitUntil((async () => {
    const c = await caches.open(CACHE);
    await c.addAll(SHELL);
    const html = await (await c.match("/offline")).text();
    const assets = [...new Set(html.match(/\/_next\/static\/[^"'\\ )]+/g) || [])];
    await Promise.all(assets.map((a) => c.add(a).catch(() => {})));
    self.skipWaiting();
  })());
});
self.addEventListener("activate", (e) => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k !== CACHE) await caches.delete(k);
  await self.clients.claim();
})()));
self.addEventListener("fetch", (e) => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin) return;
  if (u.pathname.startsWith("/_next/static/") || u.pathname.startsWith("/icons/")) {
    e.respondWith(caches.match(e.request).then((hit) => hit || fetch(e.request).then((r) => {
      if (r.ok) { const copy = r.clone(); caches.open(CACHE).then((c) => c.put(e.request, copy)); }
      return r;
    })));
  } else if (e.request.mode === "navigate") {
    e.respondWith(fetch(e.request).then((r) => {
      if (u.pathname === "/offline" && r.ok) { const copy = r.clone(); caches.open(CACHE).then((c) => c.put("/offline", copy)); }
      return r;
    }).catch(() => caches.match("/offline")));
  }
});
