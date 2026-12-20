/// The one page the guests' phones load: the menu and the order, drawn by
/// a little script from the restaurant server's JSON (see guest_menu.dart).
/// Everything is in this file, so it works on the restaurant's Wi-Fi with
/// no internet. [config] is JSON with every '<' escaped.
String guestPage({required String title, required String config, required bool rtl, required String lang}) => '''
<!doctype html>
<html lang="$lang" dir="${rtl ? 'rtl' : 'ltr'}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="theme-color" content="#1B7F4B">
<title>$title</title>
<style>
:root{--brand:#1B7F4B;--brand2:#0F5C35;--gold:#F4A300;--bg:#F5F7F2;--card:#fff;--ink:#1D2A22;--muted:#6B7A70;--line:#E3E9E2}
*{box-sizing:border-box}
body{margin:0;font-family:"Segoe UI",Tahoma,Roboto,"Noto Sans Arabic",Arial,sans-serif;background:var(--bg);color:var(--ink);padding-bottom:96px}
header{background:linear-gradient(135deg,var(--brand),var(--brand2));color:#fff;padding:18px 16px 22px;border-radius:0 0 26px 26px}
header .row{display:flex;align-items:center;gap:12px}
header img{width:48px;height:48px;border-radius:50%;background:#fff;object-fit:contain}
header h1{margin:0;font-size:22px}
header .sub{opacity:.85;font-size:14px;margin-top:2px}
.lang{margin-inline-start:auto;background:rgba(255,255,255,.18);border:0;color:#fff;border-radius:20px;padding:6px 12px;font-size:14px}
nav{position:sticky;top:0;z-index:5;background:var(--bg);display:flex;gap:8px;overflow-x:auto;padding:12px 12px 8px}
nav button{flex:none;border:1px solid var(--line);background:#fff;border-radius:20px;padding:8px 14px;font-size:14px;color:var(--ink)}
nav button.on{background:var(--brand);border-color:var(--brand);color:#fff}
h2{font-size:17px;margin:18px 16px 8px}
.item{display:flex;gap:12px;align-items:center;background:var(--card);margin:8px 12px;padding:12px 14px;border-radius:18px;border:1px solid var(--line)}
.item .t{flex:1;min-width:0}
.item b{display:block;font-size:16px}
.item small{display:block;color:var(--muted);font-size:13px;margin-top:2px}
.item .p{color:var(--brand);font-weight:700;margin-top:4px}
.step{display:flex;align-items:center;gap:8px}
.step button{width:36px;height:36px;border-radius:50%;border:0;font-size:20px;line-height:1;background:#E8F3EC;color:var(--brand);font-weight:700}
.step button.add{background:var(--brand);color:#fff}
.step span{min-width:18px;text-align:center;font-weight:700}
.bar{position:fixed;left:12px;right:12px;bottom:max(12px,env(safe-area-inset-bottom));z-index:9}
.bar button{width:100%;border:0;border-radius:18px;padding:16px;font-size:17px;font-weight:700;background:var(--gold);color:#3A2600;display:flex;justify-content:space-between;box-shadow:0 6px 20px rgba(0,0,0,.18)}
.sheet{position:fixed;inset:0;background:rgba(0,0,0,.4);display:none;z-index:20}
.sheet.on{display:block}
.sheet .in{position:absolute;bottom:0;left:0;right:0;max-height:88vh;overflow:auto;background:#fff;border-radius:24px 24px 0 0;padding:16px 16px 24px}
.line{padding:10px 0;border-bottom:1px solid var(--line)}
.line .h{display:flex;justify-content:space-between;gap:8px;align-items:center}
input,textarea{width:100%;border:1px solid var(--line);border-radius:12px;padding:10px 12px;font-size:15px;font-family:inherit;margin-top:6px;background:#FBFCFA}
label{display:block;margin-top:12px;font-size:14px;color:var(--muted)}
.btn{display:block;width:100%;margin-top:14px;border:0;border-radius:16px;padding:15px;font-size:16px;font-weight:700;background:var(--brand);color:#fff;text-align:center;text-decoration:none}
.btn.ghost{background:#E8F3EC;color:var(--brand)}
.btn:disabled{opacity:.5}
.card{background:#fff;margin:12px;padding:14px 16px;border-radius:20px;border:1px solid var(--line)}
.kv{display:flex;justify-content:space-between;padding:4px 0}
.kv.big{font-size:18px;font-weight:700;border-top:1px solid var(--line);margin-top:6px;padding-top:10px}
.pill{display:inline-block;font-size:12px;font-weight:700;border-radius:12px;padding:3px 9px;background:#EEF1EC;color:var(--muted)}
.pill.pending{background:#FFF3D6;color:#8A5B00}.pill.new,.pill.cooking{background:#FFE6D5;color:#A04400}
.pill.ready{background:#DDF4E4;color:#1B7F4B}.pill.served{background:#E6ECF2;color:#4A5B6B}
.num{font-size:44px;font-weight:800;color:var(--brand);text-align:center;margin:4px 0}
.center{text-align:center}
.msg{background:#FFF7E3;border:1px solid #F7D98B;color:#6B4A00;border-radius:14px;padding:10px 12px;margin:12px}
.err{background:#FDE7E7;border-color:#F3B4B4;color:#8B1D1D}
.empty{color:var(--muted);text-align:center;padding:40px 16px}
</style>
</head>
<body>
<header><div class="row"><img id="logo" alt="" hidden><div><h1 id="store"></h1><div class="sub" id="sub"></div></div><button class="lang" id="lang"></button></div></header>
<div id="app"></div>
<div class="bar" id="bar" hidden><button id="cartBtn"><span id="cartLabel"></span><span id="cartTotal"></span></button></div>
<div class="sheet" id="sheet"><div class="in" id="sheetIn"></div></div>
<script>
const C = $config;
let L = localStorage.getItem('qlang') || C.lang;
let menu = null, cart = JSON.parse(sessionStorage.getItem('qcart') || '{}'), notes = JSON.parse(sessionStorage.getItem('qnotes') || '{}');
const T = k => (C.text[L] && C.text[L][k]) || C.text.en[k] || k;
const \$ = id => document.getElementById(id);
const el = (tag, attrs, ...kids) => { const e = document.createElement(tag); for (const k in attrs || {}) { if (k === 'class') e.className = attrs[k]; else if (k.startsWith('on')) e.addEventListener(k.slice(2), attrs[k]); else e.setAttribute(k, attrs[k]); } for (const c of kids) if (c != null) e.append(c.nodeType ? c : document.createTextNode(c)); return e; };
function money(v) { const n = Number(v).toFixed(menu ? menu.decimals : 2); return (C.text[L] && L === 'ar') ? n + ' ' + menu.currency : menu.currency + ' ' + n; }
function save() { sessionStorage.setItem('qcart', JSON.stringify(cart)); sessionStorage.setItem('qnotes', JSON.stringify(notes)); }
function setLang() { document.documentElement.lang = L; document.documentElement.dir = L === 'ar' ? 'rtl' : 'ltr'; \$('lang').textContent = T('g_lang'); }
\$('lang').onclick = () => { L = L === 'ar' ? 'en' : 'ar'; localStorage.setItem('qlang', L); setLang(); render(); };
async function api(path, body) {
  const r = await fetch(path, body ? { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) } : {});
  const j = await r.json().catch(() => ({ error: T('g_failed') }));
  if (!r.ok || j.error) throw new Error(j.error || T('g_failed'));
  return j;
}
function header(sub) { \$('store').textContent = C.text[L].store; \$('sub').textContent = sub || ''; }
function items() { const all = []; for (const c of menu.categories) for (const i of c.items) all.push(i); return all; }
function count() { return Object.values(cart).reduce((a, b) => a + b, 0); }
function total() { const all = items(); return Object.entries(cart).reduce((a, [id, q]) => { const i = all.find(x => String(x.id) === id); return a + (i ? i.price * q : 0); }, 0); }
function change(id, d) { const q = (cart[id] || 0) + d; if (q <= 0) { delete cart[id]; delete notes[id]; } else cart[id] = Math.min(q, 50); save(); render(); }
function renderMenu() {
  header(C.mode === 'table' ? T('g_table') + ' ' + C.tableName : T('g_takeaway'));
  const app = \$('app'); app.innerHTML = '';
  if (!menu.categories.length) { app.append(el('div', { class: 'empty' }, T('g_empty'))); return; }
  const nav = el('nav');
  menu.categories.forEach((c, i) => nav.append(el('button', { class: i === 0 ? 'on' : '', onclick: e => { document.getElementById('c' + i).scrollIntoView({ behavior: 'smooth' }); for (const b of nav.children) b.className = ''; e.target.className = 'on'; } }, c.name || T('g_menu'))));
  app.append(nav);
  menu.categories.forEach((c, i) => {
    app.append(el('h2', { id: 'c' + i }, c.name || T('g_menu')));
    for (const it of c.items) {
      const q = cart[it.id] || 0;
      const step = el('div', { class: 'step' });
      if (q > 0) { step.append(el('button', { onclick: () => change(it.id, -1), 'aria-label': '-' }, '−'), el('span', {}, String(q))); }
      step.append(el('button', { class: 'add', onclick: () => change(it.id, 1), 'aria-label': T('g_add') }, '+'));
      app.append(el('div', { class: 'item' }, el('div', { class: 't' }, el('b', {}, it.name), it.desc ? el('small', {}, it.desc) : null, el('div', { class: 'p' }, it.priceText)), step));
    }
  });
  const n = count(); \$('bar').hidden = n === 0;
  \$('cartLabel').textContent = T('g_view_order') + ' (' + n + ')'; \$('cartTotal').textContent = money(total());
}
function openCart() {
  const box = \$('sheetIn'); box.innerHTML = '';
  box.append(el('h2', { style: 'margin:4px 0 8px' }, T('g_your_order')));
  const all = items();
  for (const [id, q] of Object.entries(cart)) {
    const it = all.find(x => String(x.id) === id); if (!it) continue;
    const note = el('input', { placeholder: T('g_note_hint'), maxlength: '120' }); note.value = notes[id] || '';
    note.oninput = () => { notes[id] = note.value; save(); };
    box.append(el('div', { class: 'line' }, el('div', { class: 'h' }, el('b', {}, q + ' × ' + it.name), el('div', { class: 'step' }, el('button', { onclick: () => { change(id, -1); openCart(); } }, '−'), el('button', { class: 'add', onclick: () => { change(id, 1); openCart(); } }, '+'))), note));
  }
  box.append(el('div', { class: 'kv big' }, el('span', {}, T('total')), el('span', {}, money(total()))));
  const name = el('input', { maxlength: '60', autocomplete: 'name' }); name.value = localStorage.getItem('qname') || '';
  const phone = el('input', { maxlength: '20', inputmode: 'tel', autocomplete: 'tel' }); phone.value = localStorage.getItem('qphone') || '';
  const onote = el('textarea', { rows: '2', maxlength: '200' });
  box.append(el('label', {}, T('g_name')), name);
  if (C.mode === 'takeaway') box.append(el('label', {}, T('g_phone')), phone);
  box.append(el('label', {}, T('g_order_note')), onote);
  const err = el('div', { class: 'msg err', hidden: '' });
  const send = el('button', { class: 'btn' }, T('g_send_order'));
  send.onclick = async () => {
    send.disabled = true; err.hidden = true;
    localStorage.setItem('qname', name.value); localStorage.setItem('qphone', phone.value);
    try {
      const r = await api('/g/order', { table: C.table || '', name: name.value, phone: phone.value, note: onote.value, items: Object.entries(cart).map(([id, q]) => ({ id: Number(id), qty: q, note: notes[id] || '' })) });
      cart = {}; notes = {}; save();
      const mine = JSON.parse(localStorage.getItem('qorders') || '[]'); if (!mine.includes(r.key)) mine.push(r.key); localStorage.setItem('qorders', JSON.stringify(mine.slice(-5)));
      location.href = '/o/' + r.key + '?sent=1';
    } catch (e) { err.textContent = e.message; err.hidden = false; send.disabled = false; }
  };
  box.append(err, send, el('button', { class: 'btn ghost', onclick: () => \$('sheet').classList.remove('on') }, T('g_menu')));
  \$('sheet').classList.add('on');
}
\$('cartBtn').onclick = openCart;
\$('sheet').onclick = e => { if (e.target.id === 'sheet') \$('sheet').classList.remove('on'); };
let order = null, timer = null;
async function loadOrder() {
  try { order = await api('/g/order/' + C.order); render(); } catch (e) { \$('app').innerHTML = ''; \$('app').append(el('div', { class: 'msg err' }, T('g_offline'))); }
}
function renderOrder() {
  const o = order; if (!o) return;
  header(o.place); \$('bar').hidden = true;
  const app = \$('app'); app.innerHTML = '';
  if (new URLSearchParams(location.search).get('sent')) app.append(el('div', { class: 'msg' }, o.status === 'pending' || o.lines.some(l => l.state === 'pending') ? T('g_sent_wait') : T('g_sent')));
  if (o.waiterCalled) app.append(el('div', { class: 'msg' }, T('g_waiter_coming')));
  if (o.billRequested) app.append(el('div', { class: 'msg' }, T('g_bill_coming')));
  const top = el('div', { class: 'card center' }, el('div', {}, T('g_number')), el('div', { class: 'num' }, '#' + o.ticket), el('span', { class: 'pill ' + (o.status === 'ready' ? 'ready' : '') }, o.voided ? T('g_closed') : T('g_os_' + o.status)));
  app.append(top);
  const list = el('div', { class: 'card' }, el('b', {}, T('g_your_order')));
  for (const l of o.lines) list.append(el('div', { class: 'line' }, el('div', { class: 'h' }, el('span', {}, l.qty + ' × ' + l.name), el('span', {}, l.total)), el('div', { class: 'h', style: 'margin-top:4px' }, el('small', { style: 'color:var(--muted)' }, l.note), el('span', { class: 'pill ' + l.state }, T('k_' + l.state)))));
  const kv = (k, v, big) => v ? el('div', { class: 'kv' + (big ? ' big' : '') }, el('span', {}, T(k)), el('span', {}, v)) : null;
  list.append(el('div', { style: 'margin-top:8px' }, kv('subtotal', o.subtotal), kv('discount', o.discount), kv('service', o.service), kv('tax', o.tax), kv('total', o.total, true), kv('paid', o.paid), kv('due', o.due)));
  app.append(list);
  if (o.status !== 'done' && !o.voided) {
    const box = el('div', { style: 'margin:0 12px' });
    if (o.table) box.append(el('a', { class: 'btn', href: '/t/' + o.table }, T('g_order_more')));
    if (o.type === 'dine_in') {
      box.append(el('button', { class: 'btn ghost', onclick: () => call('waiter') }, T('g_call_waiter')));
      if (!o.billed) box.append(el('button', { class: 'btn ghost', onclick: () => call('bill') }, T('g_ask_bill')));
    }
    app.append(box);
  } else app.append(el('div', { class: 'msg' }, T('g_thanks')));
}
async function call(what) { try { order = await api('/g/order/' + C.order + '/call', { what }); render(); } catch (e) { alert(e.message); } }
function render() { setLang(); if (C.mode === 'order') renderOrder(); else if (menu) renderMenu(); }
(async () => {
  setLang(); header('');
  try { const r = await fetch('/g/logo'); if (r.ok) { \$('logo').src = '/g/logo'; \$('logo').hidden = false; } } catch (e) {}
  try { menu = await api('/g/menu'); } catch (e) { \$('app').append(el('div', { class: 'msg err' }, T('g_offline'))); return; }
  if (C.mode === 'order') { await loadOrder(); timer = setInterval(loadOrder, 8000); } else render();
})();
</script>
</body>
</html>
''';
