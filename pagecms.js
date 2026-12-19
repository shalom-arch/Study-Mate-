/* Shows text saved from Admin > Pages on the info pages. If nothing is saved, the page keeps its default text. */
(function () {
  var U = 'https://obhtnavzptfhnlxpqvbs.supabase.co', K = 'sb_publishable_KUGT5fA5r5vzZe9HITjqjQ_JNkCnOb6';
  var slug = (location.pathname.split('/').pop() || '').replace(/\.html$/, '');
  var main = document.querySelector('main.doc'); if (!main || !slug) return;
  function el(t, c, x) { var n = document.createElement(t); if (c) n.className = c; if (x != null) n.textContent = x; return n; }
  function okUrl(u) { return /^(https:\/\/|\/|#|[a-z0-9._-]+\.html(#[\w-]*)?$|mailto:)/i.test(u); }
  function inline(parent, s) {
    var re = /\*\*(.+?)\*\*|\[([^\]]+)\]\(([^)\s]+)\)/g, last = 0, m;
    while ((m = re.exec(s))) {
      if (m.index > last) parent.appendChild(document.createTextNode(s.slice(last, m.index)));
      if (m[1] != null) { var b = el('b'); inline(b, m[1]); parent.appendChild(b); }
      else if (okUrl(m[3])) { var a = el('a', '', m[2]); if (m[3] === '#cookie') { a.href = '#'; a.setAttribute('data-cookie-settings', ''); a.addEventListener('click', function (e) { e.preventDefault(); if (window.SM_COOKIES) window.SM_COOKIES.open(); }); } else a.href = m[3]; parent.appendChild(a); }
      else parent.appendChild(document.createTextNode(m[2]));
      last = re.lastIndex;
    }
    if (last < s.length) parent.appendChild(document.createTextNode(s.slice(last)));
  }
  function render(md, plans) {
    var out = document.createDocumentFragment(), lines = String(md).replace(/\r/g, '').split('\n'), i = 0, faq = slug === 'faq', sec = null, det = null;
    function add(n) { (det || sec || out).appendChild(n); }
    function para(buf) { if (!buf.length) return; var p = el('p'); inline(p, buf.join(' ')); add(p); }
    var buf = [];
    function flush() { para(buf); buf = []; }
    while (i < lines.length) {
      var L = lines[i].trim(), m;
      if (!L) { flush(); i++; continue; }
      if ((m = /^(#{1,3})\s+(.*)$/.exec(L))) {
        flush(); var n = m[1].length;
        if (faq && n === 3) { det = el('details'); var sm = el('summary'); inline(sm, m[2]); det.appendChild(sm); (sec || out).appendChild(det); i++; continue; }
        det = null;
        if (faq && n === 2) { sec = el('section'); out.appendChild(sec); var h2 = el('h2'); inline(h2, m[2]); sec.appendChild(h2); i++; continue; }
        var h = el('h' + n); inline(h, m[2]); (n === 1 ? out : (sec || out)).appendChild(h); i++; continue;
      }
      if (/^\[\[plans\]\]$/.test(L)) { flush(); if (plans) out.appendChild(plans); i++; continue; }
      if ((m = /^\^\s+(.*)$/.exec(L))) { flush(); var lead = el('p', 'lead'); inline(lead, m[1]); add(lead); i++; continue; }
      if ((m = /^~\s+(.*)$/.exec(L))) { flush(); var up = el('p', 'upd'); inline(up, m[1]); add(up); i++; continue; }
      if ((m = /^>\s+(.*)$/.exec(L))) { flush(); var nt = el('div', 'note'); inline(nt, m[1]); add(nt); i++; continue; }
      if (/^=>>?\s/.test(L)) {
        flush(); var bp = el('p');
        while (i < lines.length && /^=>>?\s/.test(lines[i].trim())) {
          var bm = /^(=>>?)\s+(.*?)\s*\|\s*(\S+)$/.exec(lines[i].trim());
          if (bm && okUrl(bm[3])) { var ba = el('a', 'btn' + (bm[1] === '=>>' ? ' alt' : ''), bm[2]); ba.href = bm[3]; bp.appendChild(ba); bp.appendChild(document.createTextNode(' \u00a0 ')); }
          i++;
        }
        add(bp); continue;
      }
      if (/^[-*]\s+/.test(L)) { flush(); var ul = el('ul'); while (i < lines.length && /^[-*]\s+/.test(lines[i].trim())) { var li = el('li'); inline(li, lines[i].trim().replace(/^[-*]\s+/, '')); ul.appendChild(li); i++; } add(ul); continue; }
      if (/^\d+[.)]\s+/.test(L)) {
        flush(); var items = []; while (i < lines.length && /^\d+[.)]\s+/.test(lines[i].trim())) { items.push(lines[i].trim().replace(/^\d+[.)]\s+/, '')); i++; }
        var steps = items.every(function (t) { return /^\*\*.+?\*\*/.test(t); }), ol = el('ol', steps ? 'steps' : '');
        items.forEach(function (t) { var li = el('li'); if (steps) { var d = el('div'), mm = /^\*\*(.+?)\*\*\s*(.*)$/.exec(t), b = el('b', '', mm[1]); d.appendChild(b); inline(d, mm[2]); li.appendChild(d); } else inline(li, t); ol.appendChild(li); });
        add(ol); continue;
      }
      buf.push(L); i++;
    }
    flush(); return out;
  }
  window.SM_PAGE_RENDER = render;
  fetch(U + '/rest/v1/site_settings?key=eq.pg_' + encodeURIComponent(slug) + '&select=value', { headers: { apikey: K } })
    .then(function (r) { return r.ok ? r.json() : []; })
    .then(function (rows) {
      var md = rows && rows[0] && rows[0].value && rows[0].value.md; if (typeof md !== 'string' || !md.trim()) return;
      var plans = main.querySelector('.plans'), scripts = [].slice.call(main.querySelectorAll('script'));
      if (plans) plans.remove();
      main.textContent = ''; main.appendChild(render(md, plans)); scripts.forEach(function (s) { main.appendChild(s); });
      var t = main.querySelector('h1'); if (t) document.title = t.textContent;
    }).catch(function () {});
})();
