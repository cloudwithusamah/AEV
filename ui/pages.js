/* AEV 2.0 pages, part 1: the shell (navigation, page heads), Today and the Fix list. */
'use strict';

const NAV = [
  { items: [
    { id: 'today', label: 'Today', icon: 'home' },
    { id: 'fix', label: 'Fix list', icon: 'fix', badge: 'fix' },
    { id: 'help', label: 'Help desk', icon: 'help' },
    { id: 'map', label: 'Estate map', icon: 'net' },
    { id: 'boards', label: 'Boards', icon: 'tv' }] },
  { items: [
    { id: 'people', label: 'People', icon: 'people', area: 'identity' },
    { id: 'access', label: 'Security', icon: 'shield', area: 'security' },
    { id: 'devices', label: 'Devices', icon: 'device', area: 'devices' },
    { id: 'apps', label: 'Apps', icon: 'apps', area: 'apps' },
    { id: 'data', label: 'Data and sharing', icon: 'data', area: 'data' },
    { id: 'licences', label: 'Licences and cost', icon: 'licence', area: 'licences' },
    { id: 'azure', label: 'Azure and servers', icon: 'azure', area: 'azure' },
    { id: 'tenant', label: 'Tenant and health', icon: 'tenant', area: 'tenant' }] },
  { items: [
    { id: 'deadlines', label: 'Deadlines', icon: 'calendar' },
    { id: 'history', label: 'Time machine', icon: 'history', badge: 'config' },
    { id: 'frameworks', label: 'Frameworks', icon: 'flag' },
    { id: 'reports', label: 'Reports', icon: 'report' },
    { id: 'ask', label: 'Ask', icon: 'search' },
    { id: 'toolbox', label: 'Toolbox', icon: 'tools' }] },
  { items: [
    { id: 'portfolio', label: 'Tenants', icon: 'portfolio' },
    { id: 'settings', label: 'Settings', icon: 'settings' }] }
];
const ALIAS = { user: 'people', compare: 'help', leaver: 'help', starters: 'help', groups: 'people', group: 'people', device: 'devices', app: 'apps', tool: 'toolbox', reach: 'map', config: 'history', changes: 'history', permissions: 'settings' };
const LOGO = '<svg viewBox="0 0 64 64" aria-hidden="true"><path d="M32 13 49 22.5 32 32 15 22.5Z" fill="#fff"/><path d="M15 24.5 31 33.5V51L15 42Z" fill="#fff" fill-opacity=".8"/><path d="M49 24.5V42L33 51V33.5Z" fill="#fff" fill-opacity=".56"/></svg>';

