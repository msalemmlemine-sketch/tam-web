// Serve only the three immutable startup resources pre-verified by tam-slow.js.
// All other traffic (including Supabase, auth, databases, and documents) is untouched.
const revision = /*__REV__*/;
const targets = /*__TARGETS__*/;
const base = self.registration.scope;
const allowed = new Set(targets.map(path => new URL(path, base).href));
self.addEventListener('install', event => event.waitUntil(self.skipWaiting()));
self.addEventListener('activate', event => event.waitUntil(self.clients.claim()));
self.addEventListener('fetch', event => {
  if (event.request.method !== 'GET' || !allowed.has(event.request.url)) return;
  event.respondWith((async () => {
    const cache = await caches.open('tam-startup-assets-' + revision);
    return (await cache.match(event.request.url)) ||
      new Response('TAM startup parts not ready', {status: 503});
  })());
});
