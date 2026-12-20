/* AEV 2.0 interface: shared helpers, data index, router, table, charts, palette and host bridge.
   Plain JavaScript, no framework, no network: everything comes from the model the host sends. */
'use strict';

// ---------------------------------------------------------------------------------------------
// Icons (Fluent-style strokes, 24 x 24)
// ---------------------------------------------------------------------------------------------
const ICONS = {
  home: '<path d="M4 10.5 12 4l8 6.5V19a1 1 0 0 1-1 1h-4.5v-5.5h-5V20H5a1 1 0 0 1-1-1z"/>',
  dash: '<rect x="4" y="4" width="7" height="7" rx="1.5"/><rect x="13" y="4" width="7" height="4.5" rx="1.5"/><rect x="13" y="10.5" width="7" height="9.5" rx="1.5"/><rect x="4" y="13" width="7" height="7" rx="1.5"/>',
  fix: '<path d="M9 11.5 11.2 14 15.5 9"/><rect x="4" y="4" width="16" height="16" rx="4"/>',
  insight: '<path d="M12 3.5a6 6 0 0 0-3.6 10.8c.7.5 1.1 1.3 1.1 2.2v.5h5v-.5c0-.9.4-1.7 1.1-2.2A6 6 0 0 0 12 3.5Z"/><path d="M9.8 20h4.4"/>',
  people: '<circle cx="9" cy="8.5" r="3.2"/><path d="M3.5 19c.6-3 2.8-4.8 5.5-4.8s4.9 1.8 5.5 4.8"/><circle cx="16.8" cy="9.5" r="2.4"/><path d="M15.5 14.4c2.6-.4 4.5 1.2 5 4.1"/>',
  device: '<rect x="3.5" y="5" width="17" height="11" rx="1.5"/><path d="M2 19h20"/>',
  apps: '<rect x="4" y="4" width="6.5" height="6.5" rx="1.6"/><rect x="13.5" y="4" width="6.5" height="6.5" rx="1.6"/><rect x="4" y="13.5" width="6.5" height="6.5" rx="1.6"/><path d="M16.75 13.5v6.5M13.5 16.75H20"/>',
  groups: '<circle cx="7.5" cy="9" r="2.5"/><circle cx="16.5" cy="9" r="2.5"/><circle cx="12" cy="6.2" r="2.5"/><path d="M3 18c.4-2.4 2.2-3.8 4.5-3.8M21 18c-.4-2.4-2.2-3.8-4.5-3.8M7.8 18.5c.5-2.8 2.2-4.3 4.2-4.3s3.7 1.5 4.2 4.3"/>',
  data: '<path d="M7 18.5h10.5a4 4 0 0 0 .6-7.95A6 6 0 0 0 6.6 10 4.3 4.3 0 0 0 7 18.5Z"/>',
  licence: '<rect x="3.5" y="6" width="17" height="12" rx="2"/><path d="M3.5 10h17M7 14.5h4"/>',
  azure: '<path d="M10 4 4.5 18.5h4.2L14 4zM14.5 9.5 19.5 20H8.5l6-3.6"/>',
  tenant: '<path d="M4.5 20V7.5L12 4l7.5 3.5V20"/><path d="M9 20v-4.5h6V20M8.5 10h1M14.5 10h1M8.5 13h1M14.5 13h1"/>',
  changes: '<path d="M4 17l5-5 4 3.5L20 8"/><path d="M15 8h5v5"/>',
  shield: '<path d="M12 3.5 5 6.2v5.3c0 4.4 3 7.6 7 9 4-1.4 7-4.6 7-9V6.2z"/><path d="m9.2 12 2 2 3.8-4"/>',
  report: '<path d="M7 3.5h7l4.5 4.5v12a.5.5 0 0 1-.5.5H7a1 1 0 0 1-1-1v-15a1 1 0 0 1 1-1Z"/><path d="M14 3.5V8h4.5M9 13h6M9 16.5h6"/>',
  tools: '<path d="M14.5 6.5a3.5 3.5 0 0 0 4.6 4.6l-8.4 8.4a2.1 2.1 0 0 1-3-3l8.4-8.4a3.5 3.5 0 0 0-1.6-1.6Z"/><path d="m14.7 4.2 1.9 1.9-.8 2.4 2.4-.8 1.9 1.9"/>',
  portfolio: '<rect x="3.5" y="7" width="17" height="12.5" rx="2"/><path d="M9 7V5.5A1.5 1.5 0 0 1 10.5 4h3A1.5 1.5 0 0 1 15 5.5V7M3.5 12.5h17"/>',
  key: '<circle cx="8" cy="15.5" r="3.5"/><path d="m10.5 13 8-8M16 7.5l2 2M14 9.5l1.5 1.5"/>',
  settings: '<circle cx="12" cy="12" r="3"/><path d="M12 3.5v2.2M12 18.3v2.2M20.5 12h-2.2M5.7 12H3.5M18 6l-1.6 1.6M7.6 16.4 6 18M18 18l-1.6-1.6M7.6 7.6 6 6"/>',
  search: '<circle cx="11" cy="11" r="6.5"/><path d="m16 16 4 4"/>',
  theme: '<circle cx="12" cy="12" r="7.5"/><path d="M12 4.5v15a7.5 7.5 0 0 0 0-15Z" fill="currentColor"/>',
  bell: '<path d="M6.5 16.5V11a5.5 5.5 0 0 1 11 0v5.5l1.5 2H5z"/><path d="M10 20.5h4"/>',
  refresh: '<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3"/><path d="M19.5 4.5v4h-4"/>',
  export: '<path d="M12 4v11M7.5 8.5 12 4l4.5 4.5"/><path d="M5 14.5V19a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-4.5"/>',
  chev: '<path d="m9.5 6 6 6-6 6"/>',
  back: '<path d="m14.5 6-6 6 6 6"/>',
  ext: '<path d="M14 4h6v6M20 4l-8.5 8.5M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/>',
  copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V5.5A1.5 1.5 0 0 0 14.5 4h-9A1.5 1.5 0 0 0 4 5.5v9A1.5 1.5 0 0 0 5.5 16H8"/>',
  check: '<path d="m5 12.5 4.5 4.5L19 7.5"/>',
  warn: '<path d="M12 4 3 19.5h18z"/><path d="M12 10v4.5M12 17.2v.1"/>',
  info: '<circle cx="12" cy="12" r="8.5"/><path d="M12 11v5.5M12 7.8v.1"/>',
  mail: '<rect x="3.5" y="5.5" width="17" height="13" rx="2"/><path d="m4 7 8 6 8-6"/>',
  apple: '<path d="M15.5 6.8c-1.2 0-2 .7-3.5.7s-2.3-.7-3.5-.7C6.7 6.8 5 8.4 5 11.4c0 3.9 2.6 8.1 4.4 8.1 1 0 1.4-.6 2.6-.6s1.6.6 2.6.6c1.8 0 4.4-4.2 4.4-8.1 0-3-1.7-4.6-3.5-4.6Z"/><path d="M12.5 5.5c.3-1.3 1.3-2 2.3-2.1"/>',
  calendar: '<rect x="4" y="5.5" width="16" height="14.5" rx="2"/><path d="M4 10h16M8.5 3.5v4M15.5 3.5v4"/>',
  copilot: '<path d="M8 4.5h6.5a3 3 0 0 1 2.9 2.2L19.8 15a3 3 0 0 1-2.9 3.8H9.5a3 3 0 0 1-2.9-2.2L4.2 8.3A3 3 0 0 1 7.1 4.5Z"/><circle cx="10" cy="12" r="1"/><circle cx="14" cy="12" r="1"/>',
  link: '<path d="M10 14a4 4 0 0 0 5.7 0l3-3A4 4 0 0 0 13 5.3l-1 1"/><path d="M14 10a4 4 0 0 0-5.7 0l-3 3A4 4 0 0 0 11 18.7l1-1"/>',
  lock: '<rect x="5" y="10.5" width="14" height="10" rx="2"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5"/>',
  bolt: '<path d="M13 3 5.5 13.5H12L11 21l7.5-10.5H12z"/>',
  code: '<path d="m8.5 7.5-5 4.5 5 4.5M15.5 7.5l5 4.5-5 4.5M13.5 5l-3 14"/>',
  globe: '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c2.4 2.6 3.5 5.4 3.5 8.5s-1.1 5.9-3.5 8.5c-2.4-2.6-3.5-5.4-3.5-8.5S9.6 6.1 12 3.5Z"/>',
  clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  user: '<circle cx="12" cy="8.5" r="3.7"/><path d="M5 20c.8-3.6 3.6-5.7 7-5.7s6.2 2.1 7 5.7"/>',
  plug: '<path d="M9 3.5V8M15 3.5V8M6.5 8h11v3a5.5 5.5 0 0 1-11 0zM12 16.5v4"/>',
  play: '<path d="M8 5.5v13l10.5-6.5z"/>',
  tv: '<rect x="3.5" y="5" width="17" height="11.5" rx="2"/><path d="M9 20h6M12 16.5V20"/>',
  filter: '<path d="M4 6h16M7 12h10M10 18h4"/>',
  eye: '<path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12Z"/><circle cx="12" cy="12" r="3"/>',
  doc: '<path d="M7 3.5h7l4.5 4.5v12a.5.5 0 0 1-.5.5H7a1 1 0 0 1-1-1v-15a1 1 0 0 1 1-1Z"/><path d="M14 3.5V8h4.5"/>',
  table: '<rect x="3.5" y="4.5" width="17" height="15" rx="2"/><path d="M3.5 9.5h17M3.5 14.5h17M9.5 9.5v10"/>',
  json: '<path d="M8 4.5c-2 0-2.5 1-2.5 2.5v2.5c0 1.2-.8 2-2 2.5 1.2.5 2 1.3 2 2.5V17c0 1.5.5 2.5 2.5 2.5M16 4.5c2 0 2.5 1 2.5 2.5v2.5c0 1.2.8 2 2 2.5-1.2.5-2 1.3-2 2.5V17c0 1.5-.5 2.5-2.5 2.5"/>',
  md: '<rect x="3" y="6" width="18" height="12" rx="2"/><path d="M6.5 15V9l2.5 3 2.5-3v6M16 9v6M14 13l2 2 2-2"/>',
  pdf: '<path d="M7 3.5h7l4.5 4.5v12a.5.5 0 0 1-.5.5H7a1 1 0 0 1-1-1v-15a1 1 0 0 1 1-1Z"/><path d="M9 16v-4h1.3a1.2 1.2 0 0 1 0 2.4H9M13.2 16v-4h.8a2 2 0 0 1 0 4z"/>',
  board: '<rect x="4" y="3.5" width="16" height="17" rx="2"/><circle cx="8.5" cy="9" r="1.3"/><circle cx="8.5" cy="13.5" r="1.3"/><path d="M11.5 9h5M11.5 13.5h5M8 17.5h8"/>',
  pkg: '<path d="m12 3.5 8 4v9l-8 4-8-4v-9z"/><path d="m4 7.5 8 4 8-4M12 11.5v9"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2.5v2M12 19.5v2M2.5 12h2M19.5 12h2M5.3 5.3l1.4 1.4M17.3 17.3l1.4 1.4M5.3 18.7l1.4-1.4M17.3 6.7l1.4-1.4"/>'
};
function icon(name, size) {
  const s = size || 18;
  return `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[name] || ICONS.info}</svg>`;
}
function hydrateIcons(root) { (root || document).querySelectorAll('[data-icon]').forEach(el => { el.innerHTML = icon(el.dataset.icon, +el.dataset.size || 18); el.style.display = 'inline-grid'; }); }

