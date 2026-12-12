/* NABEAT (Muse Talk Bridge) service worker.
   Caches ONLY the app shell (same-origin static files) so the app opens fast
   and installs as a PWA. It never touches Supabase (cross-origin) requests,
   uploads, or any non-GET request: chat data always comes live from the network.
   Bump VERSION whenever index.html / styles.css / app.js change. */
const VERSION = "v4.9.0";
const CACHE = `musetalk-shell-${VERSION}`;
const SHELL = [
  "./",
  "./index.html",
  "./styles.css",
  "./app.js",
  "./manifest.webmanifest",
  "./icons/icon-192.png",
  "./icons/icon-512.png",
  "./icons/icon-maskable-192.png",
  "./icons/icon-maskable-512.png",
  "./icons/apple-touch-icon.png",
  "./icons/favicon-64.png",
  "./icons/mark-96.png"
];

self.addEventListener("install", (event) => {
  event.waitUntil(caches.open(CACHE).then((cache) =>
    cache.addAll(SHELL.map((path) => new Request(path, { cache: "reload" })))));
  // No skipWaiting here: the page shows "Versi baru tersedia" and asks first.
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys
        .filter((key) => key.startsWith("musetalk-shell-") && key !== CACHE)
        .map((key) => caches.delete(key))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("message", (event) => {
  if (event.data && event.data.type === "SKIP_WAITING") self.skipWaiting();
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;               // uploads, writes: untouched
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;    // Supabase & all other hosts: untouched
  const scopePath = new URL(self.registration.scope).pathname;
  if (!url.pathname.startsWith(scopePath)) return;

  // Network first so index.html, app.js and styles.css always match each other
  // when online. On a slow or missing connection, fall back to the cached copy
  // after a few seconds (the network copy still refreshes the cache later).
  const cacheKey = request.mode === "navigate" ? "./index.html" : request;
  event.respondWith(caches.open(CACHE).then(async (cache) => {
    const cached = await cache.match(cacheKey, { ignoreSearch: request.mode === "navigate" });
    const network = fetch(request).then((response) => {
      if (response.ok && response.type === "basic") cache.put(cacheKey, response.clone());
      return response;
    });
    if (!cached) return network.catch(() => caches.match("./"));
    const timeout = new Promise((resolve) => setTimeout(() => resolve(cached), 4000));
    return Promise.race([network.catch(() => cached), timeout]);
  }));
});
