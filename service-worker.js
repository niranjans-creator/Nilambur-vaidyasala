const CACHE = 'nv-offline-v2';
self.addEventListener('install', event => { event.waitUntil(caches.open(CACHE).then(cache => cache.add('/offline'))); });
self.addEventListener('activate', event => { event.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k.startsWith('nv-offline-') && k !== CACHE).map(k => caches.delete(k))))); });
self.addEventListener('fetch', event => { const r = event.request; if(r.method !== 'GET' || r.mode !== 'navigate' || new URL(r.url).origin !== self.location.origin || new URL(r.url).pathname.startsWith('/api/')) return; event.respondWith(fetch(r).catch(async () => (await caches.match('/offline')) || new Response('Offline', {status:503,headers:{'Content-Type':'text/plain'}}))); });