// ---------------------------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------------------------
const $ = (s, r) => (r || document).querySelector(s);
const $$ = (s, r) => Array.from((r || document).querySelectorAll(s));
function esc(v) { if (v === null || v === undefined) return ''; return String(v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]); }
const num = n => (n === null || n === undefined || n === '') ? '' : Number(n).toLocaleString('en-GB');
const plural = (n, w, p) => `${num(n)} ${n === 1 ? w : (p || w + 's')}`;
function initials(name) { const p = String(name || '?').replace(/[^A-Za-z ]/g, ' ').trim().split(/\s+/); return ((p[0] || '?')[0] + (p.length > 1 ? p[p.length - 1][0] : '')).toUpperCase(); }
const PALETTE = ['#0A5BD3', '#12A6B9', '#7A4FD6', '#C2367A', '#D9822B', '#2F8F5B', '#3E64C9', '#B04A2E', '#0E7C86', '#6B5BD6'];
function colourFor(s) { let h = 0; for (const c of String(s)) h = (h * 31 + c.charCodeAt(0)) >>> 0; return PALETTE[h % PALETTE.length]; }
function avatar(name, size) { const z = size || 22; return `<span class="avatar" style="width:${z}px;height:${z}px;font-size:${Math.round(z * .42)}px;background:${colourFor(name)}">${esc(initials(name))}</span>`; }
function sevClass(s) { return ({ High: 'high', Medium: 'med', Low: 'low', Info: 'na' })[s] || 'na'; }
function sevPill(s) { return `<span class="pill p-${sevClass(s)}">${esc(s)}</span>`; }
function statusPill(v) {
  const t = String(v == null ? '' : v);
  const good = /^(ok|pass|good|ready|enabled|compliant|healthy|yes|on|connected|active|true|success|valid)$/i;
  const bad = /^(fail|expired|blocker|high|non-?compliant|suspended|warning|critical|no|false|error|missing|off)$/i;
  const warn = /^(review|expiring|weak|needs work|medium|partial|soft|report-only|grace)/i;
  const cls = good.test(t) ? 'good' : bad.test(t) ? 'high' : warn.test(t) ? 'med' : 'na';
  return `<span class="pill p-${cls}">${esc(t)}</span>`;
}
function daysText(d) { if (d === null || d === undefined || d === '') return ''; if (d < 0) return `${-d} days ago`; if (d === 0) return 'today'; if (d === 1) return 'tomorrow'; return `in ${d} days`; }
function relDays(days) { if (days === null || days === undefined || days === '') return 'never'; if (days <= 0) return 'today'; if (days === 1) return 'yesterday'; if (days < 30) return `${days} days ago`; if (days < 365) return `${Math.round(days / 30)} months ago`; return `${(days / 365).toFixed(1)} years ago`; }
function toast(t) { const el = document.createElement('div'); el.className = 'toast'; el.textContent = t; document.body.appendChild(el); setTimeout(() => el.remove(), 2600); }
function debounce(fn, ms) { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; }

