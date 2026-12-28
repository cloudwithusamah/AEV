/* AEV 2.0: the detail panel. Everything on screen opens here: a number shows what it counts, a row shows
   every field, a field shows who else shares it, and you can keep going. Back returns the way you came.

   Markup:  data-peek="type|argument"      e.g. data-peek="user|alex%40contoso.com"
            data-peek="@12"                an ad-hoc view registered with Peek.reg({...}) or rowsPeek(...)
   Views:   Peek.types.<type> = arg => ({ title, sub, icon | avatar, tags, body, full, actions, after }) */
'use strict';

const enc = encodeURIComponent;
const pk = (type, arg) => `data-peek="${esc(type + '|' + enc(arg === undefined || arg === null ? '' : arg))}"`;

const Peek = {
  types: {}, reg_: new Map(), seq: 0, stack: [], wide: false, from: null,
  reg(view) { const id = '@' + (++this.seq); this.reg_.set(id, view); return id; },
  clear() { const keep = new Set(this.stack); for (const k of [...this.reg_.keys()]) if (!keep.has(k) && +k.slice(1) < this.seq - 4000) this.reg_.delete(k); },
  resolve(spec) {
    if (spec[0] === '@') { const v = this.reg_.get(spec); return typeof v === 'function' ? v() : v; }
    const i = spec.indexOf('|'); const t = i < 0 ? spec : spec.slice(0, i); const arg = i < 0 ? '' : decodeURIComponent(spec.slice(i + 1));
    const f = this.types[t]; return f ? f(arg) : null;
  },
  open(spec, el) {
    if (!this.isOpen()) this.from = el || document.activeElement;
    if (this.stack[this.stack.length - 1] !== spec) this.stack.push(spec);
    this.draw();
  },
  back() { this.stack.pop(); if (this.stack.length) this.draw(); else this.close(); },
  close() { const p = $('#peek'); if (!p.classList.contains('on')) return; p.classList.remove('on'); document.body.classList.remove('peeking'); this.stack = []; p.setAttribute('aria-hidden', 'true'); if (this.from && document.contains(this.from) && this.from.focus) this.from.focus({ preventScroll: true }); this.from = null; },
  isOpen() { return $('#peek').classList.contains('on'); },
  redraw() { if (this.isOpen()) this.draw(true); },
  draw(keep) {
    const p = $('#peek'); const spec = this.stack[this.stack.length - 1]; let v;
    try { v = this.resolve(spec); } catch (e) { console.error(e); v = { title: 'This could not be opened', body: `<div class="empty">${esc(e.message)}</div>` }; }
    if (!v) { v = { title: 'Not in the last refresh', body: '<div class="empty">AEV did not read this item, or it has gone since. Refresh and try again.</div>' }; }
    const scroll = keep ? $('.pk-body', p) && $('.pk-body', p).scrollTop : 0;
    const face = v.avatar ? `<span class="pk-av" style="background:${colourFor(v.avatar)}">${esc(initials(v.avatar))}</span>` : `<span class="pk-ic" ${v.colour ? `style="background:${v.colour};color:#fff"` : ''}>${icon(v.icon || 'info', 22)}</span>`;
    p.innerHTML = `<div class="pk-bar">${this.stack.length > 1 ? `<button class="icon-btn" data-pk="back" aria-label="Back" title="Back">${icon('back', 18)}</button>` : ''}<span class="pk-trail">${this.stack.length > 1 ? plural(this.stack.length - 1, 'step') + ' in' : ''}</span>
      ${Notes.can(spec) && !Store.d.snapshot ? `<button class="icon-btn" data-note aria-label="${Notes.get(spec) ? 'Edit your note' : 'Write a note'}" title="${Notes.get(spec) ? 'Edit your note' : 'Write a note'}">${icon('note', 17)}</button>` : ''}${v.full ? `<a class="btn sm ghost full" href="${v.full}" data-full>Open full page</a>` : ''}<button class="icon-btn" data-pk="wide" aria-label="${this.wide ? 'Narrower' : 'Wider'}" title="${this.wide ? 'Narrower' : 'Wider'}">${icon(this.wide ? 'shrink' : 'grow', 17)}</button><button class="icon-btn" data-pk="close" aria-label="Close" title="Close (Esc)">${icon('x', 18)}</button></div>
      <div class="pk-body" tabindex="-1"><div class="pk-head">${face}<div><h2 id="pkTitle">${esc(v.title)}</h2>${v.sub ? `<div class="pk-sub">${v.sub}</div>` : ''}${v.tags ? `<div class="tags">${v.tags}</div>` : ''}</div></div>${v.actions ? `<div class="pk-actions">${v.actions}</div>` : ''}${Notes.can(spec) ? Notes.html(spec) : ''}${v.body || ''}</div>`;
    p.classList.add('on'); p.classList.toggle('wide', this.wide); p.setAttribute('aria-hidden', 'false'); document.body.classList.add('peeking');
    $$('[data-note]', p).forEach(b => b.onclick = e => { e.stopPropagation(); Notes.edit(spec, v.title); });
    const body = $('.pk-body', p); hydrateIcons(body); bindPage(body); if (typeof bindFindings === 'function') bindFindings(body); if (v.after) v.after(body);
    body.scrollTop = scroll || 0; if (!keep) body.focus({ preventScroll: true });
  }
};

