'use strict';
// Network-only for live pages and APIs: never cache accounts, bookings,
// confirmation links, payment details, credentials or responses.
const CACHE='auto-spa-pwa-public-v2';
const OFFLINE='/auto-spa/app/offline.html';
const PUBLIC=[OFFLINE,'/auto-spa/app/icons/emblema-v2-192.png'];
self.addEventListener('install',event=>{
 event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(PUBLIC.map(url=>new Request(url,{cache:"reload"})))).then(()=>self.skipWaiting()));
});
self.addEventListener('activate',event=>{
 event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('auto-spa-pwa-public-')&&k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim()));
});
self.addEventListener('fetch',event=>{
 const request=event.request;
 if(request.method!=='GET'||new URL(request.url).origin!==self.location.origin)return;
 if(request.mode==='navigate'){
  // Fetch actual page; explicitly never retain customer data or payment pages.
  event.respondWith(fetch(request).catch(async()=>await caches.match(OFFLINE)||new Response('Sem conexão. Tente novamente quando estiver online.',{status:503,headers:{'Content-Type':'text/plain; charset=utf-8'}})));
 }else if(PUBLIC.includes(new URL(request.url).pathname)&&!new URL(request.url).search){
  event.respondWith(caches.match(request).then(cached=>cached||fetch(request)));
 }
});