function renderNav() {
  const open = Store.openFindings();
  $('#sidebar').innerHTML = `<div class="nav">${NAV.map(g => `<div class="nav-group">${g.items.map(it => {
    let c = 0; if (it.badge === 'fix') c = open.filter(f => f.severity === 'High').length; else if (it.badge === 'config') c = Store.rows('ConfigChanges').filter(x => x.Risk === 'Weakens' && new Date(x.When) > Date.now() - 7 * 864e5).length; else if (it.area) c = Store.area(AREAS.find(x => x.id === it.area)).high;
    return `<a class="nav-item" href="#/${it.id}" data-nav="${it.id}" title="${esc(it.label)}"${it.area ? ` style="--ac:${areaCol(it.area)};--ad:${AREA_COL[it.area][0]}"` : ''}>${icon(it.icon)}<span>${esc(it.label)}</span>${c ? `<b class="n" aria-label="${plural(c, 'high-priority issue')}">${c}</b>` : ''}</a>`;
  }).join('')}</div>`).join('')}</div>
    <div class="side-foot"><div class="live" id="liveState"><i></i><span>Read ${esc(fmtWhen(Store.d.collected))}</span></div><button class="icon-btn" id="foldNav" aria-label="Fold the menu" title="Fold the menu">${icon('back', 16)}</button></div>`;
  hydrateIcons($('#sidebar')); markNav(currentRoute().name);
  $('#foldNav').onclick = () => { const f = $('#app').classList.toggle('folded'); try { localStorage.setItem('aev2:folded', f ? '1' : ''); } catch (e) { } window.dispatchEvent(new Event('resize')); };
}
function markNav(name) { const k = ALIAS[name] || name; $$('.nav-item').forEach(a => { const on = a.dataset.nav === k; a.classList.toggle('active', on); if (on) a.setAttribute('aria-current', 'page'); else a.removeAttribute('aria-current'); }); const it = NAV.flatMap(g => g.items).find(i => i.id === k); const m = $('#main'); m.style.setProperty('--ac', it && it.area ? areaCol(it.area) : 'var(--accent)'); }
function fmtWhen(iso) { if (!iso) return ''; const d = new Date(iso); if (isNaN(d)) return ''; const today = new Date().toDateString() === d.toDateString(); return (today ? 'today' : d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' })) + ' at ' + d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }); }
function firstName() { const a = String(Store.d.collectedBy || ''); const u = Store.users.get(a.toLowerCase()); if (u && u.name) return u.name.split(' ')[0]; const x = a.split('@')[0].split(/[._]/)[0]; return x ? x[0].toUpperCase() + x.slice(1) : ''; }
function head(title, answer, actions, crumbs) {
  return `${crumbs ? `<div class="crumbs">${crumbs}</div>` : ''}<div class="head"><div><h1>${esc(title)}</h1>${answer ? `<div class="answer">${answer}</div>` : ''}</div>${actions ? `<div class="actions">${actions}</div>` : ''}</div>`;
}
const refreshBtn = () => `<button class="btn" data-host='{"type":"refresh","toast":"Refreshing the estate"}'>${icon('refresh', 16)} Refresh</button>`;
const exportBtn = () => `<button class="btn" data-go="#/reports">${icon('export', 16)} Export</button>`;
function tabs(base, list, active) { return `<nav class="tabs" aria-label="Sections">${list.filter(Boolean).map(t => `<a href="${t.href || `#/${base}${t.id ? '/' + t.id : ''}`}" class="${t.id === active ? 'on' : ''}">${esc(t.label)}${t.n !== undefined && t.n !== null ? `<span class="c">${num(t.n)}</span>` : ''}</a>`).join('')}</nav>`; }
function n(key) { return Store.rows(key).length; }
function money(v, cur) { if (v === null || v === undefined || v === '' || isNaN(v)) return '-'; const c = cur === 'GBP' ? '£' : cur === 'EUR' ? '€' : cur === 'USD' ? '$' : (cur || (Store.d.settings && Store.d.settings.currency) || '$'); return c + Math.round(+v).toLocaleString('en-GB'); }
function areaOf(f) { return AREAS.find(a => a.areas.includes(f.area)) || AREAS[7]; }
function owners() { const s = new Set(); for (const r of Store.rows('PrivilegedRoles')) if (r.PrincipalType === 'User' && r.Principal) s.add(r.Principal); for (const a of Object.values(Tracker.actions)) if (a.Owner) s.add(a.Owner); return [...s].sort(); }
function liveHealth() { const o = Store.openFindings(); const h = o.filter(f => f.severity === 'High').length, m = o.filter(f => f.severity === 'Medium').length, l = o.filter(f => f.severity === 'Low').length; return { score: healthCurve(h, m, l), high: h, medium: m, low: l }; }
const SEV_ORDER = ['High', 'Medium', 'Low', 'Info'];
const bySev = (a, b) => SEV_ORDER.indexOf(a.severity) - SEV_ORDER.indexOf(b.severity);

// ---------------------------------------------------------------------------------------------
// Fix list: every finding with why, how, a script, an owner, a due date and a status. Shared with
// the classic interface's tracker. Accepting a risk needs a reason and a review date.
// ---------------------------------------------------------------------------------------------
const FixView = { status: 'Open', sev: null, area: null, owner: null, open: null };
route('fix', arg => {
  if (arg === 'wins') return winsView(); if (arg === 'plan') return planView(); if (arg === 'tidy') { window.afterRender = main => { const b = $('#tdW', main); if (b) b.onclick = () => Docs.saveWord('AEV tidy up', tidyDoc()); }; return tidyView(); }
  const parts = arg ? arg.split('/') : [];
  if (parts[0] === 'sev') { Object.assign(FixView, { sev: parts[1], status: 'Open', area: null, owner: null, open: null }); }
  else if (parts[0] === 'area') { Object.assign(FixView, { area: parts[1], sev: null, status: 'Open', owner: null, open: null }); }
  else if (parts[0]) { const f = Store.findings.find(x => x.id === parts[0]); if (f) Object.assign(FixView, { open: f.id, status: Tracker.open(f) ? 'Open' : 'All', sev: null, area: null, owner: null }); }
  const all = Store.findings, st = f => Tracker.status(f);
  const counts = { Open: 0, 'In progress': 0, Blocked: 0, Done: 0, Accepted: 0 }; all.forEach(f => counts[st(f)]++);
  const openish = counts.Open + counts['In progress'] + counts.Blocked;
  const match = f => {
    if (FixView.status === 'Open' && !Tracker.open(f)) return false;
    if (FixView.status !== 'Open' && FixView.status !== 'All' && st(f) !== FixView.status) return false;
    if (FixView.sev && f.severity !== FixView.sev) return false;
    if (FixView.area && areaOf(f).id !== FixView.area) return false;
    if (FixView.owner && (Tracker.action(f).Owner || 'Nobody') !== FixView.owner) return false;
    return true;
  };
  const list = all.filter(match);
  const openAll = all.filter(f => Tracker.open(f));
  const fb = (key, val, label, c, dot) => `<button class="${FixView[key] === val ? 'on' : ''}" data-fk="${key}" data-fv="${esc(val === null ? '' : val)}">${dot ? `<span class="sd ${dot}"></span>` : ''}${esc(label)}<span class="c">${c}</span></button>`;
  const ow = {}; for (const f of openAll) { const o = Tracker.action(f).Owner || 'Nobody'; ow[o] = (ow[o] || 0) + 1; }
  const done = counts.Done + counts.Accepted, total = all.length || 1;
  const facets = `<aside class="facets"><div class="panel prog"><div class="faint" style="font-size:12px">Progress</div><div class="big">${done} <span class="faint" style="font-size:15px;font-weight:400">of ${all.length} closed</span></div><div class="track"><i style="width:${counts.Done / total * 100}%;background:var(--s-good)"></i><i style="width:${counts.Accepted / total * 100}%;background:var(--s-warn)"></i><i style="width:${counts['In progress'] / total * 100}%;background:var(--accent)"></i></div><div class="faint" style="font-size:12px">${counts.Done} done, ${counts.Accepted} accepted, ${counts['In progress']} in progress</div></div>
    <div class="facet"><h4>Status</h4>${fb('status', 'Open', 'Still open', openish)}${fb('status', 'In progress', 'In progress', counts['In progress'])}${fb('status', 'Blocked', 'Blocked', counts.Blocked)}${fb('status', 'Done', 'Done', counts.Done)}${fb('status', 'Accepted', 'Risk accepted', counts.Accepted)}${fb('status', 'All', 'Everything', all.length)}</div>
    <div class="facet"><h4>Priority</h4>${fb('sev', null, 'Any', openAll.length)}${['High', 'Medium', 'Low'].map(s => fb('sev', s, s, openAll.filter(f => f.severity === s).length, { High: 'bad', Medium: 'warn', Low: 'info' }[s])).join('')}</div>
    <div class="facet"><h4>Area</h4>${fb('area', null, 'Every area', openAll.length)}${AREAS.map(a => { const c = openAll.filter(f => areaOf(f).id === a.id).length; return c ? fb('area', a.id, a.label, c) : ''; }).join('')}</div>
    <div class="facet"><h4>Owner</h4>${fb('owner', null, 'Anyone', openAll.length)}${Object.keys(ow).sort((a, b) => a === 'Nobody' ? -1 : b === 'Nobody' ? 1 : a.localeCompare(b)).map(o => fb('owner', o, o === 'Nobody' ? 'Not assigned' : o, ow[o])).join('')}</div></aside>`;

  const groups = SEV_ORDER.map(s => { const fs = list.filter(f => f.severity === s); if (!fs.length) return ''; return `<div class="sev-group"><span class="sev-dot ${s}"></span>${s} priority <span class="c">${fs.length}</span></div>${fs.map(findingCard).join('')}`; }).join('');
  window.afterRender = main => {
    $$('[data-fk]', main).forEach(b => b.onclick = () => { FixView[b.dataset.fk] = b.dataset.fv === '' ? null : b.dataset.fv; FixView.open = null; if (location.hash !== '#/fix') location.hash = '#/fix'; else render(true); });
    bindFindings(main);
    if (FixView.open && parts[0] && parts[0] !== 'sev' && parts[0] !== 'area') { const el = $(`[data-fid="${FixView.open}"]`, main); if (el) setTimeout(() => el.scrollIntoView({ block: 'center' }), 30); }
  };
  const lh = liveHealth();
  return head('Fix list', `<b>${plural(openish, 'issue')}</b> still open. Closing the high-priority ones would lift the health score from ${lh.score} to <b>${healthCurve(0, lh.medium, lh.low)}</b>.`, `<button class="btn" id="fixCsv">${icon('export', 16)} Save as CSV</button><button class="btn" data-go="#/tool/change">${icon('doc', 16)} Draft a change</button>`) + fixTabs('') +
    `<div class="fix-wrap mt">${facets}<div>${groups || `<div class="panel empty" style="padding:48px">${icon('check', 22)}<div style="margin-top:8px">Nothing matches these filters.</div></div>`}</div></div><datalist id="ownerList">${owners().map(o => `<option value="${esc(o)}">`).join('')}</datalist>`;
});
function fixCsv() {
  const q = v => '"' + String(v == null ? '' : v).replace(/"/g, '""') + '"';
  const rows = Store.findings.map(f => { const a = Tracker.action(f), r = Tracker.riskOf(f); return [f.severity, f.area, f.finding, f.detail, Tracker.status(f), a.Owner, a.Due, a.Ticket, r ? r.Reason : '', r ? r.Until : '', f.how].map(q).join(','); });
  Host.act({ type: 'saveFile', name: `AEV fix list ${new Date().toISOString().slice(0, 10)}.csv`, text: ['Priority,Area,Finding,Detail,Status,Owner,Due,Ticket,Risk reason,Review by,How to fix'].concat(rows).join('\r\n') }, `Fix list with ${plural(rows.length, 'row')} ready to save`);
}
document.addEventListener('click', e => { if (e.target.closest('#fixCsv')) fixCsv(); });
function codeHtml(ps) {
  return String(ps || '').split('\n').map(line => {
    const m = line.match(/^(\s*)(#.*)$/); if (m) return m[1] + `<span class="c">${esc(m[2])}</span>`;
    return esc(line).replace(/(&quot;[^&]*?&quot;)/g, '<span class="s">$1</span>').replace(/\b(Get|Set|New|Remove|Update|Connect|Disable|Enable|Revoke|Invoke|Add|Start|Stop|Select|Where|ForEach|Sort|Export|Import)-[A-Za-z]+/g, '<span class="k">$&</span>');
  }).join('\n');
}
function findingCard(f) {
  const a = Tracker.action(f), r = Tracker.riskOf(f), s = Tracker.status(f);
  const late = a.Due && Tracker.open(f) && new Date(a.Due) < new Date(new Date().toDateString());
  const open = FixView.open === f.id;
  return `<article class="finding ${open ? 'open' : ''}" data-fid="${f.id}">
    <div class="fh" tabindex="0" role="button" aria-expanded="${open}"><span class="sev-dot ${f.severity}" title="${f.severity} priority"></span><div style="min-width:0"><div class="ft">${esc(f.finding)}</div><div class="fd">${esc(f.detail)}</div></div>
    <div class="meta">${a.Owner ? `<span class="who">${avatar(a.Owner, 20)}${esc(a.Owner.split(' ')[0])}</span>` : ''}${a.Due && Tracker.open(f) ? `<span class="due ${late ? 'late' : ''}">${late ? 'overdue' : 'due ' + esc(shortDate(a.Due))}</span>` : ''}${s !== 'Open' ? statusDot(s === 'Accepted' ? 'warning' : s, s === 'Accepted' ? 'Risk accepted' : s) : ''}<span class="tag t-grey">${esc(areaOf(f).short)}</span></div></div>
    <div class="fb">
      ${findingRows(f).rows.length ? `<button class="btn sm who-b" data-peek="finding|${f.id}">${icon('eye', 14)} See the ${plural(findingRows(f).rows.length, 'item')} behind this</button>` : ''}
      <div class="fb-grid"><div><h5>Why it matters</h5><p>${esc(f.why || 'See the guidance link for background.')}</p></div><div><h5>How to fix it</h5><p>${esc(f.how || 'Follow the guidance link.')}</p></div></div>
      ${f.powershell ? `<pre tabindex="0" class="code" aria-label="PowerShell">${codeHtml(f.powershell)}</pre>` : ''}
      ${r ? `<div class="accepted-note">${icon('flag', 14)} Risk accepted by ${esc(r.By || 'you')} on ${esc(shortDate(r.On))}${r.Until ? `, review by ${esc(shortDate(r.Until))}` : ''}. Reason: ${esc(r.Reason)}</div>` : ''}
      <div class="track-row"><div><label class="lbl" for="o-${f.id}">Owner</label><input class="field" id="o-${f.id}" list="ownerList" data-tk="Owner" value="${esc(a.Owner || '')}" placeholder="Who is fixing it"></div>
        <div><label class="lbl" for="d-${f.id}">Due</label><input class="field" id="d-${f.id}" type="date" data-tk="Due" value="${esc(a.Due || '')}"></div>
        <div><label class="lbl" for="s-${f.id}">Status</label><select class="field" id="s-${f.id}" data-tk="Status"${r ? ' disabled' : ''}>${['Open', 'In progress', 'Blocked', 'Done'].map(x => `<option${(a.Status || 'Open') === x ? ' selected' : ''}>${x}</option>`).join('')}</select></div>
        <div><label class="lbl" for="t-${f.id}">Ticket or change</label><input class="field" id="t-${f.id}" data-tk="Ticket" value="${esc(a.Ticket || '')}" placeholder="e.g. CHG0012345"></div></div>
      <div class="fb-actions"><button class="btn sm" data-plan="${f.id}">${icon('calendar', 14)} ${Plan.weekOf(f) === null ? 'Add to the plan' : 'In the plan: ' + esc(Plan.label(Plan.weekOf(f)).toLowerCase())}</button>${f.powershell ? `<button class="btn sm" data-copy="${esc(f.powershell)}">${icon('copy', 14)} Copy PowerShell</button>` : ''}${f.doc ? `<button class="btn sm" data-host='${esc(JSON.stringify({ type: 'openUrl', url: f.doc, toast: 'Opens Microsoft Learn in your browser' }))}'>${icon('ext', 14)} Microsoft guidance</button>` : ''}<button class="btn sm" data-go="#/tool/change/${f.id}">${icon('doc', 14)} Draft a change</button>${r ? `<button class="btn sm" data-unrisk="${f.id}">Reopen</button>` : `<button class="btn sm" data-risk="${f.id}">${icon('flag', 14)} Accept the risk</button>`}
        <span class="fw-tags">${f.tags.map(t => `<button class="tag t-accent" data-peek="${tagPeek(t)}">${esc(t)}</button>`).join('')}</span></div>
    </div></article>`;
}
function bindFindings(root) {
  const byId = id => Store.findings.find(x => x.id === id);
  $$('.finding .fh', root).forEach(h => { const toggle = () => { const el = h.parentElement; el.classList.toggle('open'); h.setAttribute('aria-expanded', el.classList.contains('open')); FixView.open = el.classList.contains('open') ? el.dataset.fid : null; }; h.onclick = toggle; h.onkeydown = e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); toggle(); } }; });
  $$('[data-tk]', root).forEach(inp => inp.onchange = () => {
    const f = byId(inp.closest('.finding').dataset.fid); Tracker.setAction(f, { [inp.dataset.tk]: inp.value });
    toast(inp.dataset.tk === 'Status' ? `Marked as ${inp.value.toLowerCase()}` : 'Saved');
    if (inp.dataset.tk === 'Status' || inp.dataset.tk === 'Owner') { FixView.open = f.id; renderNav(); render(true); }
  });
  $$('[data-risk]', root).forEach(b => b.onclick = () => acceptRiskDialog(byId(b.dataset.risk)));
  $$('[data-unrisk]', root).forEach(b => b.onclick = () => { const f = byId(b.dataset.unrisk); Tracker.setRisk(f, null); toast('Reopened'); FixView.open = f.id; renderNav(); render(true); });
}
function acceptRiskDialog(f) {
  const d = new Date(); d.setMonth(d.getMonth() + 3); const until = d.toISOString().slice(0, 10);
  const me = (Store.users.get(String(Store.d.collectedBy).toLowerCase()) || {}).name || Store.d.collectedBy || '';
  Dialog.open(`<h3>Accept the risk</h3><p>${esc(f.finding)}. It leaves the open list and stops counting against the health score until the review date, then it comes back.</p>
    <div class="row"><label class="lbl" for="rk-r">Reason</label><textarea class="field" id="rk-r" placeholder="e.g. Compensating control: legacy SMTP is only allowed from the scanner VLAN"></textarea></div>
    <div class="cols c2"><div class="row"><label class="lbl" for="rk-u">Review by</label><input class="field" type="date" id="rk-u" value="${until}"></div>
    <div class="row"><label class="lbl" for="rk-b">Accepted by</label><input class="field" id="rk-b" value="${esc(me)}"></div></div>
    <div class="btns"><button class="btn" id="rk-c">Cancel</button><button class="btn primary" id="rk-ok">Accept the risk</button></div>`, dlg => {
    $('#rk-c', dlg).onclick = () => Dialog.close();
    $('#rk-ok', dlg).onclick = () => { const reason = $('#rk-r', dlg).value.trim(); if (!reason) { $('#rk-r', dlg).focus(); toast('Add a reason so the decision can be reviewed later', true); return; } Tracker.setRisk(f, { Reason: reason, Until: $('#rk-u', dlg).value, By: $('#rk-b', dlg).value }); Dialog.close(); toast('Risk accepted'); FixView.open = f.id; renderNav(); render(true); };
  });
}

// The demo tenant starts with a lived-in tracker, so the Fix list shows owners, progress and a decision
function seedDemoTracker() {
  if (!Store.d.demo || Object.keys(Tracker.actions).length || Object.keys(Tracker.risk).length) return;
  const by = rx => Store.findings.find(f => rx.test(f.finding));
  const day = k => { const d = new Date(); d.setDate(d.getDate() + k); return d.toISOString().slice(0, 10); };
  const set = (rx, a) => { const f = by(rx); if (f) Tracker.actions[f.key] = Object.assign({ Owner: '', Due: '', Status: 'Open', Ticket: '', Notes: '', Finding: f.finding }, a); };
  set(/legacy authentication in the last/, { Owner: 'Priya Shah', Due: day(5), Status: 'In progress', Ticket: 'CHG0081204' });
  set(/admin accounts? have no MFA/, { Owner: 'Priya Shah', Due: day(2), Status: 'In progress' });
  set(/SAML signing certificate/, { Owner: 'Tom Hughes', Due: day(-1), Status: 'Open' });
  set(/expose management ports/, { Owner: 'Ben Carter', Due: day(7), Status: 'Blocked', Notes: 'Waiting on Bastion budget' });
  set(/third-party apps? hold high-risk/, { Owner: 'Tom Hughes', Due: day(10), Status: 'Open' });
  set(/update rings? (is|are) paused/, { Owner: 'Ben Carter', Status: 'Done' });
  set(/stopped but not deallocated/, { Owner: 'Ben Carter', Status: 'Done' });
  set(/DKIM signing is not enabled/, { Owner: 'Priya Shah', Status: 'Done' });
  const r = by(/privileged accounts? (is|are) synced/); if (r) Tracker.risk[r.key] = { Finding: r.finding, Reason: 'Two tier-0 service accounts stay synced until the AD forest retires in Q2', Until: day(70), By: 'Alex Morgan', On: day(-12) };
}

// Small helpers shared by the explore pages
function personCell(upn) { const u = Store.users.get(String(upn || '').toLowerCase()); return u ? `<a class="who" href="#/user/${encodeURIComponent(u.upn)}">${avatar(u.name, 22)}${esc(u.name)}</a>` : esc(upn); }
function relatedFindings(...texts) {
  const fs = Store.findingsFor(...texts).filter(f => Tracker.open(f)).sort(bySev).slice(0, 6);
  if (!fs.length) return '';
  return `<section class="panel mt"><div class="ph"><h2>On the Fix list</h2><span class="sub">${plural(fs.length, 'open issue')} that mention${fs.length === 1 ? 's' : ''} this</span></div><ul class="nextlist">${fs.map(f => `<li data-go="#/fix/${f.id}"><span class="sev-dot ${f.severity}" style="margin:0 auto"></span><div style="min-width:0"><div class="f">${esc(f.finding)}</div><div class="a">${esc(f.how || '')}</div></div><div class="r">${sevTag(f.severity)}</div></li>`).join('')}</ul></section>`;
}
function areaFindings(areaId, max) {
  const a = AREAS.find(x => x.id === areaId); const fs = Store.area(a).findings.slice().sort(bySev).slice(0, max || 5);
  if (!fs.length) return '';
  return `<section class="panel mt"><div class="ph"><h2>Open issues here</h2><span class="sub">${plural(Store.area(a).findings.length, 'issue')}</span><a class="more" href="#/fix/area/${areaId}">See them in the Fix list</a></div><ul class="nextlist">${fs.map(f => `<li data-go="#/fix/${f.id}"><span class="sev-dot ${f.severity}" style="margin:0 auto"></span><div style="min-width:0"><div class="f">${esc(f.finding)}</div><div class="a">${esc(f.detail || '')}</div></div><div class="r">${Tracker.action(f).Owner ? `<span class="faint" style="font-size:12px">${esc(Tracker.action(f).Owner)}</span>` : ''}${sevTag(f.severity)}</div></li>`).join('')}</ul></section>`;
}

const tagPeek = t => Peek.reg(() => { const zt = t.match(/^Zero Trust: (.+)/), sc = t.match(/^SCuBA (.+)/); const fs = Store.findings.filter(f => f.tags.includes(t) && Tracker.open(f)); const rows = zt ? Store.rows('ZeroTrust').filter(r => r.Pillar === zt[1]) : sc ? Store.rows('Scuba').filter(r => String(r.Control).startsWith(sc[1])) : Store.rows('CyberEssentials').filter(r => r.Result === 'Fail'); const k = zt ? 'ZeroTrust' : sc ? 'Scuba' : 'CyberEssentials'; return { title: t, icon: 'flag', full: '#/frameworks/' + (zt ? 'zt' : sc ? 'scuba' : 'ce'), sub: plural(fs.length, 'open issue'), body: (rows.length ? `<h3>${sc ? 'The control' : zt ? 'The pillar' : 'Requirements not met'}</h3>` + Table.html(rows, { key: k, tools: false, maxh: 0, cols: Object.keys(rows[0]).filter(c => /Control|Requirement|Pillar|Result|Score|High|Medium/.test(c)) }) : '') + `<h3>On the fix list</h3>${findingLines(fs)}` }; });
const frameworkPeek = nm => Peek.reg(() => { const r = Store.rows('Frameworks').find(x => x.Framework === nm) || {}; const k = /Cyber/.test(nm) ? 'CyberEssentials' : /SCuBA|CISA/.test(nm) ? 'Scuba' : /Zero/.test(nm) ? 'ZeroTrust' : 'Cis'; const go1 = { CyberEssentials: 'ce', Scuba: 'scuba', ZeroTrust: 'zt', Cis: 'cis' }[k]; const rows = k === 'ZeroTrust' ? Store.rows(k) : Store.rows(k).filter(x => x.Result === 'Fail'); return { title: nm, icon: 'flag', full: '#/frameworks/' + go1, sub: `${r.Score}%, ${r.Pass} pass and ${r.Fail} fail`, body: `<h3>${k === 'ZeroTrust' ? 'Pillars' : 'What fails'}</h3>` + Table.html(rows, { key: k, limit: 40, maxh: 0, cols: rows[0] ? Object.keys(rows[0]).filter(c => /Requirement|Title|Pillar|Evidence|Score|High/.test(c)) : [] }) }; });
