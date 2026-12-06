const CACHE = 'nv-offline-v3';
self.addEventListener('install', event => { event.waitUntil(caches.open(CACHE).then(cache => cache.add('/offline.html'))); });
self.addEventListener('activate', event => { event.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k.startsWith('nv-offline-') && k !== CACHE).map(k => caches.delete(k))))); });
self.addEventListener('fetch', event => { const r = event.request, url = new URL(r.url); if(r.method !== 'GET' || url.origin !== self.location.origin || url.pathname.startsWith('/api/') || r.mode !== 'navigate') return; event.respondWith(fetch(r).catch(async () => (await caches.match('/offline.html')) || new Response('Offline', {status:503,headers:{'Content-Type':'text/plain'}}))); });
