/* AEV 2.0 pages, part 1: the shell (navigation, page heads), Today and the Fix list. */
'use strict';

const NAV = [
  { label: 'Overview', items: [
    { id: 'today', label: 'Today', icon: 'home' },
    { id: 'fix', label: 'Fix list', icon: 'fix', badge: 'fix' },
    { id: 'insights', label: 'Insights', icon: 'insight' }] },
  { label: 'Explore', items: [
    { id: 'people', label: 'People', icon: 'people', area: 'identity' },
    { id: 'devices', label: 'Devices', icon: 'device', area: 'devices' },
    { id: 'apps', label: 'Apps & SSO', icon: 'apps', area: 'apps' },
    { id: 'groups', label: 'Groups & Teams', icon: 'groups' },
    { id: 'data', label: 'Data & sharing', icon: 'data', area: 'data' },
    { id: 'licences', label: 'Licences & cost', icon: 'licence', area: 'licences' },
    { id: 'azure', label: 'Azure & servers', icon: 'azure', area: 'azure' },
    { id: 'tenant', label: 'Tenant & health', icon: 'tenant', area: 'tenant' }] },
  { label: 'Act', items: [
    { id: 'leaver', label: 'Leavers', icon: 'userx' },
    { id: 'config', label: 'Config history', icon: 'history', badge: 'config' },
    { id: 'query', label: 'Query', icon: 'filter' },
    { id: 'activity', label: 'Activity', icon: 'pulse' }] },
  { label: 'Track', items: [
    { id: 'changes', label: 'Changes', icon: 'changes', badge: 'changes' },
    { id: 'frameworks', label: 'Frameworks', icon: 'shield' },
    { id: 'reports', label: 'Reports', icon: 'report' },
    { id: 'toolbox', label: 'Toolbox', icon: 'tools' }] },
  { label: 'Manage', items: [
    { id: 'portfolio', label: 'Tenants', icon: 'portfolio' },
    { id: 'permissions', label: 'Permissions', icon: 'key' },
    { id: 'settings', label: 'Settings', icon: 'settings' }] }
];
const ALIAS = { user: 'people', device: 'devices', app: 'apps', group: 'groups', tool: 'toolbox' };

