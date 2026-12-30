/* Study Mate service worker. Keeps the app shell and the libraries it needs, so the app opens and
   most study tools work with no internet. It never stores sign-in data, AI answers or anything from Supabase. */
const CACHE = 'studymate-shell-v6';
const SHELL = ['./', 'index.html', 'manifest.webmanifest', 'icon-192.png', 'icon-512.png'];
// Libraries and fonts the page loads from other sites. They are saved the first time and reused offline.
const CDN_HOSTS = ['cdnjs.cloudflare.com', 'cdn.jsdelivr.net', 'fonts.googleapis.com', 'fonts.gstatic.com'];
const LIBS = [
  'https://cdnjs.cloudflare.com/ajax/libs/marked/4.3.0/marked.min.js',
  'https://cdnjs.cloudflare.com/ajax/libs/dompurify/3.0.6/purify.min.js',
  'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.min.js',
  'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/pdf.worker.min.js',
  'https://cdnjs.cloudflare.com/ajax/libs/jszip/3.10.1/jszip.min.js',
  'https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js',
  'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.49.1/dist/umd/supabase.js',
  'https://cdnjs.cloudflare.com/ajax/libs/KaTeX/0.16.9/katex.min.js',
  'https://cdnjs.cloudflare.com/ajax/libs/KaTeX/0.16.9/katex.min.css'
];

self.addEventListener('install', (e) => {
  e.waitUntil(
    caches.open(CACHE).then((c) =>
      Promise.all([
        c.addAll(SHELL).catch(() => {}),
        // Save the libraries now, one by one, so one failure does not stop the others.
        ...LIBS.map((u) => fetch(u, { mode: 'no-cors' }).then((r) => c.put(u, r)).catch(() => {}))
      ])
    ).then(() => self.skipWaiting())
  );
});
self.addEventListener('activate', (e) => {
  e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE).map((k) => caches.delete(k)))).then(() => self.clients.claim()));
});
self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) {
    // Only the known library and font hosts. Supabase and everything else goes straight to the network.
    if (CDN_HOSTS.indexOf(url.host) < 0) return;
    e.respondWith(caches.match(req).then((hit) => {
      const net = fetch(req).then((r) => { if (r && (r.ok || r.type === 'opaque')) { const cp = r.clone(); caches.open(CACHE).then((c) => c.put(req, cp)); } return r; }).catch(() => hit);
      return hit || net;
    }));
    return;
  }
  if (url.pathname.endsWith('/sw.js')) return;
  // Pages: network first, so a new deploy shows up at once. Saved copy when offline or the network is too slow.
  if (req.mode === 'navigate') {
    const saved = () => caches.match('index.html').then((r) => r || caches.match('./'));
    e.respondWith(new Promise((resolve) => {
      let done = false;
      const timer = setTimeout(() => { if (!done) saved().then((r) => { if (r && !done) { done = true; resolve(r); } }); }, 4000);
      fetch(req).then((r) => { if (done) return; done = true; clearTimeout(timer); const cp = r.clone(); caches.open(CACHE).then((c) => c.put('index.html', cp)); resolve(r); })
        .catch(() => { if (done) return; clearTimeout(timer); saved().then((r) => { done = true; resolve(r || Response.error()); }); });
    }));
    return;
  }
  // Icons, manifest, scripts of this site: saved copy first, refreshed in the background.
  e.respondWith(caches.match(req).then((hit) => {
    const net = fetch(req).then((r) => { if (r.ok) { const cp = r.clone(); caches.open(CACHE).then((c) => c.put(req, cp)); } return r; }).catch(() => hit);
    return hit || net;
  }));
});

/* Phone notifications (web push). The server sends a small JSON message; this shows it, and opens the app when tapped. */
self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (err) { d = { title: 'Study Mate', body: e.data ? e.data.text() : '' }; }
  e.waitUntil(self.registration.showNotification(d.title || 'Study Mate', {
    body: d.body || '', icon: 'icon-192.png', badge: 'icon-192.png', tag: d.tag || 'sm', renotify: true, data: { url: d.url || '/' }
  }));
});
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const url = (e.notification.data && e.notification.data.url) || '/';
  e.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((list) => {
    for (const c of list) { if (c.url.startsWith(self.location.origin) && 'focus' in c) { c.focus(); if ('navigate' in c && c.url !== url) return c.navigate(url).catch(() => {}); return; } }
    return self.clients.openWindow(url);
  }));
});