// ---------------------------------------------------------------------------------------------
// Host bridge. Inside the app, WebView2 carries messages to and from PowerShell; in a browser
// (demo, screenshots, tests) the same calls are logged and answered locally.
// ---------------------------------------------------------------------------------------------
const Host = {
  wv: (window.chrome && window.chrome.webview) || null,
  send(msg) { if (this.wv) this.wv.postMessage(msg); else console.info('[host]', JSON.stringify(msg)); },
  inApp() { return !!this.wv; }
};

// Local state: owners, due dates, status, accepted risks, theme. Kept per tenant.
const State = {
  key() { return 'aev2:' + ((Store.d && Store.d.tenant && Store.d.tenant.id) || 'none'); },
  all: {},
  load() { try { this.all = JSON.parse(localStorage.getItem(this.key()) || '{}'); } catch (e) { this.all = {}; } this.all.fix = this.all.fix || {}; },
  save() { try { localStorage.setItem(this.key(), JSON.stringify(this.all)); } catch (e) { } Host.send({ type: 'saveState', state: this.all }); },
  fix(id) { return this.all.fix[id] || {}; },
  setFix(id, patch) { this.all.fix[id] = Object.assign({}, this.all.fix[id], patch); this.save(); }
};

// ---------------------------------------------------------------------------------------------
// Data index: sections by key, people, devices, apps and groups joined across sections
// ---------------------------------------------------------------------------------------------
const Store = {
  d: null, sec: {}, page: {}, users: new Map(), devices: new Map(), apps: new Map(), groups: new Map(),
  load(d) {
    this.d = d; this.sec = {}; this.page = {};
    for (const p of d.pages || []) { this.page[p.name] = p; for (const s of p.sections || []) this.sec[s.key] = s; }
    this.index();
  },
  rows(key) { const s = this.sec[key]; return s ? (s.rows || []) : []; },
  has(key) { const s = this.sec[key]; return !!(s && !s.error); },
  index() {
    const lc = v => String(v || '').toLowerCase();
    const U = new Map();
    const get = upn => { const k = lc(upn); if (!k) return null; if (!U.has(k)) U.set(k, { upn: upn, roles: [], devices: [], findings: [], pim: [], legacy: [], forwarding: [], apps: [] }); return U.get(k); };
    for (const u of this.rows('Users')) Object.assign(get(u.UPN), { user: u, name: u.Name });
    for (const g of this.rows('Guests')) { const e = get(g.Email || g.UPN); if (e) { e.guest = g; e.name = e.name || g.Name; } }
    for (const m of this.rows('MfaUsers')) { const e = get(m.UPN); if (e) e.mfa = m; }
    for (const r of this.rows('PrivilegedRoles')) { if (r.PrincipalType === 'User') { const e = get(r.UpnOrAppId); if (e) e.roles.push(r); } }
    for (const d of this.rows('Devices')) { const e = get(d.User); if (e) e.devices.push(d); }
    for (const r of this.rows('RiskyUsers')) { const e = get(r.UPN); if (e) e.risk = r; }
    for (const p of this.rows('PimActivations')) { const e = get(p.User); if (e) e.pim.push(p); }
    for (const l of this.rows('LegacySignIns')) { const e = get(l.UPN); if (e) e.legacy.push(l); }
    for (const f of this.rows('Forwarding')) { const e = get(f.UPN); if (e) e.forwarding.push(f); }
    for (const m of this.rows('Mailboxes')) { const e = get(m.UPN); if (e) e.mailbox = m; }
    for (const o of this.rows('OneDrive')) { const e = get(o.UPN); if (e) e.onedrive = o; }
    for (const h of this.rows('AdminHygiene')) { const e = get(h.UPN); if (e) e.hygiene = h; }
    for (const c of this.rows('CopilotInactive')) { const e = get(c.UPN); if (e) e.copilotInactive = c; }
    for (const b of this.rows('BreakGlass')) { const e = get(b.UPN); if (e) e.breakGlass = b; }
    for (const a of this.rows('UnusedAdmins')) { const e = get(a.UPN); if (e) e.unused = (e.unused || []).concat(a); }
    const caUsers = (this.d.caModel && this.d.caModel.Users) || [];
    for (const cu of caUsers) { const e = U.get(lc(cu.Upn)); if (e) e.ca = cu; }
    for (const [k, e] of U) if (!e.user && !e.guest) U.delete(k);
    this.users = U;

    const D = new Map();
    for (const d of this.rows('Devices')) D.set(lc(d.Device), { device: d, name: d.Device });
    for (const m of this.rows('Defender')) { const e = D.get(lc(m.Device).split('.')[0]); if (e) e.mde = m; }
    for (const b of this.rows('BitLockerMissing')) { const e = D.get(lc(b.Device)); if (e) e.bitlocker = b; }
    const ap = new Map(this.rows('Autopilot').map(a => [lc(a.Serial), a]));
    for (const e of D.values()) e.autopilot = ap.get(lc(e.device.Serial));
    this.devices = D;

    const A = new Map();
    const ga = n => { const k = lc(n); if (!A.has(k)) A.set(k, { name: n, creds: [], consents: [], saml: null, reg: null, dormant: null }); return A.get(k); };
    for (const r of this.rows('AppRegistrations')) ga(r.App).reg = r;
    for (const c of this.rows('AppCredentials')) ga(c.App).creds.push(c);
    for (const c of this.rows('Consents')) ga(c.App).consents.push(c);
    for (const s of this.rows('SamlCertificates')) ga(s.App).saml = s;
    for (const d of this.rows('DormantApps')) ga(d.App).dormant = d;
    this.apps = A;

    const G = new Map();
    for (const g of this.rows('Groups')) G.set(lc(g.Name), { group: g, name: g.Name });
    for (const t of this.rows('TeamsList')) { const e = G.get(lc(t.Team)); if (e) e.team = t; }
    this.groups = G;

    // Findings get a stable id and framework tags
    this.findings = (this.d.findings || []).map((f, i) => Object.assign({}, f, { id: fid(f), tags: frameworkTags(f) }));
  },
  findingsFor(text) {
    const t = String(text || '').toLowerCase(); if (!t) return [];
    return this.findings.filter(f => (f.finding + ' ' + f.detail).toLowerCase().includes(t));
  },
  tile(page, title) { const p = this.page[page]; if (!p) return null; return (p.tiles || []).find(t => t.title === title) || null; },
  overview(title) { return (this.d.overview || []).find(t => t.title === title) || null; },
  metric(key) { return (this.d.history || []).map(h => ({ date: h.Date, v: h.Metrics ? h.Metrics[key] : null })).filter(p => p.v !== null && p.v !== undefined); }
};
function fid(f) { let h = 0; const s = f.area + '|' + String(f.finding).replace(/\d+/g, '#'); for (const c of s) h = (h * 33 + c.charCodeAt(0)) >>> 0; return 'f' + h.toString(36); }
function frameworkTags(f) {
  const t = (f.finding + ' ' + f.detail).toLowerCase(); const tags = [];
  const map = [
    [/legacy auth/, ['CE: Secure configuration', 'SCuBA MS.AAD.1.1', 'CIS 5.2.2.3']],
    [/mfa|multi-factor/, ['CE: User access control', 'SCuBA MS.AAD.3.1', 'ZT: Identity']],
    [/phishing-resistant/, ['SCuBA MS.AAD.3.6', 'ZT: Identity']],
    [/consent/, ['CE: Malware protection', 'SCuBA MS.AAD.5.2', 'CIS 5.1.5.1']],
    [/global admin|privileged|admin role|standing access/, ['CE: User access control', 'SCuBA MS.AAD.7.4', 'ZT: Identity']],
    [/break-glass/, ['CE: User access control', 'CIS 1.1.2']],
    [/spf|dkim|dmarc/, ['CE: Secure configuration', 'SCuBA MS.EXO.4.1', 'CIS 2.1.9']],
    [/forward/, ['SCuBA MS.EXO.1.1', 'CIS 6.2.1']],
    [/anyone|sharing|reshare/, ['CE: Secure configuration', 'SCuBA MS.SHAREPOINT.1.1', 'ZT: Data']],
    [/bitlocker|encrypt/, ['CE: Secure configuration', 'ZT: Devices']],
    [/patch|update ring|windows 10|out of support/, ['CE: Security update management', 'ZT: Devices']],
    [/defender|sensor|exposure/, ['CE: Malware protection', 'ZT: Devices']],
    [/non-compliant|compliance/, ['CE: Secure configuration', 'ZT: Devices']],
    [/apple|token|certificate|secret/, ['ZT: Infrastructure']],
    [/copilot/, ['ZT: Data']],
    [/inactive|never signed in|disabled account/, ['CE: User access control', 'ZT: Identity']]
  ];
  for (const [rx, tg] of map) if (rx.test(t)) for (const x of tg) if (!tags.includes(x)) tags.push(x);
  return tags.slice(0, 4);
}