function renderNav() {
  const open = Store.openFindings();
  $('#sidebar').innerHTML = NAV.map(g => `<div class="nav-group"><div class="nav-label">${esc(g.label)}</div>${g.items.map(it => {
    let badge = '';
    if (it.badge === 'fix') { const c = open.filter(f => f.severity === 'High').length; badge = c ? `<span class="n red">${c}</span>` : ''; }
    else if (it.badge === 'changes') { const c = Store.rows('Changes').filter(x => x.Impact === 'Worse').length; badge = c ? `<span class="n amber">${c}</span>` : ''; }
    else if (it.badge === 'config') { const c = Store.rows('ConfigChanges').filter(x => x.Risk === 'Weakens' && new Date(x.When) > Date.now() - 7 * 864e5).length; badge = c ? `<span class="n amber">${c}</span>` : ''; }
    else if (it.area) { const a = Store.area(AREAS.find(x => x.id === it.area)); if (a.high) badge = `<span class="n red">${a.high}</span>`; else if (a.medium) badge = `<span class="n amber">${a.medium}</span>`; }
    return `<a class="nav-item" href="#/${it.id}" data-nav="${it.id}">${icon(it.icon)}<span>${esc(it.label)}</span>${badge}</a>`;
  }).join('')}</div>`).join('') +
    `<div class="side-foot"><div class="live" id="liveState"><i></i><span>Refreshed ${esc(fmtWhen(Store.d.collected))}</span></div><div style="margin-top:3px">AEV ${esc(Store.d.aevVersion)}. Read-only. Your data stays on this PC.</div></div>`;
  hydrateIcons($('#sidebar'));
  markNav(currentRoute().name);
}
function markNav(name) { const k = ALIAS[name] || name; $$('.nav-item').forEach(a => a.classList.toggle('active', a.dataset.nav === k)); }
function fmtWhen(iso) { if (!iso) return ''; const d = new Date(iso); if (isNaN(d)) return ''; const today = new Date().toDateString() === d.toDateString(); return (today ? 'today' : d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' })) + ' at ' + d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }); }
function firstName() { const a = String(Store.d.collectedBy || ''); const u = Store.users.get(a.toLowerCase()); if (u && u.name) return u.name.split(' ')[0]; const x = a.split('@')[0].split(/[._]/)[0]; return x ? x[0].toUpperCase() + x.slice(1) : ''; }
function head(title, answer, actions, crumbs) {
  return `${crumbs ? `<div class="crumbs">${crumbs}</div>` : ''}<div class="head"><div><h1>${esc(title)}</h1>${answer ? `<div class="answer">${answer}</div>` : ''}</div>${actions ? `<div class="actions">${actions}</div>` : ''}</div>`;
}
const refreshBtn = () => `<button class="btn" data-host='{"type":"refresh","toast":"Refreshing the estate"}'>${icon('refresh', 16)} Refresh</button>`;
const exportBtn = () => `<button class="btn" data-go="#/reports">${icon('export', 16)} Export</button>`;
function tabs(base, list, active) { return `<nav class="tabs" aria-label="Sections">${list.filter(Boolean).map(t => `<a href="#/${base}/${t.id}" class="${t.id === active ? 'on' : ''}">${esc(t.label)}${t.n !== undefined && t.n !== null ? `<span class="c">${num(t.n)}</span>` : ''}</a>`).join('')}</nav>`; }
function n(key) { return Store.rows(key).length; }
function money(v, cur) { if (v === null || v === undefined || v === '' || isNaN(v)) return '-'; const c = cur === 'GBP' ? '£' : cur === 'EUR' ? '€' : cur === 'USD' ? '$' : (cur || (Store.d.settings && Store.d.settings.currency) || '$'); return c + Math.round(+v).toLocaleString('en-GB'); }
function areaOf(f) { return AREAS.find(a => a.areas.includes(f.area)) || AREAS[7]; }
function owners() { const s = new Set(); for (const r of Store.rows('PrivilegedRoles')) if (r.PrincipalType === 'User' && r.Principal) s.add(r.Principal); for (const a of Object.values(Tracker.actions)) if (a.Owner) s.add(a.Owner); return [...s].sort(); }
function liveHealth() { const o = Store.openFindings(); const h = o.filter(f => f.severity === 'High').length, m = o.filter(f => f.severity === 'Medium').length, l = o.filter(f => f.severity === 'Low').length; return { score: healthCurve(h, m, l), high: h, medium: m, low: l }; }
const SEV_ORDER = ['High', 'Medium', 'Low', 'Info'];
const bySev = (a, b) => SEV_ORDER.indexOf(a.severity) - SEV_ORDER.indexOf(b.severity);

// ---------------------------------------------------------------------------------------------
// Today: one screen that answers "how are we, what changed, what do I do next, what is about to break"
// ---------------------------------------------------------------------------------------------
route('today', () => {
  const d = Store.d, h = liveHealth();
  const hs = Store.metric('HealthScore'); const prev = hs.length > 1 ? +hs[hs.length - 2].v : null;
  const hour = new Date().getHours(); const greet = hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
  const exp = expiringItems(60); const week = exp.filter(e => e.d <= 7);
  const worse = Store.rows('Changes').filter(c => c.Impact === 'Worse');
  const name = firstName();
  const lead = h.high ? `<b>${esc(d.tenant.name)}</b> has <b>${plural(h.high, 'high-priority issue')}</b>` : `<b>${esc(d.tenant.name)}</b> has no high-priority issues`;
  const tail = week.length ? `, and <b>${plural(week.length, 'thing')}</b> ${week.length === 1 ? 'expires or has expired' : 'expire or have expired'} within a week.` : worse.length ? `, and ${plural(worse.length, 'thing')} got worse since the last refresh.` : '.';

  // Health dial: a 270 degree arc that fills on arrival, with the number counting up alongside
  const R = 78, C = 2 * Math.PI * R, arc = C * .75, col = healthColour(h.score);
  window.afterRender = main => {
    const a = $('.dial .val', main); if (a) requestAnimationFrame(() => requestAnimationFrame(() => { a.style.strokeDashoffset = String(arc * (1 - h.score / 100)); }));
    const b = $('.dial b', main); if (b && !window.matchMedia('(prefers-reduced-motion: reduce)').matches) { let t0; const step = ts => { t0 = t0 || ts; const p = Math.min(1, (ts - t0) / 900); b.textContent = Math.round(h.score * (1 - Math.pow(1 - p, 3))); if (p < 1) requestAnimationFrame(step); }; requestAnimationFrame(step); }
  };
  const dial = `<div class="dial"><svg viewBox="0 0 188 188" aria-hidden="true"><g transform="rotate(135 94 94)"><circle cx="94" cy="94" r="${R}" fill="none" stroke="var(--line-2)" stroke-width="12" stroke-linecap="round" stroke-dasharray="${arc.toFixed(1)} ${C.toFixed(1)}"/><circle class="val" cx="94" cy="94" r="${R}" fill="none" stroke="${col}" stroke-width="12" stroke-linecap="round" stroke-dasharray="${arc.toFixed(1)} ${C.toFixed(1)}" stroke-dashoffset="${arc.toFixed(1)}" style="transition:stroke-dashoffset 1s cubic-bezier(.2,.7,.2,1)"/></g></svg><div class="center"><div><b class="tnum">${h.score}</b><small>out of 100</small></div></div></div>`;
  const dlt = prev !== null ? Math.round(h.score - prev) : null;
  const totalOpen = h.high + h.medium + h.low;
  const health = `<section class="panel health" aria-label="Health score"><div class="ph"><h2>Health score</h2>${dlt !== null ? `<span class="more delta ${dlt > 0 ? 'up' : dlt < 0 ? 'down' : 'flat'}">${dlt > 0 ? '+' : ''}${dlt} since last refresh</span>` : ''}</div>${dial}<div class="verdict" style="color:${col}">${healthWord(h.score)}<span>${totalOpen ? `${plural(totalOpen, 'open issue')} across ${AREAS.filter(a => Store.area(a).findings.length).length} areas` : 'Nothing open'}</span></div>
    <div class="sevbar"><a href="#/fix/sev/High"><b>${h.high}</b><span><i class="sd bad"></i>High</span></a><a href="#/fix/sev/Medium"><b>${h.medium}</b><span><i class="sd warn"></i>Medium</span></a><a href="#/fix/sev/Low"><b>${h.low}</b><span><i class="sd info"></i>Low</span></a></div></section>`;

  // Estate map: every area as a cell, tinted by its own health, naming its worst problem
  const map = `<section class="panel map" aria-label="Estate map"><div class="ph"><h2>Your estate</h2><span class="sub">Each area scored on its own open issues</span></div><div class="areas">${AREAS.map(a => {
    const s = Store.area(a); const worst = s.findings.slice().sort(bySev)[0];
    const noData = a.id === 'azure' && !Store.azure();
    const c = noData ? 'var(--ink-4)' : healthColour(s.score);
    return `<a class="area ${s.findings.length ? '' : 'calm'}" href="${a.go}" style="--c:${c}"><div class="top">${icon(a.icon, 16)}<b>${esc(a.label)}</b><span class="sc">${noData ? '-' : s.score}</span></div><div class="meter"><i style="width:${noData ? 0 : s.score}%"></i></div><div class="iss">${noData ? 'Connect Azure to include subscriptions and Arc servers' : worst ? esc(worst.finding) : 'Nothing open here'}</div><div class="cnt">${s.high ? `<span><i class="sd bad"></i>${s.high} high</span>` : ''}${s.medium ? `<span><i class="sd warn"></i>${s.medium} med</span>` : ''}${s.low ? `<span><i class="sd info"></i>${s.low} low</span>` : ''}</div></a>`;
  }).join('')}</div></section>`;

  const t = x => Store.overview(x);
  const kpis = kpiStrip([
    kpiFromTile(t('Secure Score'), { metric: 'SecureScorePct', go: '#/insights/score' }),
    kpiFromTile(t('MFA registered'), { metric: 'MfaPct', go: '#/people/mfa' }),
    kpiFromTile(t('Device compliance'), { metric: 'DeviceCompliancePct', go: '#/devices' }),
    kpiFromTile(t('Licence waste'), { metric: 'MonthlyWaste', lowerIsBetter: true, go: '#/licences' }),
    kpiFromTile(t('Global Admins'), { metric: 'GlobalAdmins', lowerIsBetter: true, go: '#/people/admins' }),
    kpiFromTile(Store.tile('Usage & Storage', 'Copilot readiness'), { go: '#/data/copilot' })
  ]);

  const next = Store.openFindings().slice().sort(bySev).slice(0, 6);
  const nextPanel = `<section class="panel"><div class="ph"><h2>Fix next</h2><span class="sub">Highest impact first</span><a class="more" href="#/fix">Fix list</a></div><ul class="nextlist">${next.map((f, i) => { const a = Tracker.action(f); return `<li data-go="#/fix/${f.id}"><span class="rank">${i + 1}</span><div style="min-width:0"><div class="f">${esc(f.finding)}</div><div class="a">${esc(areaOf(f).label)}${a.Owner ? ` · ${esc(a.Owner)}` : ' · not assigned'}${a.Due ? ` · due ${esc(shortDate(a.Due))}` : ''}</div></div><div class="r">${a.Status && a.Status !== 'Open' ? statusDot(a.Status) : ''}${sevTag(f.severity)}</div></li>`; }).join('') || '<div class="empty">Nothing open. Enjoy it.</div>'}</ul></section>`;

  const impactRank = c => ({ Worse: 0, Review: 1, Better: 2 })[c.Impact] ?? 3;
  const ch = Store.rows('Changes').slice().sort((a, b) => impactRank(a) - impactRank(b)).slice(0, 7);
  const changes = `<section class="panel changes"><div class="ph"><h2>Since the last refresh</h2><a class="more" href="#/changes">All changes</a></div><ul>${ch.map(c => `<li><span class="sd ${c.Impact === 'Worse' ? 'bad' : c.Impact === 'Better' ? 'good' : c.Impact === 'Review' ? 'warn' : 'na'}"></span><div style="min-width:0"><div>${esc(c.Change)}${c.From !== '' && c.To !== '' && c.From !== null && c.From !== undefined ? ` <span class="faint">${esc(c.From)} to ${esc(c.To)}</span>` : ''}</div><div class="x">${esc(c.Detail || '')}</div></div><span class="ar">${esc(c.Area)}</span></li>`).join('') || '<div class="empty">No changes. The next refresh compares against this one.</div>'}</ul></section>`;

  const runway = `<section class="panel"><div class="ph"><h2>About to expire</h2><span class="sub">Next 60 days</span><a class="more" href="#/apps/expiring">Certificates and secrets</a></div><div class="runway">${Chart.runway(exp, { days: 60 })}</div><ul class="rw-list">${exp.slice(0, 7).map(e => `<li data-go="${e.go}"><span class="when tnum ${e.d <= 7 ? 'late' : ''}">${e.d < 0 ? 'expired' : e.d === 0 ? 'today' : e.d + ' days'}</span><span class="ico ${e.d <= 14 ? 'red' : e.d <= 30 ? 'amber' : ''}">${icon(e.ic, 15)}</span><div style="min-width:0"><div class="t1">${esc(e.t)}</div><div class="t2">${esc(e.k)}</div></div><span class="faint">${icon('chev', 14)}</span></li>`).join('') || '<div class="empty">Nothing expires in the next 60 days</div>'}</ul></section>`;

  return `<div class="hello"><div><h1>${esc(greet)}${name ? ', ' + esc(name) : ''}</h1><div class="answer">${lead}${tail}</div></div><div class="actions">${refreshBtn()}${exportBtn()}</div></div>
    <div class="today-top">${health}${map}</div>
    <div class="mt">${kpis}</div>
    <div class="cols c-wide mt">${nextPanel}${runway}</div>
    ${pinnedViews()}<div class="cols c2 mt">${changes}${Act.last24()}</div>`;
});

// ---------------------------------------------------------------------------------------------
// Fix list: every finding with why, how, a script, an owner, a due date and a status. Shared with
// the classic interface's tracker. Accepting a risk needs a reason and a review date.
// ---------------------------------------------------------------------------------------------
const FixView = { status: 'Open', sev: null, area: null, owner: null, open: null };
route('fix', arg => {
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
  return head('Fix list', `<b>${plural(openish, 'issue')}</b> still open. Closing the high-priority ones would lift the health score from ${lh.score} to <b>${healthCurve(0, lh.medium, lh.low)}</b>.`, `<button class="btn" id="fixCsv">${icon('export', 16)} Save as CSV</button><button class="btn" data-go="#/tool/change">${icon('doc', 16)} Draft a change</button>`) +
    `<div class="fix-wrap">${facets}<div>${groups || `<div class="panel empty" style="padding:48px">${icon('check', 22)}<div style="margin-top:8px">Nothing matches these filters.</div></div>`}</div></div><datalist id="ownerList">${owners().map(o => `<option value="${esc(o)}">`).join('')}</datalist>`;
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
    <div class="meta">${a.Owner ? `<span class="who">${avatar(a.Owner, 20)}${esc(a.Owner.split(' ')[0])}</span>` : ''}${a.Due && Tracker.open(f) ? `<span class="due ${late ? 'late' : ''}">${late ? 'overdue' : 'due ' + esc(shortDate(a.Due))}</span>` : ''}${s !== 'Open' ? statusDot(s === 'Accepted' ? 'warning' : s, s === 'Accepted' ? 'Risk accepted' : s) : ''}<span class="tag t-grey">${esc(areaOf(f).label)}</span></div></div>
    <div class="fb">
      <div class="fb-grid"><div><h5>Why it matters</h5><p>${esc(f.why || 'See the guidance link for background.')}</p></div><div><h5>How to fix it</h5><p>${esc(f.how || 'Follow the guidance link.')}</p></div></div>
      ${f.powershell ? `<pre class="code" aria-label="PowerShell">${codeHtml(f.powershell)}</pre>` : ''}
      ${r ? `<div class="accepted-note">${icon('flag', 14)} Risk accepted by ${esc(r.By || 'you')} on ${esc(shortDate(r.On))}${r.Until ? `, review by ${esc(shortDate(r.Until))}` : ''}. Reason: ${esc(r.Reason)}</div>` : ''}
      <div class="track-row"><div><label class="lbl" for="o-${f.id}">Owner</label><input class="field" id="o-${f.id}" list="ownerList" data-tk="Owner" value="${esc(a.Owner || '')}" placeholder="Who is fixing it"></div>
        <div><label class="lbl" for="d-${f.id}">Due</label><input class="field" id="d-${f.id}" type="date" data-tk="Due" value="${esc(a.Due || '')}"></div>
        <div><label class="lbl" for="s-${f.id}">Status</label><select class="field" id="s-${f.id}" data-tk="Status"${r ? ' disabled' : ''}>${['Open', 'In progress', 'Blocked', 'Done'].map(x => `<option${(a.Status || 'Open') === x ? ' selected' : ''}>${x}</option>`).join('')}</select></div>
        <div><label class="lbl" for="t-${f.id}">Ticket or change</label><input class="field" id="t-${f.id}" data-tk="Ticket" value="${esc(a.Ticket || '')}" placeholder="e.g. CHG0012345"></div></div>
      <div class="fb-actions">${Act.fixButton(f)}${f.powershell ? `<button class="btn sm" data-copy="${esc(f.powershell)}">${icon('copy', 14)} Copy PowerShell</button>` : ''}${f.doc ? `<button class="btn sm" data-host='${esc(JSON.stringify({ type: 'openUrl', url: f.doc, toast: 'Opens Microsoft Learn in your browser' }))}'>${icon('ext', 14)} Microsoft guidance</button>` : ''}<button class="btn sm" data-go="#/tool/change/${f.id}">${icon('doc', 14)} Draft a change</button>${r ? `<button class="btn sm" data-unrisk="${f.id}">Reopen</button>` : `<button class="btn sm" data-risk="${f.id}">${icon('flag', 14)} Accept the risk</button>`}
        <span class="fw-tags">${f.tags.map(t => `<span class="tag t-accent">${esc(t)}</span>`).join('')}</span></div>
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
  set(/admin account\(s\) have no MFA/, { Owner: 'Priya Shah', Due: day(2), Status: 'In progress' });
  set(/SAML signing certificate/, { Owner: 'Tom Hughes', Due: day(-1), Status: 'Open' });
  set(/expose management ports/, { Owner: 'Ben Carter', Due: day(7), Status: 'Blocked', Notes: 'Waiting on Bastion budget' });
  set(/third-party app\(s\) hold high-risk/, { Owner: 'Tom Hughes', Due: day(10), Status: 'Open' });
  set(/update ring\(s\) are paused/, { Owner: 'Ben Carter', Status: 'Done' });
  set(/stopped but not deallocated/, { Owner: 'Ben Carter', Status: 'Done' });
  set(/DKIM signing is not enabled/, { Owner: 'Priya Shah', Status: 'Done' });
  const r = by(/privileged account\(s\) are synced/); if (r) Tracker.risk[r.key] = { Finding: r.finding, Reason: 'Two tier-0 service accounts stay synced until the AD forest retires in Q2', Until: day(70), By: 'Alex Morgan', On: day(-12) };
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
