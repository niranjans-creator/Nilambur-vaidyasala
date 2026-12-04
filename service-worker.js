const CACHE='nv-pwa-offline-v1';
self.addEventListener('install',event=>{event.waitUntil(caches.open(CACHE).then(cache=>cache.add(new Request('/offline.html',{cache:'reload',credentials:'omit'}))));});
self.addEventListener('activate',event=>{event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('nv-pwa-offline-')&&k!==CACHE).map(k=>caches.delete(k)))));});
// Never cache authenticated pages, APIs, payments, or patient data.
self.addEventListener('fetch',event=>{const r=event.request;const u=new URL(r.url);if(r.method!=='GET'||r.mode!=='navigate'||u.origin!==self.location.origin||u.pathname.startsWith('/api/'))return;event.respondWith(fetch(r).catch(async()=>{const cache=await caches.open(CACHE);return (await cache.match('/offline.html'))||new Response('Offline. Please reconnect.',{status:503,headers:{'Content-Type':'text/plain'}});}));});