// One listener for the whole app
document.addEventListener('click', e => {
  const t = e.target; if (!t.closest) return;
  const b = t.closest('[data-pk]'); if (b) { const k = b.dataset.pk; if (k === 'back') Peek.back(); else if (k === 'close') Peek.close(); else { Peek.wide = !Peek.wide; Peek.draw(true); } return; }
  if (t.closest('[data-full]')) { Peek.close(); return; }
  const inner = t.closest('a[href],button,input,select,textarea,label,summary,[data-peek],[data-go],tr[data-i]');
  // links to a person, device, app, group or finding open the panel; Ctrl or middle click opens the page
  const a = t.closest('a[href^="#/"]');
  if (a && !e.ctrlKey && !a.closest('.nav,.tabs,.crumbs')) { const s = specFromHash(a.getAttribute('href')); if (s) { e.preventDefault(); e.stopPropagation(); Peek.open(s, a); return; } }
  const el = t.closest('[data-peek]');
  if (el && (inner === el || el.contains(inner) && inner.closest('[data-peek]') === el && !inner.matches('a[href],button:not([data-peek]),input,select,textarea,label,summary'))) { e.preventDefault(); e.stopPropagation(); Peek.open(el.dataset.peek, el); }
}, true);
document.addEventListener('keydown', e => {
  if ((e.key === 'Enter' || e.key === ' ') && e.target.matches && e.target.matches('[data-peek]:not(button):not(a)')) { e.preventDefault(); Peek.open(e.target.dataset.peek, e.target); }
});
function specFromHash(h) {
  const m = String(h || '').match(/^#\/(user|device|app|group)\/(.+)$/); if (m) return m[1] + '|' + m[2];
  const f = String(h || '').match(/^#\/fix\/(f[a-z0-9]+)$/); if (f && Store.findings.some(x => x.id === f[1])) return 'finding|' + f[1];
  return null;
}
// Things that open but aren't buttons need to be reachable by keyboard
function reachable(root) { $$('svg[role=img]', root).forEach(s => { if ($('[data-peek]', s)) s.setAttribute('role', 'group'); }); $$('svg [data-peek]', root).forEach(e => { if (!e.getAttribute('aria-label')) { const t = $('title', e) || $('text', e); e.setAttribute('aria-label', t && t.textContent || 'Open'); } }); $$('[data-peek]:not(button):not(a):not([tabindex])', root).forEach(el => { el.setAttribute('tabindex', '0'); if (!el.getAttribute('role') && !el.dataset.pf && !/^(TR|LI|DD)$/.test(el.tagName)) el.setAttribute('role', 'button'); }); }

// ---------------------------------------------------------------------------------------------
// Building blocks for views
// ---------------------------------------------------------------------------------------------
const more = (title, html, open, n) => html ? `<details class="more"${open ? ' open' : ''}><summary>${esc(title)}${n !== undefined && n !== null ? `<span class="c">${num(n)}</span>` : ''}</summary><div class="more-b">${html}</div></details>` : '';
// A list of rows behind a number. `key` names the section so each row opens with its own context.
function rowsPeek(title, rows, opt) {
  opt = opt || {};
  return Peek.reg(() => ({ title, sub: opt.sub !== undefined ? opt.sub : plural(rows.length, opt.noun || 'item', opt.nouns), icon: opt.icon || 'table', colour: opt.colour, full: opt.full, body: (opt.say ? `<p class="pk-say">${opt.say}</p>` : '') + (opt.before || '') + (rows.length ? Table.html(rows, Object.assign({ limit: 60, maxh: 0 }, opt, { sub: undefined, icon: undefined })) : '<div class="empty">Nothing here. That is usually good news.</div>') + (opt.afterHtml || '') }));
}
const peekRows = (title, rows, opt) => `data-peek="${rowsPeek(title, rows, opt)}"`;
const sectionPeek = (key, title, test, opt) => { const s = Store.sec[key]; const rows = Store.rows(key).filter(test || (() => true)); return rowsPeek(title, rows, Object.assign({ say: s && s.description ? esc(s.description) : '', key }, SECTION_OPT[key] || {}, opt)); };
// How rows of each section link to a person, device, app or group, and which columns matter in a narrow panel
const SECTION_OPT = {
  Users: { cols: ['Name', 'Department', 'DaysSinceSignIn'], labels: { DaysSinceSignIn: 'Last sign-in' } }, Guests: { cols: ['Name', 'Domain', 'State', 'DaysSinceSignIn'], labels: { DaysSinceSignIn: 'Last sign-in' } },
  MfaUsers: { cols: ['Name', 'IsAdmin', 'DefaultMethod'] }, Devices: { cols: ['Device', 'User', 'Release', 'Compliance'] }, SignInLog: { cols: ['When', 'User', 'App', 'Country', 'Result'] },
  PrivilegedRoles: { cols: ['Principal', 'Role', 'Assignment'] }, SamlCertificates: { cols: ['App', 'CertExpires', 'DaysLeft'] }, AppCredentials: { cols: ['App', 'Type', 'Expires', 'DaysLeft'] }, AppRegistrations: { cols: ['App', 'Owners', 'DaysSinceSignIn'], labels: { DaysSinceSignIn: 'Last sign-in' } },
  Consents: { cols: ['App', 'Permission', 'HighRisk', 'Risk'] }, OversharingSites: { cols: ['Site', 'AnyoneLinks', 'OrgLinks', 'Risk'] }, SharingLinks: { cols: ['Item', 'Site', 'Scope', 'Access'] }, Licences: { cols: ['Licence', 'Purchased', 'Assigned', 'Available'] },
  Mailboxes: { cols: ['Mailbox', 'StorageGB', 'UsedPercent'] }, OneDrive: { cols: ['Owner', 'StorageGB', 'LastActivity'] }, Defender: { cols: ['Device', 'Sensor', 'Exposure'] }, NotInDefender: { cols: ['Device', 'User', 'Release'] }, LegacySignIns: { cols: ['User', 'Protocol', 'Attempts', 'Succeeded'] },
  Alerts: { cols: ['Title', 'Severity', 'Status', 'Created'] }, SecureScoreControls: { cols: ['Control', 'PointsAvailable', 'UserImpact'] }, ArcServers: { cols: ['Server', 'OS', 'Status', 'Critical'] }, AzVms: { cols: ['VM', 'Power', 'Size', 'Location'] }, AzAdvisor: { cols: ['Recommendation', 'Resource', 'Severity', 'AnnualSavings'] },
  AzUntagged: { cols: ['Resource', 'Type', 'Missing'] }, Groups: { cols: ['Name', 'Type', 'Owners'] }, MessageCentre: { cols: ['Title', 'Services', 'DaysUntilAction'], labels: { DaysUntilAction: 'Act within' } }, ConfigChanges: { cols: ['When', 'Name', 'Change', 'Who'] }, Cis: { cols: ['Control', 'Title', 'Result'] },
  ServiceHealth: { cols: ['Service', 'Status'] }, AutoPilot: {}, Autopilot: { cols: ['Serial', 'Model', 'Profile'] }, UpdateCompliance: { cols: ['Release', 'Devices', 'OnLatest', 'Hotpatched', 'Behind'] }, AzBackup: { cols: ['VM', 'Protected', 'LastStatus'] }, AzKeyVaultItems: { cols: ['Name', 'Vault', 'Kind', 'DaysLeft'] }
};
const words = c => String(c).replace(/([a-z0-9])([A-Z])/g, '$1 $2').replace(/_/g, ' ').replace(/\bUpn\b/i, 'UPN').replace(/ Gb$/i, ' (GB)').replace(/\bId\b/, 'ID').replace(/\bOs\b/, 'OS').replace(/\bIps?\b/, 'IP').replace(/\bRbac\b/, 'RBAC').replace(/\bSso\b/, 'SSO').replace(/\bApi\b/, 'API').replace(/\bSpf\b/, 'SPF').replace(/\bTls\b/, 'TLS').replace(/\bMfa\b/, 'MFA').replace(/^./, m => m.toUpperCase()).replace(/ ([A-Z])(?=[a-z])/g, (m, a) => ' ' + a.toLowerCase());

// What a field refers to: a person, a device, an app or a group
function entityFor(field, v) {
  const s = String(v == null ? '' : v); const lc = s.toLowerCase(); if (!s) return null;
  if (Store.users.has(lc)) return 'user|' + enc(Store.users.get(lc).upn);
  if (Store.devices.has(lc.split('.')[0]) && /Device|Machine|Computer/i.test(field)) return 'device|' + enc(lc.split('.')[0]);
  if (/^App$|AppName|Application/i.test(field) && Store.apps.has(lc)) return 'app|' + enc(s);
  if (/^(Group|Team|Name)$/i.test(field) && Store.groups.has(lc)) return 'group|' + enc(s);
  if (/^(User|Admin|Principal|Owner|Name|Delegate|Mailbox|InvitedBy|Inviter)$/i.test(field)) { const u = Store.byName(s); if (u) return 'user|' + enc(u.upn); }
  if (/^(Policy|Name|Target)$/i.test(field)) { const p = ((Store.d.caModel || {}).Policies || []).find(x => x.Name === s); if (p) return 'policy|' + enc(s); }
  return null;
}
// Every field of a row, each one openable: the person or device it names, or everyone else who shares the value
function facts(row, key, opt) {
  opt = opt || {}; const cols = (opt.cols || Object.keys(row)).filter(c => !c.startsWith('_') && row[c] !== null && row[c] !== undefined && row[c] !== '' && !(Array.isArray(row[c]) && !row[c].length));
  const all = key ? Store.rows(key) : [];
  return `<div class="facts">${cols.map(c => {
    const v = row[c]; const txt = Array.isArray(v) ? (typeof v[0] === 'object' ? plural(v.length, 'item') : v.join(', ')) : typeof v === 'boolean' ? (v ? 'Yes' : 'No') : DATE_RX.test(String(v)) ? longDate(v) : typeof v === 'number' ? num(v) : String(sayValue(v, c));
    const label = (opt.labels && opt.labels[c]) || (c === 'DaysLeft' ? 'Days left' : words(c)); const ent = entityFor(c, v);
    let spec = ent;
    if (!spec) { const same = all.filter(r => r[c] === v); spec = Peek.reg(() => fieldView(label, c, v, txt, key, same, all)); }
    return `<button class="fact" data-peek="${esc(spec)}"><span class="dt">${esc(label)}</span><span class="dd">${ent && ent.startsWith('user|') ? avatar(txt, 18) + ' ' : ''}${esc(txt)}</span>${icon('chev', 13)}</button>`;
  }).join('')}</div>`;
}
const FIELD_HELP = {
  DaysSinceSignIn: 'Days since the last successful sign-in Microsoft recorded. Entra ID keeps this date for good, not just the last 30 days.', DaysLeft: 'Days until this expires. Below zero means it already has.', Compliance: 'What Intune last reported for this device. Conditional Access uses the same answer.',
  Encrypted: 'Whether BitLocker or FileVault is on, as Intune last reported it.', MfaRegistered: 'Whether this person has set up any MFA method.', Passwordless: 'Whether they have a passkey, Windows Hello or phone sign-in set up.', Assignment: 'Active means the role is always on. Eligible means it has to be turned on in PIM, for a limited time.',
  OsVersion: 'The exact Windows, macOS, iOS or Android build the device last reported.', HighRisk: 'Permissions that can read or change data across the organisation.', Audience: 'Who can sign in to this app: just your tenant, or any Microsoft tenant.', Exposure: 'How exposed Defender for Endpoint thinks the device is, from missing updates and weak settings.',
  Available: 'Licences you have paid for that nobody is using.', PointsAvailable: 'How much your Secure Score would rise if you did this.', SPF: 'Lists the servers allowed to send mail as your domain. Hard fail tells others to reject the rest.', DKIM: 'Signs outgoing mail, so others can tell it wasn\'t changed.', DMARC: 'Tells other mail systems what to do with mail that fails SPF and DKIM.',
  Hotpatched: 'Devices on the hotpatch update for the month. Their build number is lower than the standard update, but they are just as protected.'
};
function fieldView(label, c, v, txt, key, same, all) {
  const isNum = typeof v === 'number'; const s = Store.sec[key];
  let body = FIELD_HELP[c] ? `<p class="pk-say">${esc(FIELD_HELP[c])}</p>` : '';
  if (isNum && all.length > 4) {
    const vals = all.map(r => r[c]).filter(x => typeof x === 'number').sort((a, b) => a - b); const below = vals.filter(x => x < v).length;
    body += Viz.histogram(vals, v) + `<p class="pk-say">Higher than ${Math.round(below / vals.length * 100)}% of the ${num(vals.length)} in ${esc((s && s.title || 'this list').toLowerCase())}. The middle value is ${num(vals[Math.floor(vals.length / 2)])}.</p>`;
    const near = all.slice().filter(r => typeof r[c] === 'number').sort((a, b) => b[c] - a[c]);
    body += `<h3>Highest first</h3>` + Table.html(near, Object.assign({ key, limit: 25, maxh: 0, tools: false }, SECTION_OPT[key], { cols: [...new Set([((SECTION_OPT[key] || {}).cols || Object.keys(all[0]))[0], c])] }));
  } else if (same.length > 1) body += `<h3>${num(same.length)} with the same value</h3>` + Table.html(same, Object.assign({ key, limit: 40, maxh: 0 }, SECTION_OPT[key]));
  else body += `<p class="pk-say">${all.length > 1 ? `The only one of ${num(all.length)} with this value.` : 'Nothing else to compare it with.'}</p>`;
  return { title: txt, sub: esc(label) + (s ? ' in ' + esc(s.title.toLowerCase()) : ''), icon: 'filter', actions: `<button class="btn sm" data-copy="${esc(txt)}">${icon('copy', 14)} Copy</button>`, body };
}
// Any row of any table
Peek.row = function (row, key, opt) {
  const s = Store.sec[key]; const first = (opt && opt.cols && opt.cols[0]) || Object.keys(row).find(c => typeof row[c] === 'string' && row[c]) || ''; const nice = ['Finding', 'Title', 'Name', 'App', 'Policy', 'Control', 'Requirement', 'Change', 'Recommendation', 'Setting', 'Item', 'Subscription', 'Licence', 'Label', 'Domain', 'Resource', 'Server', 'VM'].find(c => row[c]) || first;
  const title = String(row[nice] || row[first] || 'Details');
  return Peek.reg(() => {
    const f = Store.findingsFor(title.length > 5 ? title : null, row.UPN, row.Device).filter(x => Tracker.open(x)).sort(bySev).slice(0, 4);
    const extra = row.WhatToDo || row.Solution || row.Fix || row.Tooltip || row.How;
    return { title, sub: s ? esc(s.title) : (opt && opt.name ? esc(opt.name) : ''), icon: 'table', body: (extra ? `<div class="callout">${icon('insight', 16)}<div>${esc(extra)}</div></div>` : '') + (typeof rowExtra === 'function' ? rowExtra(row, key) : '') + facts(row, key) + (f.length ? `<h3>On the fix list</h3>${findingLines(f)}` : '') + (s && s.description ? more('What this list is', `<p>${esc(s.description)}</p>`) : '') };
  });
};
const findingLines = fs => `<ul class="lines">${fs.map(f => `<li data-peek="finding|${f.id}"><span class="sev-dot ${f.severity}"></span><span>${esc(f.finding)}</span>${icon('chev', 13)}</li>`).join('')}</ul>`;
const lines = items => `<ul class="lines">${items.filter(Boolean).map(i => `<li ${i.peek ? `data-peek="${esc(i.peek)}"` : ''}>${i.av ? avatar(i.av, 24) : i.ic ? `<span class="ico ${i.cls || ''}">${icon(i.ic, 15)}</span>` : i.dot ? `<span class="sd ${i.dot}"></span>` : '<span></span>'}<span><span class="l1">${esc(i.t)}</span>${i.d ? `<span class="l2">${esc(i.d)}</span>` : ''}</span>${i.r ? `<span class="lr">${i.r}</span>` : i.peek ? icon('chev', 13) : ''}</li>`).join('')}</ul>`;

// ---------------------------------------------------------------------------------------------
// Making a panel fill the window, so any chart or list can be looked at properly
// ---------------------------------------------------------------------------------------------
const Focus = {
  el: null, mark: null,
  open(panel) { if (this.el) this.close(); this.el = panel; this.mark = document.createComment('panel'); panel.parentNode.insertBefore(this.mark, panel); const f = $('#focus'); f.innerHTML = ''; f.appendChild(panel); f.classList.add('on'); panel.classList.add('focused'); const b = $('.grow-btn', panel); if (b) { b.innerHTML = icon('shrink', 15); b.title = 'Back to normal size'; b.setAttribute('aria-label', b.title); } Chart.drawRunways(panel); window.dispatchEvent(new Event('resize')); },
  close() { if (!this.el) return false; const b = $('.grow-btn', this.el); if (b) { b.innerHTML = icon('grow', 15); b.title = 'Fill the window'; b.setAttribute('aria-label', b.title); } this.el.classList.remove('focused'); if (this.mark.parentNode) this.mark.parentNode.replaceChild(this.el, this.mark); else this.el.remove(); $('#focus').classList.remove('on'); const e = this.el; this.el = null; Chart.drawRunways(e); window.dispatchEvent(new Event('resize')); return true; },
  drop() { if (this.el) { this.el.remove(); this.el = null; $('#focus').classList.remove('on'); } },
  add(root) { $$('.panel > .ph', root).forEach(ph => { if ($('.grow-btn', ph)) return; const b = document.createElement('button'); b.className = 'grow-btn'; b.type = 'button'; b.title = 'Fill the window'; b.setAttribute('aria-label', b.title); b.innerHTML = icon('grow', 15); b.onclick = e => { e.stopPropagation(); if (this.el === ph.parentElement) this.close(); else this.open(ph.parentElement); }; ph.appendChild(b); }); }
};
