/* AEV 2.0 interface: shared helpers, data index, router, table, charts, palette and host bridge.
   Plain JavaScript, no framework, no network: everything comes from the model the host sends. */
'use strict';

// AEV's engine writes "3 app(s)". People don't, so the interface reads the number and writes it properly.
const VERB1 = { are: 'is', were: 'was', have: 'has', hold: 'holds', expose: 'exposes', expire: 'expires', forward: 'forwards', run: 'runs', report: 'reports', bypass: 'bypasses', look: 'looks', end: 'ends', activate: 'activates', need: 'needs', renew: 'renews', do: 'does' };
function wordy(s) {
  if (typeof s !== 'string' || !/\((s|es|ies)\)/.test(s)) return s; let one = false; s = s.replace(/\b(Microsoft|Office) 365\b/g, '$1 \u0001');
  s = s.replace(/(^|[^\d.,:%/])((\d[\d,]*)(?:(?![.;:]\s)[^\d(]){0,60}?)([A-Za-z]+)\((s|es|ies)\)/g, (m, p, mid, n1, w, suf, at) => { const o = n1 === '1'; if (!at || at < 2) one = o; return p + mid + (o ? w : suf === 'ies' ? w.replace(/y$/, 'ies') : w + suf); });
  s = s.replace(/([A-Za-z]+)\((s|es|ies)\)/g, (m, w, suf) => one ? w : suf === 'ies' ? w.replace(/y$/, 'ies') : w + suf);
  if (one) s = s.replace(/^(1 [^;]*?) (are|were|have|hold|expose|expire|forward|run|report|bypass|look|end|activate|need|renew|do)( or (renew|expire))?\b(?!-)/, (m, a, v, o, v2) => `${a} ${VERB1[v]}${o ? ` or ${VERB1[v2]}` : ''}`).replace(/ they /, ' it ');
  return s.replace(/\u0001/g, '365');
}
function wordyAll(o) { if (Array.isArray(o)) { for (let i = 0; i < o.length; i++) { const v = o[i]; if (typeof v === 'string') { if (v.includes('(s)') || v.includes('es)')) o[i] = wordy(v); } else if (v && typeof v === 'object') wordyAll(v); } } else for (const k in o) { if (k === 'key' || k === 'Sets') continue; const v = o[k]; if (typeof v === 'string') { if (v.includes('(s)') || v.includes('es)')) o[k] = wordy(v); } else if (v && typeof v === 'object') wordyAll(v); } }

// ---------------------------------------------------------------------------------------------
// Icons (Fluent-style strokes, 24 x 24)
// ---------------------------------------------------------------------------------------------
const ICONS = {
  userx: '<circle cx="10" cy="8" r="3.5"/><path d="M3.5 19.5c.8-3.4 3.4-5.5 6.5-5.5 1.6 0 3 .5 4.1 1.4"/><path d="m16 15.5 4 4m0-4-4 4"/>',
  history: '<path d="M4 12a8 8 0 1 0 2.4-5.7L4 8.6"/><path d="M4 4v4.6h4.6"/><path d="M12 8v4.3l2.8 1.7"/>',
  x: '<path d="M6 6l12 12M18 6 6 18"/>',
  pulse: '<path d="M3 12h4l2.5-6 4 12 2.5-6H21"/>',
  undo: '<path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/>',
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

Object.assign(ICONS, {
  server: '<rect x="4" y="4" width="16" height="6.5" rx="1.5"/><rect x="4" y="13.5" width="16" height="6.5" rx="1.5"/><path d="M7.5 7.25h.01M7.5 16.75h.01"/>',
  cost: '<circle cx="12" cy="12" r="8.5"/><path d="M14.5 9.2c-.4-.9-1.4-1.5-2.6-1.5-1.6 0-2.7.9-2.7 2s.9 1.6 2.7 2 2.8.9 2.8 2.1-1.2 2.1-2.8 2.1c-1.3 0-2.4-.6-2.8-1.6M12 6v1.7M12 16.3V18"/>',
  alert: '<path d="M12 4 3 19.5h18z"/><path d="M12 10v4.5M12 17.2v.1"/>',
  x: '<path d="M6 6l12 12M18 6 6 18"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  flag: '<path d="M5 20.5V4.5M5 5h11l-2 4 2 4H5"/>',
  star: '<path d="m12 4 2.4 5 5.6.7-4.1 3.8 1.1 5.5-5-2.8-5 2.8 1.1-5.5L4 9.7 9.6 9z"/>',
  swap: '<path d="M4 8.5h14M14.5 5 18 8.5 14.5 12M20 15.5H6M9.5 12 6 15.5 9.5 19"/>',
  compare: '<rect x="4" y="4.5" width="6.5" height="15" rx="1.5"/><rect x="13.5" y="4.5" width="6.5" height="15" rx="1.5"/><path d="M6 9h2.5M15.5 9H18M15.5 12.5H18"/>',
  net: '<circle cx="12" cy="12" r="2.6"/><circle cx="5" cy="5.5" r="1.8"/><circle cx="19" cy="6" r="1.8"/><circle cx="5.5" cy="18.5" r="1.8"/><circle cx="18.5" cy="18.5" r="1.8"/><path d="m10 10.2-3.6-3.4M14 10.3l3.6-3M10.2 13.9 6.9 17.2M13.9 13.9l3.3 3.3"/>',
  grow: '<path d="M14 4.5h5.5V10M10 19.5H4.5V14M19 5l-6 6M5 19l6-6"/>', shrink: '<path d="M19.5 10H14V4.5M4.5 14H10v5.5M14 10l5.5-5.5M10 14l-5.5 5.5"/>',
  minus: '<path d="M5 12h14"/>', up: '<path d="M12 19V5M6.5 10.5 12 5l5.5 5.5"/>', down: '<path d="M12 5v14M6.5 13.5 12 19l5.5-5.5"/>', note: '<path d="M5 4.5h14v9.5L14 19.5H5z"/><path d="M14 19.5V14h5M8.5 9h7M8.5 12.5h3.5"/>', help: '<path d="M4.5 13v-1.5a7.5 7.5 0 0 1 15 0V13"/><rect x="3.5" y="12.5" width="4" height="6" rx="1.6"/><rect x="16.5" y="12.5" width="4" height="6" rx="1.6"/><path d="M18.5 18.5c0 1.5-1.8 2.3-4.5 2.3"/>', broom: '<path d="m13.5 10.5 6-6.5"/><path d="M11 8.5l4.5 4.2-3 6.8c-3.4.3-6.6-.9-9-3.4 3.300-.6 5.400-2.700 7.500-7.600Z"/><path d="M7.500 18.300l1.700-2.600M10.500 19.300l1-2.800"/>', quiz: '<rect x="4.500" y="3.500" width="15" height="17" rx="2"/><path d="M10 9.300a2.100 2.100 0 1 1 2.900 1.900c-.6.300-.9.700-.9 1.400M12 15.800v.1"/>', pause: '<path d="M9 6v12M15 6v12"/>', chart: '<path d="M4.5 4.5v15h15"/><path d="m8 14.5 3.5-4 3 2.5 4.5-6"/>', columns: '<rect x="4" y="5" width="16" height="14" rx="2"/><path d="M9.5 5v14M14.5 5v14"/>',
  ticket: '<path d="M4 8.5V6a1 1 0 0 1 1-1h14a1 1 0 0 1 1 1v2.5a2.5 2.5 0 0 0 0 5V16a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1v-2.5a2.5 2.5 0 0 0 0-5Z"/>'
});

// ---------------------------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------------------------
const $ = (s, r) => (r || document).querySelector(s);
const $$ = (s, r) => Array.from((r || document).querySelectorAll(s));
function esc(v) { if (v === null || v === undefined) return ''; return String(v).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]); }
const num = n => (n === null || n === undefined || n === '' || isNaN(n)) ? (n === null || n === undefined ? '' : String(n)) : Number(n).toLocaleString('en-GB');
const plural = (n, w, p) => `${num(n)} ${n === 1 ? w : (p || w + 's')}`;
function initials(name) { name = String(name || '').replace(/\s*\(.*\)/g, ''); const p = String(name || '?').replace(/[^A-Za-z0-9 ]/g, ' ').trim().split(/\s+/); return ((p[0] || '?')[0] + (p.length > 1 ? p[p.length - 1][0] : '')).toUpperCase(); }
const PALETTE = ['#0B5CD6', '#0A7583', '#6D4BD2', '#B8326E', '#A35A0C', '#2B8556', '#3459C0', '#A3442A', '#11727C', '#5C51C6'];
function colourFor(s) { let h = 0; for (const c of String(s)) h = (h * 31 + c.charCodeAt(0)) >>> 0; return PALETTE[h % PALETTE.length]; }
function avatar(name, size) { const z = size || 22; return `<span class="avatar" style="width:${z}px;height:${z}px;font-size:${Math.round(z * .42)}px;background:${colourFor(name)}" aria-hidden="true">${esc(initials(name))}</span>`; }
const SEV = { High: 'red', Medium: 'amber', Low: 'slate', Info: 'grey' };
function sevTag(s) { return `<span class="tag t-${SEV[s] || 'grey'}">${esc(s)}</span>`; }
// Status words map to a dot colour; text stays readable on its own (colour is never the only signal)
function statusKind(v) {
  const t = String(v == null ? '' : v).toLowerCase();
  if (/^(ok|pass|passed|good|ready|enabled|compliant|healthy|yes|on|connected|active|true|success|valid|registered|applies|service operational|fixed|done|in use)$/.test(t)) return 'good';
  if (/^(fail|failed|expired|blocker|high|noncompliant|non-compliant|suspended|critical|no|false|error|missing|off|disconnected|offline|unhealthy|not registered|service degradation|service interruption|at risk|blocked|lockedout|not escrowed|not set up)$/.test(t) || t.startsWith('expired')) return 'bad';
  if (/^(review|expiring|weak|needs work|medium|partial|warning|grace|report-only|investigating|in grace|soft fail|soft|restoring|eligible|in progress|non urgent|nonurgent|out of sync)/.test(t) || t.includes('warning')) return 'warn';
  return 'na';
}
function statusDot(v, label) { const k = statusKind(v); return `<span class="st ${k}"><i></i>${esc(label !== undefined ? label : v)}</span>`; }
function daysText(d) { if (d === null || d === undefined || d === '') return ''; if (d < -1) return `${-d} days ago`; if (d === -1) return 'yesterday'; if (d === 0) return 'today'; if (d === 1) return 'tomorrow'; return `in ${d} days`; }
function relDays(days) { if (days === null || days === undefined || days === '') return 'never'; if (days <= 0) return 'today'; if (days === 1) return 'yesterday'; if (days < 45) return `${days} days ago`; if (days < 400) return `${Math.round(days / 30)} months ago`; return `${(days / 365).toFixed(1)} years ago`; }
function shortDate(iso) { if (!iso) return ''; const d = new Date(String(iso).replace(' ', 'T')); if (isNaN(d)) return String(iso); return d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }); }
// Engine values as people say them: InProgress, windowsHelloForBusiness, 2026-12-28 11:19
const SAY = { InProgress: 'In progress', NotStarted: 'Not started', windowsHelloForBusiness: 'Windows Hello', fido2: 'passkey', Fido2: 'Passkey (FIDO2)', x509CertificateMultiFactor: 'certificate', x509CertificateSingleFactor: 'certificate (one factor)', deviceBasedPush: 'phone sign-in', temporaryAccessPassOneTime: 'Temporary Access Pass (one use)', temporaryAccessPassMultiUse: 'Temporary Access Pass', microsoftAuthenticatorPush: 'Authenticator prompt', softwareOath: 'app code', hardwareOath: 'hardware token', sms: 'text', voice: 'call', federatedMultiFactor: 'federated MFA', federatedSingleFactor: 'federated sign-in', DoNotEnforce: 'Not enforced', OfficeCommunicationsOnline: 'Teams', 'Os': 'OS', Saml: 'SAML', 'None / OIDC': 'OpenID Connect or none', ExternalUserAndGuestSharing: 'Anyone', InGuestPatch: 'Updates in the server', 'Win32 Lob': 'Win32 app', 'Microsoft Authenticator Push': 'Authenticator prompt', 'Windows Hello For Business': 'Windows Hello', 'Software One Time Passcode': 'App code', 'Mobile Phone': 'Text or call', 'Alternate Mobile Phone': 'Text or call to a second number', 'Office Phone': 'Call to an office phone', 'Hardware One Time Passcode': 'Hardware token', Push: 'Authenticator prompt', Sms: 'Text', uksouth: 'UK South', ukwest: 'UK West', westeurope: 'West Europe', northeurope: 'North Europe', eastus: 'East US', eastus2: 'East US 2', southeastasia: 'Southeast Asia', uaenorth: 'UAE North' };
function sayValue(v, c) {
  if (typeof v !== 'string' || !v) return v; if (SAY[v]) return SAY[v];
  if (c === 'Allows') return v.split(';').map(x => x.trim().split(',').map(y => SAY[y.trim()] || y.trim()).join(' + ')).join('; ');
  if (c === 'Methods') return v.split(/[;,] /).map(x => SAY[x] || x.replace(/^Microsoft /, '')).join(', ');
  if (/^(Type|ResourceType)$/.test(c) && /^microsoft\.[a-z.]+\//i.test(v)) return azType(v);
  if (/^(Category|Status|State|Activity|SsoMode|Services|Enforcement|RiskDetail)$/.test(c) && /^[A-Z][a-z]+([A-Z][a-z]+)+$/.test(v)) return v.replace(/([a-z])([A-Z])/g, (m, a, b) => a + ' ' + b.toLowerCase());
  if (c === 'Category' && / For | Or /.test(v)) return v.replace(/ [A-Z]/g, m => m.toLowerCase());
  if (c === 'Scope' && /^[0-9a-f]{8}-[0-9a-f-]{27}$/i.test(v)) { const x = Store.rows('AzSubscriptions').find(r => r.SubscriptionId === v); return x ? x.Subscription : v; }
  if (c === 'TopTypes') return v.replace(/\b(virtualmachines|vaults|machines|databases|sites|networksecuritygroups|storageaccounts|disks|publicipaddresses|networkinterfaces|virtualnetworks)\b/g, m => azType('x/' + m).toLowerCase().replace(/arc|sql|nsg/g, q => q.toUpperCase().replace('ARC', 'Arc')));
  return v;
}
const AZ_TYPES = { disks: 'Disks', networkinterfaces: 'Network interfaces', 'hybridcompute/machines': 'Arc servers', machines: 'Arc servers', virtualmachines: 'Virtual machines', storageaccounts: 'Storage accounts', networksecuritygroups: 'Network security groups', vaults: 'Vaults', 'keyvault/vaults': 'Key vaults', 'recoveryservices/vaults': 'Backup vaults', publicipaddresses: 'Public IP addresses', sites: 'Web apps', databases: 'SQL databases', virtualnetworks: 'Virtual networks', serverfarms: 'App Service plans', workspaces: 'Log Analytics workspaces', servers: 'SQL servers', snapshots: 'Disk snapshots', loadbalancers: 'Load balancers', virtualnetworkgateways: 'VPN gateways', automationaccounts: 'Automation accounts', userassignedidentities: 'Managed identities' };
function azType(v) { const k = String(v).toLowerCase().replace(/^microsoft\./, ''); return AZ_TYPES[k] || AZ_TYPES[k.split('/').pop()] || sentence(k.split('/').pop()); }
const sentence = s => s ? s[0].toUpperCase() + s.slice(1) : s;
// A date the way you'd say it. The exact one is in the tooltip and the panel.
const DATE_RX = /^\d{4}-\d\d-\d\d([ T]\d\d:\d\d(:\d\d(\.\d+)?)?(Z|[+-]\d\d:\d\d)?)?$/;
function nearDate(v) {
  const s = String(v); const d = new Date(s.length > 10 ? s.replace(' ', 'T') : s + 'T12:00'); if (isNaN(d)) return s; const now = new Date(); const days = Math.round((new Date(now.toDateString()) - new Date(d.toDateString())) / 864e5); const t = s.length > 10 ? d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }) : '';
  if (days === 0) return t ? 'Today ' + t : 'Today'; if (days === 1) return t ? 'Yesterday ' + t : 'Yesterday'; if (days === -1) return 'Tomorrow'; if (days > 1 && days < 7) return d.toLocaleDateString('en-GB', { weekday: 'short' }) + (t ? ' ' + t : ''); return d.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: d.getFullYear() === now.getFullYear() && Math.abs(days) < 200 ? undefined : 'numeric' });
}
function longDate(v) { const s = String(v); const d = new Date(s.length > 10 ? s.replace(' ', 'T') : s + 'T12:00'); return isNaN(d) ? s : d.toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric' }) + (s.length > 10 ? ' at ' + d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }) : ''); }
function toast(t, err) { $$('.toast').forEach(x => x.remove()); const el = document.createElement('div'); el.className = 'toast' + (err ? ' err' : ''); el.setAttribute('role', 'status'); el.textContent = t; document.body.appendChild(el); setTimeout(() => el.remove(), err ? 6000 : 2800); }
function debounce(fn, ms) { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; }
function healthCurve(h, m, l, k) { return Math.round(100 / (1 + ((10 * h) + (3 * m) + l) / (k || 200))); }
function healthColour(s) { return s >= 80 ? 'var(--s-good)' : s >= 55 ? 'var(--s-warn)' : 'var(--s-bad)'; }
function healthWord(s) { return s >= 80 ? 'Healthy' : s >= 55 ? 'Needs attention' : 'At risk'; }
function findingKey(area, finding) { return `${area}|${String(finding).replace(/\d+(\.\d+)?/g, 'N')}`; }

// ---------------------------------------------------------------------------------------------
// Host bridge. Inside the app, WebView2 carries messages to PowerShell; in a browser (demo, tests,
// screenshots) the same calls are logged and answered locally.
// ---------------------------------------------------------------------------------------------
const Host = {
  wv: (window.chrome && window.chrome.webview) || null,
  send(msg) { if (this.wv) this.wv.postMessage(msg); else console.info('[host]', JSON.stringify(msg).slice(0, 300)); },
  inApp() { return !!this.wv; },
  act(msg, what) { this.send(msg); if (!this.inApp()) toast(what || 'In the app this runs on your PC'); }
};

// ---------------------------------------------------------------------------------------------
// Tracker: owners, due dates, status and accepted risks. The same store the classic interface uses
// (Settings.Actions and Settings.Risk, keyed by area and finding), so both interfaces agree.
// The demo tenant keeps its tracker in the page only, so it never touches your real settings.
// ---------------------------------------------------------------------------------------------
const Tracker = {
  actions: {}, risk: {}, local: false,
  load(d) {
    this.local = !!d.demo || !Host.inApp();
    this.actions = Object.assign({}, (d.tracker && d.tracker.actions) || {}); this.risk = Object.assign({}, (d.tracker && d.tracker.risk) || {});
    if (this.local) { try { const s = JSON.parse(localStorage.getItem('aev2:tracker:' + d.tenant.id) || 'null'); if (s) { this.actions = s.actions || {}; this.risk = s.risk || {}; } } catch (e) { } }
  },
  persist() { if (this.local) try { localStorage.setItem('aev2:tracker:' + Store.d.tenant.id, JSON.stringify({ actions: this.actions, risk: this.risk })); } catch (e) { } },
  action(f) { return this.actions[f.key] || {}; },
  riskOf(f) { const r = this.risk[f.key]; if (!r) return null; if (r.Until && new Date(r.Until) < new Date(new Date().toDateString())) return null; return r; },
  status(f) { if (this.riskOf(f)) return 'Accepted'; return this.action(f).Status || 'Open'; },
  setAction(f, patch) {
    const a = Object.assign({ Owner: '', Due: '', Status: 'Open', Ticket: '', Notes: '' }, this.actions[f.key], patch, { Finding: f.finding });
    this.actions[f.key] = a; this.persist();
    if (!this.local) Host.send({ type: 'setAction', key: f.key, action: a });
  },
  setRisk(f, risk) {
    if (risk) this.risk[f.key] = Object.assign({ Finding: f.finding, On: new Date().toISOString().slice(0, 10) }, risk); else delete this.risk[f.key];
    this.persist();
    if (!this.local) Host.send({ type: 'setRisk', key: f.key, risk: risk ? this.risk[f.key] : null });
  },
  open(f) { const s = this.status(f); return s !== 'Done' && s !== 'Accepted'; }
};

// ---------------------------------------------------------------------------------------------
// Data index: sections by key; people, devices, apps and groups joined across sections; areas
// ---------------------------------------------------------------------------------------------
const AREAS = [
  { id: 'identity', label: 'People', short: 'People', icon: 'people', areas: ['Identity', 'Users'], go: '#/people' },
  { id: 'security', label: 'Security', short: 'Security', icon: 'shield', areas: ['Security'], go: '#/access' },
  { id: 'devices', label: 'Devices', short: 'Devices', icon: 'device', areas: ['Devices'], go: '#/devices' },
  { id: 'apps', label: 'Apps', short: 'Apps', icon: 'apps', areas: ['Apps'], go: '#/apps' },
  { id: 'data', label: 'Data and sharing', short: 'Data', icon: 'data', areas: ['Collaboration', 'Exchange', 'Usage', 'Groups'], go: '#/data' },
  { id: 'licences', label: 'Licences and cost', short: 'Licences', icon: 'licence', areas: ['Licences'], go: '#/licences' },
  { id: 'azure', label: 'Azure and servers', short: 'Azure', icon: 'azure', areas: ['Azure', 'Servers'], go: '#/azure' },
  { id: 'tenant', label: 'Tenant and health', short: 'Tenant', icon: 'tenant', areas: ['Tenant', 'Service health', 'Service Health'], go: '#/tenant' }
];
const Store = {
  d: null, sec: {}, page: {}, users: new Map(), devices: new Map(), apps: new Map(), groups: new Map(), findings: [],
  load(d) {
    this.d = d; this.sec = {}; this.page = {}; this._unusual = this._cov = this._roles = this._names = null; Lookup.clear(); Demo._g = null; Privacy.set = null;
    // PowerShell writes a list of one as a bare value, so make the lists lists again
    const cm = d.caModel; if (cm) { const L = v => v === null || v === undefined || v === '' ? [] : Array.isArray(v) ? v : typeof v === 'object' ? Object.values(v).filter(x => typeof x === 'string') : [v]; cm.Policies = [].concat(cm.Policies || []); cm.Users = [].concat(cm.Users || []); cm.Users.forEach(u => { u.Groups = L(u.Groups); u.Roles = L(u.Roles); }); cm.Policies.forEach(p => ['IncUsers', 'ExcUsers', 'IncGroups', 'ExcGroups', 'IncRoles', 'ExcRoles', 'Apps', 'ExcApps', 'Platforms', 'ExcPlatforms', 'ClientApps', 'Locations', 'ExcLocations', 'SignInRisk', 'UserRisk', 'Grant'].forEach(k => { p[k] = L(p[k]); })); }
    // A snapshot taken before Azure or Exchange was connected scored fewer things, so its score isn't comparable. Leave it out of the trend.
    const H = d.history = [].concat(d.history || []); if (H.length > 1) { const x = H[H.length - 1].Extras || ''; H.slice(0, -1).forEach(h => { if (h.Extras !== undefined && h.Extras !== null && h.Extras !== x && h.Metrics) { const same = !x && h.Core; ['HealthScore', 'HighFindings', 'MediumFindings', 'PriorityFindings'].forEach(k => { h.Metrics[k] = same ? h.Core[k] : null; }); } }); }
    wordyAll(d.pages); wordyAll(d.findings); wordyAll(d.overview);
    // a blank in a column of words is an empty word, so the rest of the interface never trips over it
    for (const p of d.pages || []) for (const s of p.sections || []) { const R = s.rows = [].concat(s.rows || []).filter(r => r && typeof r === 'object'); const kinds = {}; for (const r of R) for (const k in r) if (!kinds[k] && r[k] !== null && r[k] !== undefined) kinds[k] = typeof r[k]; for (const r of R) for (const k in kinds) if (kinds[k] === 'string' && (r[k] === null || r[k] === undefined)) r[k] = ''; }
    for (const p of d.pages || []) { this.page[p.name] = p; for (const s of p.sections || []) this.sec[s.key] = s; }
    Tracker.load(d);
    this.index();
  },
  rows(key) { const s = this.sec[key]; return s ? (s.rows || []) : []; },
  has(key) { const s = this.sec[key]; return !!(s && !s.error); },
  byName(name) { if (!this._names) { this._names = new Map(); for (const u of this.users.values()) { const k = String(u.name || '').toLowerCase(); if (k && !this._names.has(k)) this._names.set(k, u); } } return this._names.get(String(name || '').toLowerCase()) || null; },
  anyTile(title) { const o = this.overview(title); if (o) return o; for (const p of this.d.pages || []) { const t = (p.tiles || []).find(x => x.title === title); if (t) return t; } return null; },
  tile(page, title) { const p = this.page[page]; return p ? (p.tiles || []).find(t => t.title === title) || null : null; },
  overview(title) { return (this.d.overview || []).find(t => t.title === title) || null; },
  metric(key) { return (this.d.history || []).map(h => ({ date: h.Date, v: h.Metrics ? h.Metrics[key] : null })).filter(p => p.v !== null && p.v !== undefined && !isNaN(+p.v)); },
  // What each area looked like in snapshot h: { high, medium, low, score }, or null when it wasn't kept
  areaThen(a, h) { const L = h && h.Sets && [].concat(h.Sets.Areas || []); if (!L || !L.length) return null; const r = { high: 0, medium: 0, low: 0, seen: false }; for (const x of L) { const q = String(x).split('|'); if (a.areas.includes(q[0])) { r.high += +q[1]; r.medium += +q[2]; r.low += +q[3]; r.seen = true; } } const ex = h.Extras; if (a.id === 'azure' && ex !== undefined && !/Azure/.test(ex)) return null; r.score = healthCurve(r.high, r.medium, r.low, 40); return r; },
  areaSeries(a) { const H = this.d.history || []; const out = H.slice(0, -1).map(h => ({ date: h.Date, v: (this.areaThen(a, h) || {}).score })).filter(p => p.v !== undefined && p.v !== null); if (H.length) out.push({ date: H[H.length - 1].Date, v: this.area(a).score }); return out; },
  azure() { const p = this.page.Azure; return !!(p && (p.sections || []).length); },
  index() {
    const lc = v => String(v || '').toLowerCase();
    const U = new Map();
    const get = upn => { const k = lc(upn); if (!k) return null; if (!U.has(k)) U.set(k, { upn: upn, roles: [], devices: [], pim: [], legacy: [], forwarding: [], unused: [] }); return U.get(k); };
    for (const u of this.rows('Users')) Object.assign(get(u.UPN), { user: u, name: u.Name });
    for (const g of this.rows('Guests')) { const e = get(g.Email); if (e) { e.guest = g; e.name = e.name || g.Name; } }
    for (const m of this.rows('MfaUsers')) { const e = get(m.UPN); if (e) e.mfa = m; }
    for (const r of this.rows('PrivilegedRoles')) if (r.PrincipalType === 'User') { const e = get(r.UpnOrAppId); if (e) e.roles.push(r); }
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
    for (const c of this.rows('CaCoverage')) { const e = get(c.UPN); if (e) e.caGap = c; }
    for (const a of this.rows('UnusedAdmins')) { const e = get(a.UPN); if (e) e.unused.push(a); }
    for (const cu of ((this.d.caModel && this.d.caModel.Users) || [])) { const e = U.get(lc(cu.Upn)); if (e) e.ca = cu; }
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

    this.findings = (this.d.findings || []).map(f => Object.assign({}, f, { key: f.key || findingKey(f.area, f.finding), severity: f.originalSeverity || f.severity, tags: frameworkTags(f) }));
    this.findings.forEach(f => { f.id = 'f' + hash(f.key); });
  },
  openFindings() { return this.findings.filter(f => Tracker.open(f)); },
  area(a) {
    const fs = this.openFindings().filter(f => a.areas.includes(f.area));
    const h = fs.filter(f => f.severity === 'High').length, m = fs.filter(f => f.severity === 'Medium').length, l = fs.filter(f => f.severity === 'Low').length;
    return { findings: fs, high: h, medium: m, low: l, score: healthCurve(h, m, l, 40) };
  },
  findingsFor(...texts) {
    const ts = texts.filter(Boolean).map(t => String(t).toLowerCase());
    return this.findings.filter(f => { const s = (f.finding + ' ' + f.detail).toLowerCase(); return ts.some(t => t.length > 2 && s.includes(t)); });
  }
};
function hash(s) { let h = 0; for (const c of String(s)) h = (h * 33 + c.charCodeAt(0)) >>> 0; return h.toString(36); }
function frameworkTags(f) {
  const t = (f.finding + ' ' + f.detail).toLowerCase(); const tags = [];
  const map = [
    [/legacy auth/, ['Cyber Essentials', 'SCuBA MS.AAD.1.1']], [/no mfa|mfa method|mfa registered|not mfa/, ['Cyber Essentials', 'SCuBA MS.AAD.3.1']],
    [/phishing-resistant/, ['SCuBA MS.AAD.3.6']], [/consent/, ['Cyber Essentials', 'SCuBA MS.AAD.5.2']], [/standing access|admin role assignment|privileged account|global admin/, ['Cyber Essentials', 'SCuBA MS.AAD.7.4']],
    [/break-glass/, ['Cyber Essentials']], [/spf|dmarc/, ['SCuBA MS.EXO.4.1']], [/dkim/, ['SCuBA MS.EXO.3.1']], [/forward/, ['SCuBA MS.EXO.1.1']],
    [/anyone|sharing|reshare/, ['Cyber Essentials', 'SCuBA MS.SHAREPOINT.1.1']], [/bitlocker|encrypt/, ['Cyber Essentials']], [/patch|update ring|windows 10|out of support|end of support/, ['Cyber Essentials']],
    [/defender|sensor|exposure/, ['Cyber Essentials']], [/non-compliant/, ['Cyber Essentials']], [/inactive|never signed in|disabled account/, ['Cyber Essentials']]
  ];
  for (const [rx, tg] of map) if (rx.test(t)) for (const x of tg) if (!tags.includes(x)) tags.push(x);
  const zt = { Identity: 'Identity', Users: 'Identity', Devices: 'Devices', Apps: 'Applications', Collaboration: 'Data', Usage: 'Data', Security: 'Security operations', Azure: 'Infrastructure', Servers: 'Infrastructure' }[f.area];
  if (zt) tags.push('Zero Trust: ' + zt);
  return tags.slice(0, 4);
}

// ---------------------------------------------------------------------------------------------
// Router
// ---------------------------------------------------------------------------------------------
const Routes = {};
function route(name, fn) { Routes[name] = fn; }
function go(hash) { if (location.hash === hash) render(); else location.hash = hash; }
const MOVED = { insights: a => ({ '': 'map/paths', paths: 'map/paths', whatif: 'access/whatif', gaps: 'access/coverage', signins: 'access', score: 'access/score' })[a || ''] || 'access', activity: () => 'config' };
function currentRoute() { const h = (location.hash || '#/today').slice(2); let [name, ...rest] = h.split('/'); if (MOVED[name]) { history.replaceState(null, '', '#/' + MOVED[name](rest.join('/'))); return currentRoute(); } return { name: name || 'today', arg: rest.map(decodeURIComponent).join('/') }; }
let lastRoute = '';
function render(keepScroll) {
  if (!Store.d) return;
  const r = currentRoute(); const fn = Routes[r.name] || Routes.today;
  Focus.drop(); clearInterval(TM.play); TM.play = null;
  const main = $('#main'); const top = main.scrollTop; const same = lastRoute === r.name + '/' + r.arg; lastRoute = r.name + '/' + r.arg;
  let html; try { html = fn(r.arg); } catch (e) { console.error(e); html = `<div class="empty">This page hit a problem: ${esc(e.message)}</div>`; }
  if (main.contains(document.activeElement)) document.activeElement.blur();
  main.innerHTML = `<div class="page${same ? '' : ' enter'}">${html}</div>`;
  hydrateIcons(main); bindPage(main); Focus.add(main); Peek.clear();
  main.scrollTop = (keepScroll || same) ? top : 0;
  markNav(r.name);
  const after = window.afterRender; window.afterRender = null; if (after) after(main);
}
function bindPage(root) {
  $$('[data-go]', root).forEach(el => el.addEventListener('click', e => { if (e.target.closest('a[href],button') && e.target.closest('a[href],button') !== el) return; e.preventDefault(); const s = specFromHash(el.dataset.go); if (s && !e.ctrlKey) return Peek.open(s, el); if (el.closest('#peek')) Peek.close(); go(el.dataset.go); }));
  $$('[data-host]', root).forEach(el => el.addEventListener('click', e => { e.stopPropagation(); const m = JSON.parse(el.dataset.host); const t = m.toast; delete m.toast; if (m.type === 'refresh') window._refreshing = true; Host.act(m, t); }));
  $$('[data-copy]', root).forEach(el => el.addEventListener('click', e => { e.stopPropagation(); try { navigator.clipboard.writeText(el.dataset.copy); } catch (x) { } toast('Copied to the clipboard'); }));
  $$('table.t[data-tbl]', root).forEach(t => Table.bind(t));
  Chart.drawRunways(root); reachable(root);
  $$('li[data-go]', root).forEach(li => { li.setAttribute('tabindex', '0'); li.onkeydown = e => { if (e.key === 'Enter') li.click(); }; });
}
window.addEventListener('resize', debounce(() => Chart.drawRunways(), 150));

// ---------------------------------------------------------------------------------------------
// Table: sort, filter, chips, row links, people and status formatting, progressive rendering
// ---------------------------------------------------------------------------------------------
const Table = {
  defs: {}, seq: 0,
  html(rows, opt) {
    opt = opt || {};
    const id = 't' + (++this.seq); if (this.seq % 200 === 0) Object.keys(this.defs).forEach(k => { if (+k.slice(1) < this.seq - 600 && !$(`[data-tbl="${k}"]`)) delete this.defs[k]; });
    const all = [...new Set(rows.slice(0, 50).flatMap(r => Object.keys(r)))].filter(c => !c.startsWith('_')); const base = (opt.cols || all).filter(c => all.includes(c) || !rows.length); const saved = opt.name && opt.tools !== false ? State.get('cols:' + opt.name, null) : null; const cols = saved && saved.length ? saved.filter(c => all.includes(c)) : base;
    this.defs[id] = { rows, cols: cols.length ? cols : base, all, base, opt, sort: opt.sort || null, dir: opt.dir || 1, q: '', chip: null, limit: opt.limit || 80, only: {}, group: null, shut: new Set(), sel: new Set(), pick: !!opt.name && opt.tools !== false && opt.pick !== false };
    const chips = opt.chips ? opt.chips.map((c, i) => `<button class="chip" data-chip="${i}" data-for="${id}">${esc(c.label)} <span class="c">${rows.filter(c.test).length}</span></button>`).join('') : '';
    const tools = opt.tools === false ? '' : `<div class="tt"><label class="filter">${icon('search', 15)}<input data-filter="${id}" placeholder="${esc(opt.placeholder || 'Filter')}" aria-label="Filter this table"></label>${chips}<span class="count" data-count="${id}"></span>${opt.name && all.length > 3 ? `<button class="btn sm ghost" data-colp="${id}" title="Choose columns">${icon('columns', 15)} Columns</button>` : ''}<button class="btn sm ghost" data-csv="${id}" title="Save as CSV">${icon('export', 15)} CSV</button></div><div class="tfil" data-fil="${id}" hidden></div>`;
    return `<div class="panel tpanel">${tools}<div class="tbl-wrap" style="${opt.maxh === 0 ? 'max-height:none' : opt.maxh ? 'max-height:' + opt.maxh + 'px' : ''}"><table class="t" data-tbl="${id}"><thead></thead><tbody></tbody></table></div><div class="tfoot" data-more="${id}" hidden></div></div>`;
  },
  view(def) {
    let r = def.rows;
    if (def.chip !== null && def.opt.chips) r = r.filter(def.opt.chips[def.chip].test);
    for (const c in def.only) { const want = def.only[c]; r = r.filter(x => want.has(this.key(x[c]))); }
    if (def.q) { const q = def.q.toLowerCase(); r = r.filter(x => def.cols.some(c => String(x[c] == null ? '' : x[c]).toLowerCase().includes(q))); }
    if (def.sort) { const c = def.sort, d = def.dir; r = r.slice().sort((a, b) => { const x = a[c], y = b[c]; if (x === y) return 0; if (x === null || x === undefined || x === '') return 1; if (y === null || y === undefined || y === '') return -1; return (typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), 'en', { numeric: true })) * d; }); }
    return r;
  },
  key: v => v === null || v === undefined || v === '' ? '' : Array.isArray(v) ? v.join(', ') : String(v),
  isPerson: c => /^(User|UPN|Admin|Owner|Principal|InvitedBy|Inviter|Name|Account|Mailbox)$/.test(c),
  cell(def, row, c) {
    const v = row[c]; const f = def.opt.fmt && def.opt.fmt[c];
    if (f) return f(v, row);
    if (v === null || v === undefined || v === '') return '<span class="faint">-</span>';
    if (typeof v === 'boolean') return v ? 'Yes' : '<span class="faint">No</span>';
    if (c === 'Severity' || c === 'Risk' && /^(High|Medium|Low)$/.test(v)) return sevTag(v);
    if (/^(Status|Result|Compliance|State|Health|Impact|Onboarding|Sensor|Exposure|Signal|DKIM|SPF|DMARC|Encrypted)$/.test(c) && typeof v === 'string') return statusDot(v, sayValue(v, c));
    if (/Percent$|Pct$/.test(c) && typeof v === 'number') return `<span class="mini-bar"><span class="b"><i style="width:${Math.min(100, v)}%"></i></span>${v}%</span>`;
    if (/^DaysLeft$/.test(c) && typeof v === 'number') return `<span class="tag t-${v < 0 ? 'red' : v <= 14 ? 'red' : v <= 30 ? 'amber' : 'grey'}">${v < 0 ? 'expired' : v + ' days'}</span>`;
    if (typeof v === 'number') return num(v);
    if (typeof v === 'string' && DATE_RX.test(v)) return `<span title="${esc(longDate(v))}">${esc(nearDate(v))}</span>`;
    if (/^(User|Admin|InvitedBy|Inviter|Who|By|Delegate)$/.test(c) && Store.users.has(String(v).toLowerCase()) && !def.opt.plain) { const u = Store.users.get(String(v).toLowerCase()); return `<span class="who" data-peek="user|${enc(u.upn)}">${avatar(u.name, 24)}${esc(c === 'UPN' ? v : u.name)}</span>`; }
    if (Array.isArray(v)) return esc(v.map(x => sayValue(x, c)).join(', '));
    if ((c === 'Name' || c === 'Admin' || c === 'Principal' || c === 'Owner') && !def.opt.noAvatar && /^[A-Z][a-z]+ [A-Z]/.test(v)) return `<span class="who">${avatar(v, 28)}${esc(v)}</span>`;
    return esc(sayValue(v, c));
  },
  draw(t) {
    const id = t.dataset.tbl, def = this.defs[id]; if (!def) return;
    const rows = this.view(def); if (!def._ix) def._ix = new Map(def.rows.map((r, i) => [r, i]));
    const label = c => (def.opt.labels && def.opt.labels[c]) || (c === 'DaysLeft' ? 'Expires' : words(c));
    const isNumCol = c => rows.slice(0, 20).some(r => typeof r[c] === 'number') && !/Percent$|Pct$|DaysLeft/.test(c);
    const canMenu = def.rows.length > 3 && def.opt.tools !== false;
    t.tHead.innerHTML = '<tr>' + (def.pick ? `<th class="ck"><input type="checkbox" data-all aria-label="Select every row shown"${def.sel.size && rows.every(r => def.sel.has(r)) ? ' checked' : ''}></th>` : '') + def.cols.map(c => `<th scope="col" class="${isNumCol(c) ? 'r' : ''}${def.only[c] ? ' filtered' : ''}" data-col="${esc(c)}" aria-sort="${def.sort === c ? (def.dir > 0 ? 'ascending' : 'descending') : 'none'}">${esc(label(c))}${def.sort === c ? `<span class="s">${def.dir > 0 ? '▲' : '▼'}</span>` : ''}${canMenu ? `<button class="thm" data-hm="${esc(c)}" aria-label="What is in ${esc(label(c))}" title="What is in this column">${icon('filter', 13)}</button>` : ''}</th>`).join('') + '</tr>';
    const shown = rows.slice(0, def.limit);
    const rowHtml = r => `<tr class="go${def.sel.has(r) ? ' picked' : ''}" data-i="${def._ix.get(r)}" tabindex="0">` + (def.pick ? `<td class="ck"><input type="checkbox" data-ck aria-label="Select this row"${def.sel.has(r) ? ' checked' : ''}></td>` : '') + def.cols.map(c => { const v = r[c]; const cls = (typeof v === 'number' && isNumCol(c) ? 'r' : '') + (typeof v === 'string' && v.length > 56 ? ' wrap' : ''); return `<td class="${cls}">${this.cell(def, r, c)}</td>`; }).join('') + '</tr>'; const span = def.cols.length + (def.pick ? 1 : 0);
    const groups = def.group ? [...shown.reduce((m, r) => { const k = this.key(r[def.group]); (m.get(k) || m.set(k, []).get(k)).push(r); return m; }, new Map())] : null; const cnt2 = {}; if (groups) rows.forEach(r => { const k = this.key(r[def.group]); cnt2[k] = (cnt2[k] || 0) + 1; });
    t.tBodies[0].innerHTML = shown.length ? (groups ? groups.sort((a, b) => cnt2[b[0]] - cnt2[a[0]]).map(([k, rs]) => `<tr class="grp"><td colspan="${span}"><button data-gr="${esc(k)}" aria-expanded="${!def.shut.has(k)}">${icon('chev', 13)}<b>${k === '' ? 'Not set' : this.cell(Object.assign({}, def, { opt: Object.assign({}, def.opt, { noAvatar: true }) }), rs[0], def.group)}</b><span>${num(cnt2[k])}</span></button></td></tr>${def.shut.has(k) ? '' : rs.map(rowHtml).join('')}`).join('') : shown.map(rowHtml).join('')) : `<tr><td colspan="${span}"><div class="empty">${esc(def.opt.empty || 'Nothing here. That is usually good news.')}</div></td></tr>`;
    const cnt = $(`[data-count="${id}"]`); if (cnt) cnt.textContent = rows.length === def.rows.length ? plural(def.rows.length, 'row') : `${num(rows.length)} of ${num(def.rows.length)}`;
    const more = $(`[data-more="${id}"]`);
    if (more) { more.hidden = rows.length <= def.limit; more.innerHTML = `Showing ${num(shown.length)} of ${num(rows.length)} <button class="btn sm" data-moreb="${id}">Show ${num(Math.min(250, rows.length - shown.length))} more</button>`; const b = $(`[data-moreb="${id}"]`); if (b) b.onclick = () => { def.limit += 250; this.draw(t); }; }
    this.filterBar(id, def, t, label); this.selBar(id, def, t);
    $$('[data-hm]', t).forEach(b => b.onclick = e => { e.stopPropagation(); this.menu(b, def, b.dataset.hm, t, label, isNumCol); });
    $$('[data-gr]', t).forEach(b => b.onclick = e => { e.stopPropagation(); const k = b.dataset.gr; if (def.shut.has(k)) def.shut.delete(k); else def.shut.add(k); this.draw(t); });
    $$('[data-ck]', t).forEach(b => { b.onclick = e => { e.stopPropagation(); const r = def.rows[+b.closest('tr').dataset.i]; if (e.shiftKey && def._last) { const a = shown.indexOf(def._last), z = shown.indexOf(r); shown.slice(Math.min(a, z), Math.max(a, z) + 1).forEach(x => def.sel.add(x)); } else if (def.sel.has(r)) def.sel.delete(r); else def.sel.add(r); def._last = r; const y = t.parentElement.scrollTop; this.draw(t); t.parentElement.scrollTop = y; const again = $(`tr[data-i="${def._ix.get(r)}"] [data-ck]`, t); if (again) again.focus({ preventScroll: true }); }; });
    const al = $('[data-all]', t); if (al) al.onclick = e => { e.stopPropagation(); if (rows.every(r => def.sel.has(r))) def.sel.clear(); else rows.forEach(r => def.sel.add(r)); this.draw(t); };
    $$('th[data-col]', t).forEach(th => th.onclick = () => { const c = th.dataset.col; if (def.sort === c) def.dir = -def.dir; else { def.sort = c; def.dir = isNumCol(c) ? -1 : 1; } this.draw(t); });
    $$('tbody tr[data-i]', t).forEach(tr => { const open = e => { if (e.target.closest && e.target.closest('a[href],button,input,.ck,[data-peek]')) return; Peek.open(this.spec(def, def.rows[+tr.dataset.i]), tr); }; tr.onclick = open; tr.onkeydown = e => { if (e.key === 'Enter') open(e); }; });
  },
  // The filters in force, each one removable
  filterBar(id, def, t, label) {
    const b = $(`[data-fil="${id}"]`); if (!b) return; const ks = Object.keys(def.only); b.hidden = !ks.length && !def.group;
    b.innerHTML = ks.map(c => { const v = [...def.only[c]]; return `<button class="fchip" data-un="${esc(c)}">${esc(label(c))}: <b>${esc(v.slice(0, 2).map(x => x === '' ? 'not set' : sayValue(x === 'true' ? 'Yes' : x === 'false' ? 'No' : x, c)).join(' or '))}${v.length > 2 ? ` and ${v.length - 2} more` : ''}</b>${icon('x', 12)}</button>`; }).join('') + (def.group ? `<button class="fchip" data-ung>Grouped by <b>${esc(label(def.group))}</b>${icon('x', 12)}</button><button class="linkish" data-fold>${def.shut.size ? 'Open all' : 'Close all'}</button>` : '');
    $$('[data-un]', b).forEach(x => x.onclick = () => { delete def.only[x.dataset.un]; this.draw(t); }); const g = $('[data-ung]', b); if (g) g.onclick = () => { def.group = null; def.shut.clear(); this.draw(t); };
    const f = $('[data-fold]', b); if (f) f.onclick = () => { if (def.shut.size) def.shut.clear(); else this.view(def).forEach(r => def.shut.add(this.key(r[def.group]))); this.draw(t); };
  },
  // What to do with the rows you ticked
  selBar(id, def, t) {
    let bar = $(`[data-sel="${id}"]`); if (!def.sel.size) { if (bar) bar.remove(); return; } const wrap = t.closest('.panel'); if (!wrap) return; if (!bar) { bar = document.createElement('div'); bar.className = 'selbar'; bar.dataset.sel = id; wrap.appendChild(bar); }
    const rows = [...def.sel]; const idc = ['UPN', 'Email', 'User', 'Device', 'App', 'Server', 'VM', 'Site', 'Name', def.cols[0]].find(c => rows[0][c]); const vals = rows.map(r => r[idc]).filter(Boolean); const people = rows.map(r => Store.users.get(String(r.UPN || r.Email || r.User || '').toLowerCase())).filter(Boolean);
    bar.innerHTML = `<b>${num(rows.length)} selected</b><button class="btn sm" data-a="list">${icon('copy', 14)} Copy ${esc(({ UPN: 'addresse', Email: 'addresse', VM: 'VM' })[idc] || words(idc).toLowerCase())}s</button><button class="btn sm" data-a="ps">${icon('code', 14)} Copy for PowerShell</button><button class="btn sm" data-a="csv">${icon('export', 14)} CSV</button>${people.length === 2 ? `<button class="btn sm" data-a="cmp">${icon('compare', 14)} Compare</button>` : ''}<button class="icon-btn" data-a="none" aria-label="Clear the selection">${icon('x', 14)}</button>`;
    $$('[data-a]', bar).forEach(b => b.onclick = e => { e.stopPropagation(); const a = b.dataset.a; if (a === 'none') { def.sel.clear(); this.draw(t); } else if (a === 'list') { copyText(vals.join('\r\n')); toast(`${plural(vals.length, 'line')} copied`); } else if (a === 'ps') { copyText('$items = @(\r\n' + vals.map(v => "    '" + String(v).replace(/'/g, "''") + "'").join('\r\n') + '\r\n)'); toast('Copied as a PowerShell list'); } else if (a === 'cmp') go(`#/compare/${encodeURIComponent(people[0].upn)}/${encodeURIComponent(people[1].upn)}`); else this.csv(def, rows); });
  },
  csv(def, rows) { const q = v => '"' + String(v == null ? '' : (Array.isArray(v) ? v.join('; ') : v)).replace(/"/g, '""').replace(/^([=+@\t])/, "'$1") + '"'; const text = [def.cols.join(',')].concat(rows.map(r => def.cols.map(c => q(r[c])).join(','))).join('\r\n'); Host.act({ type: 'saveFile', name: (def.opt.name || 'aev') + '.csv', text }, `CSV with ${plural(rows.length, 'row')} is ready to save`); },
  // The menu on a column heading: what is in it, filter to a value, sort, group, hide
  menu(btn, def, c, t, label, isNumCol) {
    const old = $('#colmenu'); if (old) { const same = old.dataset.c === c && old.dataset.t === t.dataset.tbl; old.remove(); if (same) return; }
    const rest = this.view(Object.assign({}, def, { only: Object.fromEntries(Object.entries(def.only).filter(([k]) => k !== c)), sort: null })); const numv = rest.map(r => r[c]).filter(v => typeof v === 'number').sort((a, b) => a - b); const isN = numv.length && isNumCol(c) || numv.length > 3 && new Set(numv).size > 8; const cnt = new Map(); rest.forEach(r => { const k = this.key(r[c]); cnt.set(k, (cnt.get(k) || 0) + 1); }); const top = [...cnt].sort((a, b) => b[1] - a[1]); const mx = top.length ? top[0][1] : 1; const uniq = cnt.size; const on = def.only[c];
    const show = v => v === '' ? '<span class="faint">Not set</span>' : v === 'true' ? 'Yes' : v === 'false' ? 'No' : DATE_RX.test(v) ? esc(nearDate(v)) : esc(clip(sayValue(v, c), 34)); const m = document.createElement('div'); m.id = 'colmenu'; m.className = 'colmenu'; m.dataset.c = c; m.dataset.t = t.dataset.tbl; m.setAttribute('role', 'dialog'); m.setAttribute('aria-label', label(c));
    const med = numv.length ? numv[Math.floor((numv.length - 1) / 2)] : 0; const list = !isN && uniq <= Math.max(60, rest.length * .6) || on;
    m.innerHTML = `<div class="cm-h"><b>${esc(label(c))}</b><span>${uniq === rest.length && rest.length > 1 ? 'All different' : plural(uniq, 'different value')}</span></div>${isN ? `<div class="cm-n"><span>Lowest<b>${num(numv[0])}</b></span><span>Middle<b>${num(med)}</b></span><span>Highest<b>${num(numv[numv.length - 1])}</b></span><span>Total<b>${num(Math.round(numv.reduce((a, b) => a + b, 0) * 10) / 10)}</b></span></div>${Viz.histogram(numv, med)}` : ''}${list && !isN ? `<div class="cm-l">${top.slice(0, 40).map(([v, k]) => `<label><input type="checkbox" value="${esc(v)}"${on && on.has(v) ? ' checked' : ''}><i style="width:${Math.max(3, k / mx * 100)}%"></i><span>${show(v)}</span><b>${num(k)}</b></label>`).join('')}${top.length > 40 ? `<p>And ${num(top.length - 40)} more. Use the filter box.</p>` : ''}</div>` : ''}<div class="cm-b"><button data-m="a">${icon('up', 14)} Sort ${isN ? 'low to high' : 'A to Z'}</button><button data-m="d">${icon('down', 14)} Sort ${isN ? 'high to low' : 'Z to A'}</button>${uniq > 1 && uniq < rest.length && uniq <= 200 ? `<button data-m="g">${icon('groups', 14)} ${def.group === c ? 'Stop grouping' : 'Group by this'}</button>` : ''}${def.cols.length > 2 ? `<button data-m="h">${icon('eye', 14)} Hide this column</button>` : ''}</div>`;
    document.body.appendChild(m); const r = btn.getBoundingClientRect(); m.style.left = Math.max(8, Math.min(innerWidth - m.offsetWidth - 8, r.right - m.offsetWidth + 12)) + 'px'; m.style.top = Math.min(innerHeight - m.offsetHeight - 8, r.bottom + 6) + 'px';
    const shut = e => { if (e && (m.contains(e.target) || e.target.closest && e.target.closest('[data-hm]'))) return; m.remove(); document.removeEventListener('pointerdown', shut, true); }; document.addEventListener('pointerdown', shut, true); m.onkeydown = e => { if (e.key === 'Escape') { e.stopPropagation(); m.remove(); btn.focus(); } };
    $$('input', m).forEach(i => i.onchange = () => { const v = new Set($$('input:checked', m).map(x => x.value)); if (v.size) def.only[c] = v; else delete def.only[c]; this.draw(t); });
    $$('[data-m]', m).forEach(b => b.onclick = () => { const a = b.dataset.m; if (a === 'a' || a === 'd') { def.sort = c; def.dir = a === 'a' ? 1 : -1; } else if (a === 'g') { def.group = def.group === c ? null : c; def.shut.clear(); if (def.group) def.limit = Math.max(def.limit, 400); } else { def.cols = def.cols.filter(x => x !== c); if (def.opt.name) State.set('cols:' + def.opt.name, def.cols); } m.remove(); this.draw(t); }); const f = $('input,button', m); if (f) f.focus();
  },
  // What a row opens: the person, device, app or group it is about, or the row itself with every field
  spec(def, r) {
    if (def.opt.peek) return def.opt.peek(r); if (def.opt.link) { const s = specFromHash(def.opt.link(r)); if (s) return s; } const k = def.opt.key || def.opt.name;
    const own = { Users: 'UPN', MfaUsers: 'UPN', Devices: 'Device', NotInDefender: 'Device', AppRegistrations: 'App', Groups: 'Name', TeamsList: 'Team', CaPolicies: 'Policy' }[k];
    if (own && r[own]) { const e = k === 'CaPolicies' ? 'policy|' + enc(r.Policy) : entityFor(own === 'UPN' ? 'User' : own, r[own]); if (e) return e; } if (k === 'ConfigChanges' && r.When) return 'change|' + enc(r.When + r.Name); if (k === 'MessageCentre' && r.Id) return 'message|' + enc(r.Id); if (k === 'HealthChecks') { const f = Store.findings.find(x => x.finding === r.Finding); if (f) return 'finding|' + f.id; } if (k === 'SignInCountries') return 'country|' + r.Country;
    return Peek.row(r, k, def.opt);
  },
  picker(id) {
    const def = this.defs[id], t = $(`[data-tbl="${id}"]`); Dialog.open(`<h3>Choose columns</h3><p>Tick what you want to see. AEV remembers it for this list.</p><div class="colpick">${def.all.map(c => `<label><input type="checkbox" value="${esc(c)}"${def.cols.includes(c) ? ' checked' : ''}> ${esc(words(c))}</label>`).join('')}</div><div class="btns"><button class="btn" data-r>Put it back</button><button class="btn primary" data-ok>Done</button></div>`, d => { const ap = cs => { def.cols = cs; State.set('cols:' + def.opt.name, cs === def.base ? null : cs); this.draw(t); Dialog.close(); }; $('[data-r]', d).onclick = () => ap(def.base); $('[data-ok]', d).onclick = () => { const cs = $$('input:checked', d).map(i => i.value); if (!cs.length) return toast('Keep at least one column', true); ap(def.cols.filter(c => cs.includes(c)).concat(cs.filter(c => !def.cols.includes(c)))); }; });
  },
  bind(t) {
    const id = t.dataset.tbl, def = this.defs[id]; if (!def) return;
    const cp = $(`[data-colp="${id}"]`); if (cp) cp.onclick = () => this.picker(id);
    const inp = $(`[data-filter="${id}"]`); if (inp) inp.oninput = debounce(() => { def.q = inp.value; this.draw(t); }, 120);
    $$(`[data-for="${id}"]`).forEach(ch => ch.onclick = () => { const i = +ch.dataset.chip; def.chip = def.chip === i ? null : i; $$(`[data-for="${id}"]`).forEach(x => x.classList.toggle('on', +x.dataset.chip === def.chip)); this.draw(t); });
    const csv = $(`[data-csv="${id}"]`); if (csv) csv.onclick = () => this.csv(def, this.view(def));
    this.draw(t);
  }
};
function section(key, opt) {
  opt = opt || {}; const s = Store.sec[key]; if (!s) return '';
  const gap = s.error ? `<div class="gapnote">${icon('alert', 15)} Not available: ${esc(String(s.error).split('\n')[0].replace(/^[^-]+- /, ''))}. <a href="#/permissions">Permissions</a></div>` : '';
  return `<div class="sec-title"><h2>${esc(opt.title || s.title)}</h2>${opt.sub ? `<span class="sub">${esc(opt.sub)}</span>` : ''}</div>${opt.desc !== false && (opt.desc || s.description) ? `<p class="sec-desc">${esc(opt.desc || s.description)}</p>` : ''}${gap}${Table.html(opt.rows || s.rows || [], Object.assign({ name: key, key }, opt))}`;
}

// ---------------------------------------------------------------------------------------------
// Charts (hand-drawn SVG)
// ---------------------------------------------------------------------------------------------
const Chart = {
  spark(pts, colour, w, h) {
    const v = pts.map(p => +p.v).filter(x => !isNaN(x)); if (v.length < 2) return '';
    w = w || 64; h = h || 22; const mn = Math.min(...v), mx = Math.max(...v), r = (mx - mn) || 1;
    const d = v.map((y, i) => `${i ? 'L' : 'M'}${(i / (v.length - 1) * w).toFixed(1)} ${(h - 2 - (y - mn) / r * (h - 4)).toFixed(1)}`).join('');
    return `<svg class="spark" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}" fill="none" aria-hidden="true"><path d="${d}" stroke="${colour || 'var(--accent)'}" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
  },
  line(series, opt) {
    opt = opt || {}; const W = opt.w || 640, H = opt.h || 200, L = opt.fmt ? 62 : 36, R = 12, T = 10, B = 24;
    const all = series.flatMap(s => s.pts.map(p => +p.v)); if (!all.length) return '<div class="empty">No history yet. Trends appear after the second refresh.</div>';
    let mn = opt.min !== undefined ? opt.min : Math.min(...all), mx = opt.max !== undefined ? opt.max : Math.max(...all); if (mx === mn) { mx += 1; mn -= 1; }
    const pad = (mx - mn) * .08; if (opt.min === undefined) mn -= pad; if (opt.max === undefined) mx += pad;
    const n = Math.max(...series.map(s => s.pts.length)); const X = i => L + i / Math.max(1, n - 1) * (W - L - R); const Y = v => T + (1 - (v - mn) / (mx - mn)) * (H - T - B);
    const ticks = [mn, mn + (mx - mn) / 2, mx];
    let g = ticks.map(t => `<line class="grid" x1="${L}" x2="${W - R}" y1="${Y(t).toFixed(1)}" y2="${Y(t).toFixed(1)}"/><text x="${L - 8}" y="${(Y(t) + 4).toFixed(1)}" text-anchor="end">${opt.fmt ? opt.fmt(t) : Math.round(t)}</text>`).join('');
    const dates = series[0].pts.map(p => p.date);
    [0, Math.floor((n - 1) / 2), n - 1].forEach(i => { if (dates[i]) g += `<text x="${X(i).toFixed(1)}" y="${H - 6}" text-anchor="${i === 0 ? 'start' : i === n - 1 ? 'end' : 'middle'}">${shortDate(dates[i])}</text>`; });
    const paths = series.map(s => { const d = s.pts.map((p, i) => `${i ? 'L' : 'M'}${X(i).toFixed(1)} ${Y(+p.v).toFixed(1)}`).join(''); const area = opt.area ? `<path d="${d}L${X(s.pts.length - 1)} ${H - B}L${X(0)} ${H - B}Z" fill="${s.colour}" opacity=".08"/>` : ''; const last = s.pts[s.pts.length - 1]; return `${area}<path d="${d}" fill="none" stroke="${s.colour}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/><circle cx="${X(s.pts.length - 1).toFixed(1)}" cy="${Y(+last.v).toFixed(1)}" r="3.5" fill="${s.colour}"/>`; }).join('');
    const mark = opt.mark !== undefined && opt.mark !== null ? `<line x1="${X(opt.mark)}" x2="${X(opt.mark)}" y1="${T}" y2="${H - B}" stroke="var(--accent)" stroke-dasharray="3 3"/>` : '';
    return `<svg class="chart" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(opt.label || 'Trend')}">${g}${paths}${mark}</svg>` + (series.length > 1 ? `<div class="legend">${series.map(s => `<span><i style="background:${s.colour}"></i>${esc(s.name)}</span>`).join('')}</div>` : '');
  },
  ring(pct, colour, size, label) {
    size = size || 64; const r = 26, c = 2 * Math.PI * r, p = Math.max(0, Math.min(100, +pct || 0));
    return `<div class="ring" style="width:${size}px;height:${size}px" role="img" aria-label="${esc(label || '')} ${Math.round(p)} out of 100"><svg viewBox="0 0 64 64"><circle cx="32" cy="32" r="${r}" fill="none" stroke="var(--line-2)" stroke-width="6"/><circle cx="32" cy="32" r="${r}" fill="none" stroke="${colour}" stroke-width="6" stroke-linecap="round" stroke-dasharray="${c.toFixed(1)}" stroke-dashoffset="${(c * (1 - p / 100)).toFixed(1)}"/></svg><b style="font-size:${Math.round(size * .28)}px">${pct === null || pct === undefined ? '-' : Math.round(p)}</b></div>`;
  },
  hbars(items, opt) {
    opt = opt || {}; const mx = opt.max || Math.max(1, ...items.map(i => i.segs ? i.segs.reduce((a, s) => a + s.v, 0) : (+i.v || 0)));
    return `<div class="hbars" style="--lw:${opt.lw || 150}px">${items.map(i => { const segs = i.segs || [{ v: +i.v || 0, c: i.colour || 'var(--accent)' }]; const pk1 = i.peek || Peek.reg(() => ({ title: i.label, icon: 'chart', sub: esc(i.text !== undefined ? i.text : num(i.v)), body: `<p class="pk-say">${esc(i.label)}: ${esc(i.text !== undefined ? i.text : num(i.v))}.</p>` + lines(items.map(x => ({ t: x.label, d: x.text !== undefined ? x.text : num(x.v), dot: x === i ? 'warn' : 'na' }))) })); return `<div class="hb" data-peek="${esc(pk1)}"><span title="${esc(i.label)}">${esc(i.label)}</span><span class="track">${segs.map(s => `<i style="width:${(s.v / mx * 100).toFixed(2)}%;background:${s.c}"></i>`).join('')}</span><span class="v">${esc(i.text !== undefined ? i.text : num(i.v))}</span></div>`; }).join('')}</div>`;
  },
  stack(parts) { const t = parts.reduce((a, p) => a + p.v, 0) || 1; return `<div class="stack">${parts.map(p => `<i style="width:${p.v / t * 100}%;background:${p.c}" title="${esc(p.t || '')}"></i>`).join('')}</div>`; },
  // Runway: things that expire, placed on a time axis from 14 days ago to `days` ahead
  // Drawn after layout at the real width, so labels stay legible at any window size
  _rw: {}, _rwSeq: 0,
  runway(items, opt) { const id = 'rw' + (++this._rwSeq); this._rw[id] = { items, opt: opt || {} }; return `<div class="rw-host" data-rw="${id}" style="min-height:92px"></div>`; },
  drawRunways(root) { $$('.rw-host[data-rw]', root || document).forEach(el => { const r = this._rw[el.dataset.rw]; if (r) el.innerHTML = this.runwaySvg(r.items, Object.assign({}, r.opt, { w: Math.max(320, el.clientWidth) })); }); },
  runwaySvg(items, opt) {
    opt = opt || {}; const days = opt.days || 60, back = Math.max(7, Math.round(days / 5)), W = opt.w || 900, H = 92, L = 6, R = 6, axis = 58;
    const X = d => L + (Math.max(-back, Math.min(days, d)) + back) / (days + back) * (W - L - R);
    let g = `<line class="axis" x1="${L}" x2="${W - R}" y1="${axis}" y2="${axis}"/>`;
    const step = days <= 60 ? (W < 600 ? 30 : 14) : days <= 120 ? 30 : 60;
    for (let d = 0; d <= days; d += step) g += `<line class="tick" x1="${X(d)}" x2="${X(d)}" y1="${axis - 50}" y2="${axis + 4}"/><text x="${X(d)}" y="${axis + 18}" text-anchor="${d === 0 ? 'start' : X(d) > W - 40 ? 'end' : 'middle'}">${d === 0 ? 'today' : '+' + d + ' days'}</text>`;
    g += `<rect x="${L}" y="${axis - 50}" width="${X(0) - L}" height="50" fill="var(--red-soft)" opacity=".7"/><text x="${L + 4}" y="${axis - 38}">${esc(opt.past || 'expired')}</text>`;
    g += `<line x1="${X(0)}" x2="${X(0)}" y1="${axis - 54}" y2="${axis + 4}" stroke="var(--accent)" stroke-width="1.5"/>`;
    const lanes = []; const placed = items.slice().sort((a, b) => a.d - b.d).map(it => { const x = X(it.d); let lane = 0; while (lanes[lane] !== undefined && x - lanes[lane] < 14) lane++; lanes[lane] = x; return Object.assign({ x, lane: Math.min(lane, 3) }, it); });
    g += placed.map(p => { const y = axis - 10 - p.lane * 12; const c = p.d < 0 ? 'var(--s-bad)' : p.d <= 14 ? 'var(--s-bad)' : p.d <= 30 ? 'var(--s-warn)' : 'var(--slate)'; return `<g class="mk"${p.peek ? ` data-peek="${esc(p.peek)}"` : ''}><title>${esc(p.t)}, ${esc(p.k)}, ${esc(daysText(p.d))}</title><line x1="${p.x}" x2="${p.x}" y1="${y}" y2="${axis}" stroke="${c}" stroke-width="1.2" opacity=".5"/><circle cx="${p.x}" cy="${y}" r="5" fill="${c}" stroke="var(--panel)" stroke-width="2"/></g>`; }).join('');
    return `<svg class="rw-svg" viewBox="0 0 ${W} ${H}" role="img" aria-label="${items.length} items expiring over the next ${days} days">${g}</svg>`;
  },
  funnel(steps) {
    const mx = Math.max(1, steps[0].v); let html = '<div class="funnel">';
    steps.forEach((s, i) => { if (i) { const lost = steps[i - 1].v - s.v; if (lost > 0) html += `<div class="drop">${num(lost)} not ${esc(s.lost || 'carried on')}</div>`; } html += `<div class="fs"><span>${esc(s.label)}</span><div class="fb2" style="width:${Math.max(6, s.v / mx * 100)}%;background:${s.c || 'var(--accent)'}">${num(s.v)}</div></div>`; });
    return html + '</div>';
  }
};
function kpiStrip(items) {
  return `<div class="kpis">${items.filter(Boolean).map(k => { const series = k.metric ? Store.metric(k.metric) : []; let delta = ''; if (series.length > 1 && k.showDelta !== false) { const a = +series[series.length - 2].v, b = +series[series.length - 1].v; const d = Math.round((b - a) * 10) / 10; const good = k.lowerIsBetter ? d < 0 : d > 0; delta = (d === 0 ? '<span class="delta flat">No change</span>' : `<span class="delta ${good ? 'up' : 'down'}">${d > 0 ? '+' : ''}${num(d)}</span>`) + (k.detail ? ', ' : ''); } const sp = k.peek || (Store.anyTile(k.label) ? 'tile|' + enc(k.label + (k.metric ? '~' + k.metric : '')) : Peek.reg(() => ({ title: String(k.value), icon: 'chart', sub: esc(k.label), body: `<p class="pk-say">${esc(k.detail || '')}</p>` }))); return `<button class="kpi" data-peek="${esc(sp)}"><span class="l"><span class="sd ${k.state || 'na'}"></span>${esc(k.label)}</span><span class="v">${esc(k.value)}</span><span class="d">${delta}${esc(k.detail || '')}</span>${Chart.spark(series, k.sparkColour)}</button>`; }).join('')}</div>`;
}
function tidyMoney(v) { return typeof v === 'string' ? v.replace(/^GBP\s?/, '£').replace(/^USD\s?/, '$').replace(/^EUR\s?/, '€').replace(/\bGBP\s?(?=\d)/g, '£') : v; }
function kpiFromTile(t, extra) { if (!t) return null; return Object.assign({ label: t.title || t.Title, value: tidyMoney(t.value !== undefined ? t.value : t.Value), detail: tidyMoney(t.detail !== undefined ? t.detail : t.Sub), state: ({ good: 'good', warn: 'warn', bad: 'bad', info: 'info', na: 'na' })[t.state || t.State] || 'na' }, extra || {}); }

// ---------------------------------------------------------------------------------------------
// Palette (Ctrl+K), notifications and dialogs
// ---------------------------------------------------------------------------------------------
const Palette = {
  open() { closeFloating(); $('#scrim').classList.add('on'); $('#palette').classList.add('on'); const i = $('#palInput'); i.value = ''; this.search(''); i.focus(); setTimeout(() => i.focus(), 10); },
  close() { $('#scrim').classList.remove('on'); $('#palette').classList.remove('on'); },
  items(q) {
    const out = []; const ql = q.toLowerCase().trim();
    const add = (grp, ic, label, sub, hash) => out.push({ grp, ic, label, sub, hash });
    if (!ql) { for (const n of NAV.flatMap(g => g.items)) add('Pages', n.icon, n.label, '', '#/' + n.id); }
    else {
      for (const n of NAV.flatMap(g => g.items)) if (n.label.toLowerCase().includes(ql)) add('Pages', n.icon, n.label, 'Page', '#/' + n.id);
      let c = 0; for (const u of Store.users.values()) { if (c >= 6) break; if ((u.name + ' ' + u.upn + ' ' + ((u.user && u.user.JobTitle) || '')).toLowerCase().includes(ql)) { add('People', 'user', u.name, u.upn, '#/user/' + encodeURIComponent(u.upn)); c++; } }
      c = 0; for (const d of Store.devices.values()) { if (c >= 4) break; if ((d.name + ' ' + d.device.User + ' ' + d.device.Model + ' ' + d.device.Serial).toLowerCase().includes(ql)) { add('Devices', 'device', d.name, d.device.Model + ', ' + d.device.User, '#/device/' + encodeURIComponent(d.name)); c++; } }
      c = 0; for (const a of Store.apps.values()) { if (c >= 4) break; if (a.name.toLowerCase().includes(ql)) { add('Apps', 'apps', a.name, a.reg ? 'App registration' : 'Enterprise app', '#/app/' + encodeURIComponent(a.name)); c++; } }
      c = 0; for (const g of Store.groups.values()) { if (c >= 4) break; if (g.name.toLowerCase().includes(ql)) { add('Groups', 'groups', g.name, g.group.Type, '#/group/' + encodeURIComponent(g.name)); c++; } }
      c = 0; for (const p of ((Store.d.caModel && Store.d.caModel.Policies) || [])) { if (c >= 3) break; if (p.Name.toLowerCase().includes(ql)) { add('Conditional Access', 'shield', p.Name, p.State, '#/access/impact/' + enc(p.Name)); c++; } }
      c = 0; for (const f of Store.findings) { if (c >= 5) break; if ((f.finding + ' ' + f.detail).toLowerCase().includes(ql)) { add('Fix list', 'fix', f.finding, f.severity + ', ' + f.area, '#/fix/' + f.id); c++; } }
      c = 0; for (const t of TOOLS) { if (c >= 4) break; if ((t.name + ' ' + t.desc + ' ' + t.slug).toLowerCase().includes(ql)) { add('Toolbox', 'tools', t.name, t.desc, '#/tool/' + t.slug); c++; } }
    }
    if (ql && ql.split(' ').length > 1) { const r = ask(q); if (r && r.conds.length) out.unshift({ grp: 'Answer', ic: 'search', label: r.title, sub: 'Read as: ' + [r.set.nouns || r.set.noun + 's'].concat(r.conds).join(', '), hash: '#/ask/' + enc(q.trim()) }); else if (ql.length > 6) out.push({ grp: 'Ask', ic: 'search', label: `Ask "${q.trim()}"`, sub: 'Works it out from the tenant', hash: '#/ask/' + enc(q.trim()) }); }
    const cmds = [['Brief me', 'play', 'brief'], ['Help someone who can\'t sign in', 'help', null, '#/help'], ['Check a stolen account', 'alert', null, '#/help/stolen'], ['Answer a security questionnaire', 'quiz', null, '#/frameworks/questions'], ['Tidy up', 'broom', null, '#/fix/tidy'], ['Deadline calendar', 'calendar', null, '#/deadlines/calendar'], ['Hide or show names', 'eye', 'privacy'], ['Present a board', 'tv', null, '#/boards'], ['Share a snapshot', 'export', 'snapshot'], ['Refresh the estate', 'refresh', { type: 'refresh' }], ['Export a report', 'export', null, '#/reports'], ['Switch light or dark', 'theme', 'theme'], ['Settings', 'settings', null, '#/settings'], ['Check permissions', 'key', null, '#/permissions'], ['Conditional Access What If', 'shield', null, '#/access/whatif']];
    for (const c of cmds) if (!ql || c[0].toLowerCase().includes(ql)) out.push({ grp: 'Commands', ic: c[1], label: c[0], sub: '', cmd: c[2], hash: c[3] });
    return out.slice(0, 50);
  },
  sel: 0, cur: [],
  search(q) {
    this.cur = this.items(q); this.sel = 0; let grp = '';
    $('#palRes').innerHTML = this.cur.map((it, i) => { const h = it.grp !== grp ? `<div class="grp">${esc(it.grp)}</div>` : ''; grp = it.grp; return `${h}<div class="it ${i === 0 ? 'sel' : ''}" data-i="${i}" role="option"><span class="ic">${icon(it.ic, 15)}</span><span>${esc(it.label)}</span><small>${esc(it.sub)}</small></div>`; }).join('') || '<div class="empty">Nothing matches. Try a name, a UPN, a device or an error.</div>';
    $$('#palRes .it').forEach(el => el.onclick = () => this.run(+el.dataset.i));
  },
  run(i) { const it = this.cur[i]; if (!it) return; this.close(); if (it.cmd === 'theme') toggleTheme(); else if (it.cmd === 'privacy') Privacy.toggle(); else if (it.cmd === 'snapshot') snapshotDialog(); else if (it.cmd === 'brief') Brief.start(); else if (it.cmd) Host.act(it.cmd, 'Refreshing'); else if (it.hash) { const s = specFromHash(it.hash); if (s) Peek.open(s); else go(it.hash); } },
  key(e) { if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); this.sel = Math.max(0, Math.min(this.cur.length - 1, this.sel + (e.key === 'ArrowDown' ? 1 : -1))); $$('#palRes .it').forEach((el, i) => el.classList.toggle('sel', i === this.sel)); const s = $('#palRes .it.sel'); if (s) s.scrollIntoView({ block: 'nearest' }); } else if (e.key === 'Enter') this.run(this.sel); else if (e.key === 'Escape') this.close(); }
};
function attentionItems() {
  const out = [];
  for (const c of Store.rows('Changes')) if (c.Impact === 'Worse' || c.Impact === 'Review') out.push({ ic: c.Impact === 'Worse' ? 'alert' : 'eye', cls: c.Impact === 'Worse' ? 'red' : 'amber', t: c.Change, d: c.Detail || `${c.From} to ${c.To}`, peek: Peek.row(c, 'Changes') });
  for (const e of expiringItems()) if (e.d <= 14) out.push({ ic: e.ic, cls: e.d < 0 || e.d <= 7 ? 'red' : 'amber', t: `${e.t}: ${e.d < 0 ? 'expired ' + daysText(e.d) : 'expires ' + daysText(e.d)}`, d: e.k, peek: e.peek });
  return out;
}
const Notif = {
  toggle() { const n = $('#notif'); if (n.classList.contains('on')) { n.classList.remove('on'); return; } closeFloating(); const items = attentionItems(); n.innerHTML = `<div class="ph"><h3>Needs your attention</h3><span class="faint" style="font-size:12px">${items.length}</span></div><ul>${items.map((it, i) => `<li data-i="${i}"><span class="ico ${it.cls}">${icon(it.ic, 15)}</span><div><div>${esc(it.t)}</div><div class="t2">${esc(it.d)}</div></div></li>`).join('') || '<div class="empty">Nothing new since the last refresh</div>'}</ul>`; $$('#notif li').forEach(li => li.onclick = () => { n.classList.remove('on'); Peek.open(items[+li.dataset.i].peek); }); n.classList.add('on'); }
};
function closeFloating() { $('#notif').classList.remove('on'); Palette.close(); Dialog.close(); }
const Dialog = {
  open(html, bind) { const d = $('#dialog'); d.innerHTML = html; hydrateIcons(d); $('#scrim').classList.add('on'); d.classList.add('on'); if (bind) bind(d); const f = d.querySelector('input,textarea,select,button'); if (f) f.focus(); },
  close() { const d = $('#dialog'); if (d) d.classList.remove('on'); if (!$('#palette').classList.contains('on')) $('#scrim').classList.remove('on'); }
};
const THEMES = ['light', 'dark', 'black', 'contrast'];
function toggleTheme(force) {
  const el = document.documentElement; const cur = el.dataset.look || el.dataset.theme || 'light'; const t = THEMES.includes(force) ? force : cur === 'light' ? 'dark' : 'light'; const base = t === 'light' ? 'light' : 'dark';
  el.dataset.theme = base; el.dataset.look = t; try { localStorage.setItem('aev2:theme', t); } catch (e) { }
  const f = $('#toolFrame'); if (f) try { f.contentDocument.documentElement.dataset.theme = base; } catch (e) { }
  Host.send({ type: 'theme', theme: base, look: t });
}
const ACCENTS = { Blue: null, Teal: ['#0B6F7A', '#43C6D3'], Purple: ['#6A3BC0', '#B695FF'], Green: ['#17764A', '#63D197'], Pink: ['#B02A6B', '#FF8CC0'], Orange: ['#A34A00', '#FFAA5C'] };
function setAccent(name) { const a = ACCENTS[name]; const r = document.documentElement.style; ['--accent-l', '--accent-d'].forEach((k, i) => { if (a) r.setProperty(k, a[i]); else r.removeProperty(k); }); document.documentElement.classList.toggle('accented', !!a); try { localStorage.setItem('aev2:accent', name); } catch (e) { } }

// Everything that expires soon, across Apple tokens, app secrets, SAML certificates and subscriptions
function expiringItems(limit) {
  const out = []; limit = limit || 60;
  for (const a of Store.rows('AppleTokens')) if (a.DaysLeft !== null && a.DaysLeft <= limit) out.push({ d: a.DaysLeft, t: a.Token, k: a.Type, ic: 'apple', peek: Peek.row(a, 'AppleTokens') });
  for (const c of Store.rows('AppCredentials')) if (c.DaysLeft !== null && c.DaysLeft >= -14 && c.DaysLeft <= limit) out.push({ d: c.DaysLeft, t: c.App, k: `App ${String(c.Type).toLowerCase()}`, ic: 'key', peek: 'app|' + enc(c.App) });
  for (const s of Store.rows('SamlCertificates')) if (s.DaysLeft !== null && s.DaysLeft >= -14 && s.DaysLeft <= limit) out.push({ d: s.DaysLeft, t: s.App, k: 'SAML signing certificate', ic: 'lock', peek: 'app|' + enc(s.App) });
  for (const r of Store.rows('Renewals')) if (r.DaysLeft !== null && r.DaysLeft <= limit) out.push({ d: r.DaysLeft, t: r.Subscription, k: r.Trial ? 'Trial ends' : r.Status === 'Enabled' ? 'Renews or expires' : 'In grace period', ic: 'calendar', peek: Peek.row(r, 'Renewals') });
  for (const s of Store.rows('AzKeyVaultItems')) if (s.DaysLeft !== null && s.DaysLeft !== undefined && s.DaysLeft >= -14 && s.DaysLeft <= limit) out.push({ d: s.DaysLeft, t: s.Name || s.Vault, k: `Key Vault ${String(s.Kind || 'item').toLowerCase()} in ${s.Vault}`, ic: 'key', peek: Peek.row(s, 'AzKeyVaultItems') });
  for (const c of Store.rows('AzCommitments')) if (c.DaysLeft !== null && c.DaysLeft !== undefined && c.DaysLeft >= 0 && c.DaysLeft <= limit) out.push({ d: c.DaysLeft, t: c.Name, k: `${c.Kind} ends`, ic: 'azure', peek: Peek.row(c, 'AzCommitments') });
  return out.sort((a, b) => a.d - b.d);
}