// ---------------------------------------------------------------------------------------------
// Router
// ---------------------------------------------------------------------------------------------
const Routes = {};
function route(name, fn) { Routes[name] = fn; }
function go(hash) { if (location.hash === hash) render(); else location.hash = hash; }
function currentRoute() { const h = (location.hash || '#/today').slice(2); const [name, ...rest] = h.split('/'); return { name: name || 'today', arg: rest.map(decodeURIComponent).join('/') }; }
function render() {
  if (!Store.d) return;
  const r = currentRoute(); const fn = Routes[r.name] || Routes.today;
  const main = $('#main');
  main.innerHTML = `<div class="page">${fn(r.arg)}</div>`;
  hydrateIcons(main); bindPage(main);
  main.scrollTop = 0;
  markNav(r.name);
  if (window.afterRender) { const f = window.afterRender; window.afterRender = null; f(main); }
}
function bindPage(root) {
  $$('[data-go]', root).forEach(el => el.addEventListener('click', e => { e.stopPropagation(); go(el.dataset.go); }));
  $$('[data-host]', root).forEach(el => el.addEventListener('click', () => { const m = JSON.parse(el.dataset.host); Host.send(m); if (!Host.inApp()) toast(m.toast || 'In the app this runs: ' + m.type); }));
  $$('[data-copy]', root).forEach(el => el.addEventListener('click', e => { e.stopPropagation(); try { navigator.clipboard.writeText(el.dataset.copy); } catch (x) { } toast('Copied'); }));
  $$('table.t[data-tbl]', root).forEach(t => Table.bind(t));
}

