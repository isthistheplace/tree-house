// Keeps the app itself on the phone, so it opens without a connection. Photos are stored separately.
const NAME = 'tree-house-1';
const FILES = ['./', 'style.css', 'manifest.webmanifest', 'icons/icon-180.png', ...['app', 'color', 'controls', 'engine', 'export', 'jpeg-worker', 'photo', 'sample', 'settings', 'shaders', 'store'].map(f => `js/${f}.js`), 'vendor/libraw/worker.js', 'vendor/libraw/libraw.wasm'];
self.addEventListener('install', e => e.waitUntil(caches.open(NAME).then(c => c.addAll(FILES)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(n => n.startsWith('tree-house-') && n !== NAME).map(n => caches.delete(n)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET' || new URL(e.request.url).origin !== location.origin) return;
  // The newest version when online, the kept one when not.
  e.respondWith(fetch(e.request).then(r => { if (r.ok) { const c = r.clone(); caches.open(NAME).then(s => s.put(e.request, c)); } return r; }).catch(() => caches.match(e.request, { ignoreSearch: true })));
});