// ---------------------------------------------------------------------------------------------
// Table: sortable, filterable, chips, row links, progressive rendering
// ---------------------------------------------------------------------------------------------
const Table = {
  defs: {}, seq: 0,
  html(rows, opt) {
    opt = opt || {};
    const id = 't' + (++this.seq);
    const cols = opt.cols || Object.keys(rows[0] || {}).filter(c => !c.startsWith('_'));
    this.defs[id] = { rows, cols, opt, sort: opt.sort || null, dir: 1, q: '', chip: null, limit: opt.limit || 60 };
    const chips = opt.chips ? `<div class="split">${opt.chips.map((c, i) => `<button class="chip" data-chip="${i}" data-for="${id}">${esc(c.label)}</button>`).join('')}</div>` : '';
    const tools = opt.tools === false ? '' : `<div class="table-tools"><label class="filter">${icon('search', 15)}<input data-filter="${id}" placeholder="${esc(opt.placeholder || 'Filter this table')}"></label>${chips}<span class="count-label" data-count="${id}"></span>${opt.extraTools || ''}<button class="btn sm subtle" data-csv="${id}">${icon('export', 15)} CSV</button></div>`;
    return `<div class="card flush">${tools}<div class="tbl-wrap" style="${opt.maxh ? 'max-height:' + opt.maxh + 'px' : ''}"><table class="t" data-tbl="${id}"><thead></thead><tbody></tbody></table></div><div class="tbl-more" data-more="${id}"></div></div>`;
  },
  view(def) {
    let r = def.rows;
    if (def.chip !== null && def.opt.chips) r = r.filter(def.opt.chips[def.chip].test);
    if (def.q) { const q = def.q.toLowerCase(); r = r.filter(x => def.cols.some(c => String(x[c] == null ? '' : x[c]).toLowerCase().includes(q))); }
    if (def.sort) { const c = def.sort, d = def.dir; r = r.slice().sort((a, b) => { const x = a[c], y = b[c]; if (x === y) return 0; if (x === null || x === undefined || x === '') return 1; if (y === null || y === undefined || y === '') return -1; return (typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), 'en', { numeric: true })) * d; }); }
    return r;
  },
  cell(def, row, c) {
    const v = row[c]; const f = def.opt.fmt && def.opt.fmt[c];
    if (f) return f(v, row);
    if (typeof v === 'boolean') return v ? `<span class="pill p-good">Yes</span>` : `<span class="faint">No</span>`;
    if (/^(Status|Result|Compliance|Risk|State|Severity|Health)$/.test(c)) return c === 'Severity' ? sevPill(v) : statusPill(v);
    if (/Percent$|Pct$/.test(c) && typeof v === 'number') return `<div class="split"><div class="bar" style="width:70px"><i style="width:${Math.min(100, v)}%"></i></div><span>${v}%</span></div>`;
    if (typeof v === 'number') return num(v);
    if (Array.isArray(v)) return esc(v.join(', '));
    return esc(v);
  },
  draw(t) {
    const id = t.dataset.tbl, def = this.defs[id]; if (!def) return;
    const rows = this.view(def);
    const label = c => (def.opt.labels && def.opt.labels[c]) || c.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/Upn/i, 'UPN');
    t.tHead.innerHTML = '<tr>' + def.cols.map(c => `<th data-col="${esc(c)}">${esc(label(c))}<span class="sort">${def.sort === c ? (def.dir > 0 ? '▲' : '▼') : ''}</span></th>`).join('') + '</tr>';
    const shown = rows.slice(0, def.limit);
    t.tBodies[0].innerHTML = shown.length ? shown.map((r, i) => `<tr class="${def.opt.link ? 'clickable' : ''}" data-i="${def.rows.indexOf(r)}">` + def.cols.map((c, ci) => { const isNum = typeof r[c] === 'number'; const long = typeof r[c] === 'string' && r[c].length > 48; let h = this.cell(def, r, c); if (ci === 0 && def.opt.link) h = `<span class="lnk">${h}</span>`; return `<td class="${isNum ? 'num' : ''}${long ? ' wrap' : ''}">${h}</td>`; }).join('') + '</tr>').join('') : `<tr><td colspan="${def.cols.length}"><div class="empty">${esc(def.opt.empty || 'Nothing to show. That is usually good news.')}</div></td></tr>`;
    const cnt = $(`[data-count="${id}"]`); if (cnt) cnt.textContent = rows.length === def.rows.length ? plural(def.rows.length, 'row') : `${num(rows.length)} of ${num(def.rows.length)}`;
    const more = $(`[data-more="${id}"]`);
    if (more) { more.style.display = rows.length > def.limit ? '' : 'none'; more.innerHTML = `Showing ${num(shown.length)} of ${num(rows.length)} <button class="btn sm" data-moreb="${id}">Show more</button>`; const b = $(`[data-moreb="${id}"]`); if (b) b.onclick = () => { def.limit += 200; this.draw(t); }; }
    $$('th', t).forEach(th => th.onclick = () => { const c = th.dataset.col; if (def.sort === c) def.dir = -def.dir; else { def.sort = c; def.dir = 1; } this.draw(t); });
    if (def.opt.link) $$('tbody tr[data-i]', t).forEach(tr => tr.onclick = () => go(def.opt.link(def.rows[+tr.dataset.i])));
  },
  bind(t) {
    const id = t.dataset.tbl, def = this.defs[id];
    const inp = $(`[data-filter="${id}"]`); if (inp) inp.oninput = debounce(() => { def.q = inp.value; this.draw(t); }, 120);
    $$(`[data-for="${id}"]`).forEach(ch => ch.onclick = () => { const i = +ch.dataset.chip; def.chip = def.chip === i ? null : i; $$(`[data-for="${id}"]`).forEach(x => x.classList.toggle('on', +x.dataset.chip === def.chip)); this.draw(t); });
    const csv = $(`[data-csv="${id}"]`); if (csv) csv.onclick = () => { const rows = this.view(def); const q = v => '"' + String(v == null ? '' : (Array.isArray(v) ? v.join('; ') : v)).replace(/"/g, '""') + '"'; const text = [def.cols.join(',')].concat(rows.map(r => def.cols.map(c => q(r[c])).join(','))).join('\r\n'); Host.send({ type: 'saveFile', name: (def.opt.name || 'aev-table') + '.csv', text }); if (!Host.inApp()) toast(`CSV with ${plural(rows.length, 'row')} ready`); };
    this.draw(t);
  }
};
function section(key, opt) {
  opt = opt || {}; const s = Store.sec[key]; if (!s) return '';
  const title = opt.title || s.title;
  const gap = s.error ? `<div class="gap">${icon('warn', 14)} Not available: ${esc(String(s.error).split('\n')[0])}. See Permissions.</div>` : '';
  return `<div class="section-title">${esc(title)}${opt.sub ? `<span class="sub">${esc(opt.sub)}</span>` : ''}</div>${(opt.desc !== false && s.description) ? `<p class="desc">${esc(opt.desc || s.description)}</p>` : ''}${gap}${Table.html(s.rows || [], Object.assign({ name: key }, opt))}`;
}

// ---------------------------------------------------------------------------------------------
// Charts (hand-drawn SVG)
// ---------------------------------------------------------------------------------------------
const Chart = {
  spark(pts, colour) {
    const v = pts.map(p => +p.v).filter(x => !isNaN(x)); if (v.length < 2) return '';
    const mn = Math.min(...v), mx = Math.max(...v), w = 72, h = 24, r = (mx - mn) || 1;
    const d = v.map((y, i) => `${i ? 'L' : 'M'}${(i / (v.length - 1) * w).toFixed(1)} ${(h - 2 - (y - mn) / r * (h - 4)).toFixed(1)}`).join('');
    return `<svg class="spark" viewBox="0 0 ${w} ${h}" fill="none"><path d="${d}" stroke="${colour || 'var(--accent)'}" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
  },
  line(series, opt) {
    opt = opt || {}; const W = opt.w || 640, H = opt.h || 200, L = 34, R = 10, T = 10, B = 24;
    const all = series.flatMap(s => s.pts.map(p => +p.v)); if (!all.length) return '<div class="empty">No history yet</div>';
    let mn = opt.min !== undefined ? opt.min : Math.min(...all), mx = opt.max !== undefined ? opt.max : Math.max(...all); if (mx === mn) { mx += 1; mn -= 1; }
    const n = Math.max(...series.map(s => s.pts.length)); const X = i => L + i / Math.max(1, n - 1) * (W - L - R); const Y = v => T + (1 - (v - mn) / (mx - mn)) * (H - T - B);
    const ticks = [mn, mn + (mx - mn) / 2, mx];
    let g = ticks.map(t => `<line class="gridline" x1="${L}" x2="${W - R}" y1="${Y(t)}" y2="${Y(t)}"/><text x="${L - 6}" y="${Y(t) + 4}" text-anchor="end">${Math.round(t)}</text>`).join('');
    const dates = series[0].pts.map(p => p.date);
    [0, Math.floor((n - 1) / 2), n - 1].forEach(i => { if (dates[i]) g += `<text x="${X(i)}" y="${H - 6}" text-anchor="${i === 0 ? 'start' : i === n - 1 ? 'end' : 'middle'}">${new Date(dates[i]).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' })}</text>`; });
    const paths = series.map(s => { const d = s.pts.map((p, i) => `${i ? 'L' : 'M'}${X(i).toFixed(1)} ${Y(+p.v).toFixed(1)}`).join(''); const area = opt.area ? `<path d="${d}L${X(s.pts.length - 1)} ${H - B}L${X(0)} ${H - B}Z" fill="${s.colour}" opacity=".08"/>` : ''; const last = s.pts[s.pts.length - 1]; return `${area}<path d="${d}" fill="none" stroke="${s.colour}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/><circle cx="${X(s.pts.length - 1)}" cy="${Y(+last.v)}" r="3.5" fill="${s.colour}"/>`; }).join('');
    const mark = opt.mark !== undefined && opt.mark !== null ? `<line x1="${X(opt.mark)}" x2="${X(opt.mark)}" y1="${T}" y2="${H - B}" stroke="var(--accent)" stroke-dasharray="3 3"/>` : '';
    return `<svg class="chart" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(opt.label || 'Trend chart')}">${g}${paths}${mark}</svg>` + (series.length > 1 ? `<div class="legend">${series.map(s => `<span><i style="background:${s.colour}"></i>${esc(s.name)}</span>`).join('')}</div>` : '');
  },
  ring(pct, colour, size) {
    const r = 32, c = 2 * Math.PI * r, p = Math.max(0, Math.min(100, +pct || 0));
    return `<div class="ring" style="${size ? `width:${size}px;height:${size}px` : ''}"><svg viewBox="0 0 76 76"><circle cx="38" cy="38" r="${r}" fill="none" stroke="var(--surface-3)" stroke-width="7"/><circle cx="38" cy="38" r="${r}" fill="none" stroke="${colour}" stroke-width="7" stroke-linecap="round" stroke-dasharray="${c}" stroke-dashoffset="${c * (1 - p / 100)}"/></svg><b>${pct === null || pct === undefined ? '-' : Math.round(p)}</b></div>`;
  },
  bars(items, opt) {
    opt = opt || {}; const mx = Math.max(1, ...items.map(i => +i.v || 0));
    return `<div>${items.map(i => `<div style="display:grid;grid-template-columns:${opt.lw || 150}px 1fr 64px;gap:10px;align-items:center;padding:5px 0;font-size:13px"><span style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(i.label)}</span><div class="bar" style="height:8px"><i style="width:${(+i.v || 0) / mx * 100}%;background:${i.colour || 'var(--accent)'}"></i></div><span style="text-align:right;font-variant-numeric:tabular-nums" class="muted">${esc(i.text !== undefined ? i.text : num(i.v))}</span></div>`).join('')}</div>`;
  },
  stack(parts) { const t = parts.reduce((a, p) => a + p.v, 0) || 1; return `<div class="stack">${parts.map(p => `<i style="width:${p.v / t * 100}%;background:${p.c}"></i>`).join('')}</div>`; }
};
function scoreColour(s) { return s >= 80 ? 'var(--good)' : s >= 55 ? 'var(--med)' : 'var(--high)'; }
function stateFor(s) { return ({ good: 'good', warn: 'warn', bad: 'bad', info: 'info', na: 'na' })[s] || 'info'; }
function tileHtml(t, opt) {
  opt = opt || {}; if (!t) return '';
  const title = t.title || t.Title, value = t.value !== undefined ? t.value : t.Value, sub = t.detail !== undefined ? t.detail : t.Sub, st = t.state || t.State;
  const spark = opt.metric ? Chart.spark(Store.metric(opt.metric), opt.sparkColour) : '';
  return `<div class="tile ${opt.go ? 'link' : ''}" ${opt.go ? `data-go="${opt.go}"` : ''}><span class="state st-${stateFor(st)}"></span><div class="t">${esc(title)}</div><div class="v">${esc(value)}</div><div class="s">${esc(sub)}</div>${spark}</div>`;
}

// ---------------------------------------------------------------------------------------------
// Command palette (Ctrl+K)
// ---------------------------------------------------------------------------------------------
const Palette = {
  open() { $('#scrim').classList.add('on'); $('#palette').classList.add('on'); const i = $('#palInput'); i.value = ''; this.search(''); setTimeout(() => i.focus(), 10); },
  close() { $('#scrim').classList.remove('on'); $('#palette').classList.remove('on'); },
  items(q) {
    const out = []; const ql = q.toLowerCase();
    const add = (grp, ic, label, sub, hash) => out.push({ grp, ic, label, sub, hash });
    for (const n of NAV.flatMap(g => g.items)) if (!q || n.label.toLowerCase().includes(ql)) add('Pages', n.icon, n.label, 'Go to page', '#/' + n.id);
    if (q.length >= 2) {
      let c = 0; for (const u of Store.users.values()) { if (c > 6) break; if ((u.name + ' ' + u.upn).toLowerCase().includes(ql)) { add('People', 'user', u.name, u.upn, '#/user/' + encodeURIComponent(u.upn)); c++; } }
      c = 0; for (const d of Store.devices.values()) { if (c > 4) break; if ((d.name + ' ' + d.device.User + ' ' + d.device.Model).toLowerCase().includes(ql)) { add('Devices', 'device', d.name, d.device.Model + ' - ' + d.device.User, '#/device/' + encodeURIComponent(d.name)); c++; } }
      c = 0; for (const a of Store.apps.values()) { if (c > 4) break; if (a.name.toLowerCase().includes(ql)) { add('Apps', 'apps', a.name, a.reg ? 'App registration' : 'Enterprise app', '#/app/' + encodeURIComponent(a.name)); c++; } }
      c = 0; for (const g of Store.groups.values()) { if (c > 4) break; if (g.name.toLowerCase().includes(ql)) { add('Groups', 'groups', g.name, g.group.Type, '#/group/' + encodeURIComponent(g.name)); c++; } }
      c = 0; for (const f of Store.findings) { if (c > 4) break; if (f.finding.toLowerCase().includes(ql)) { add('Fix list', 'fix', f.finding, f.severity + ' - ' + f.area, '#/fix/' + f.id); c++; } }
      c = 0; for (const t of TOOLS) { if (c > 4) break; if ((t.name + ' ' + t.desc).toLowerCase().includes(ql)) { add('Toolbox', 'tools', t.name, t.desc, '#/tool/' + t.slug); c++; } }
    }
    const cmds = [['Refresh the estate', 'refresh', { type: 'refresh' }], ['Export a report', 'export', null, '#/reports'], ['Switch theme', 'theme', 'theme'], ['Open TV mode', 'tv', null, '#/dashboards'], ['Check permissions', 'key', null, '#/permissions']];
    for (const c of cmds) if (!q || c[0].toLowerCase().includes(ql)) out.push({ grp: 'Commands', ic: c[1], label: c[0], sub: '', cmd: c[2], hash: c[3] });
    return out.slice(0, 40);
  },
  sel: 0, cur: [],
  search(q) {
    this.cur = this.items(q); this.sel = 0; let grp = '';
    $('#palRes').innerHTML = this.cur.map((it, i) => { const h = it.grp !== grp ? `<div class="grp">${esc(it.grp)}</div>` : ''; grp = it.grp; return `${h}<div class="it ${i === 0 ? 'sel' : ''}" data-i="${i}"><span class="ic">${icon(it.ic, 15)}</span><span>${esc(it.label)}</span><small>${esc(it.sub)}</small></div>`; }).join('') || '<div class="empty">No matches</div>';
    $$('#palRes .it').forEach(el => el.onclick = () => this.run(+el.dataset.i));
  },
  run(i) { const it = this.cur[i]; if (!it) return; this.close(); if (it.cmd === 'theme') toggleTheme(); else if (it.cmd) { Host.send(it.cmd); toast('Refreshing'); } else if (it.hash) go(it.hash); },
  key(e) { if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); this.sel = Math.max(0, Math.min(this.cur.length - 1, this.sel + (e.key === 'ArrowDown' ? 1 : -1))); $$('#palRes .it').forEach((el, i) => el.classList.toggle('sel', i === this.sel)); const s = $('#palRes .it.sel'); if (s) s.scrollIntoView({ block: 'nearest' }); } else if (e.key === 'Enter') this.run(this.sel); else if (e.key === 'Escape') this.close(); }
};
function toggleTheme(force) {
  const t = force || (document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark');
  document.documentElement.dataset.theme = t; try { localStorage.setItem('aev2:theme', t); } catch (e) { }
  Host.send({ type: 'theme', theme: t });
}
