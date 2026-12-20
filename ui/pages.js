/* AEV 2.0 pages: Today, Fix list, Insights, Explore pages, 360 pages, Track and Tools. */
'use strict';

const NAV = [
  { label: 'Home', items: [{ id: 'today', label: 'Today', icon: 'home' }, { id: 'dashboards', label: 'Dashboards', icon: 'dash' }] },
  { label: 'Fix', items: [{ id: 'fix', label: 'Fix list', icon: 'fix', areas: '*' }, { id: 'insights', label: 'Insights', icon: 'insight' }] },
  { label: 'Explore', items: [
    { id: 'people', label: 'People', icon: 'people', areas: ['Identity', 'Users', 'Security'] },
    { id: 'devices', label: 'Devices', icon: 'device', areas: ['Devices'] },
    { id: 'apps', label: 'Apps', icon: 'apps', areas: ['Apps'] },
    { id: 'groups', label: 'Groups & Teams', icon: 'groups', areas: ['Groups'] },
    { id: 'data', label: 'Data & sharing', icon: 'data', areas: ['Collaboration', 'Usage'] },
    { id: 'licences', label: 'Licences & cost', icon: 'licence', areas: ['Licences'] },
    { id: 'azure', label: 'Azure & servers', icon: 'azure', areas: ['Azure', 'Servers'] },
    { id: 'tenant', label: 'Tenant & health', icon: 'tenant', areas: ['Tenant', 'Service Health'] }] },
  { label: 'Track', items: [{ id: 'changes', label: 'Changes', icon: 'changes' }, { id: 'frameworks', label: 'Frameworks', icon: 'shield' }, { id: 'reports', label: 'Reports', icon: 'report' }] },
  { label: 'Tools', items: [{ id: 'toolbox', label: 'Toolbox', icon: 'tools' }, { id: 'portfolio', label: 'Portfolio', icon: 'portfolio' }, { id: 'permissions', label: 'Permissions', icon: 'key' }] }
];
const ALIAS = { user: 'people', device: 'devices', app: 'apps', group: 'groups', tool: 'toolbox' };

function renderNav() {
  const open = id => Store.findings.filter(f => State.fix(f.id).status !== 'done' && State.fix(f.id).status !== 'accepted');
  const all = open();
  $('#sidebar').innerHTML = NAV.map(g => `<div class="nav-group"><div class="nav-label">${esc(g.label)}</div>${g.items.map(it => {
    let badge = '';
    if (it.areas) { const fs = it.areas === '*' ? all : all.filter(f => it.areas.includes(f.area)); const hi = fs.filter(f => f.severity === 'High').length; const md = fs.filter(f => f.severity === 'Medium').length; if (it.areas === '*') badge = `<span class="count high">${fs.filter(f => f.severity !== 'Low').length}</span>`; else if (hi) badge = `<span class="count high">${hi}</span>`; else if (md) badge = `<span class="count med">${md}</span>`; }
    return `<a class="nav-item" href="#/${it.id}" data-nav="${it.id}">${icon(it.icon)}<span>${esc(it.label)}</span>${badge}</a>`;
  }).join('')}</div>`).join('') + `<div class="foot"><span class="dot"></span>Refreshed ${esc(fmtWhen(Store.d.collected))}<br><span class="faint">AEV ${esc(Store.d.aevVersion)} · read-only · nothing leaves this PC</span></div>`;
}
function markNav(name) { const n = ALIAS[name] || name; $$('.nav-item').forEach(a => a.classList.toggle('active', a.dataset.nav === n)); }
function fmtWhen(iso) { if (!iso) return ''; const d = new Date(iso); return d.toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' }) + ', ' + d.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }); }
function firstName() { const a = String(Store.d.collectedBy || ''); const n = a.split('@')[0].split(/[._]/)[0]; return n ? n[0].toUpperCase() + n.slice(1) : ''; }
function head(title, answer, actions, crumbs) {
  return `${crumbs ? `<div class="crumbs">${crumbs}</div>` : ''}<div class="page-head"><div><h1>${esc(title)}</h1>${answer ? `<div class="answer">${answer}</div>` : ''}</div><div class="actions">${actions || ''}</div></div>`;
}
const refreshBtn = () => `<button class="btn" data-host='{"type":"refresh","toast":"Refreshing the estate"}'>${icon('refresh', 16)} Refresh</button>`;
const exportBtn = () => `<button class="btn" data-go="#/reports">${icon('export', 16)} Export</button>`;
function tabs(id, list, active) { return `<div class="split" style="margin:2px 0 6px;gap:6px;flex-wrap:wrap">${list.map(t => `<button class="chip ${t.id === active ? 'on' : ''}" data-go="#/${id}/${t.id}">${esc(t.label)}${t.n !== undefined ? ` <span class="faint">${t.n}</span>` : ''}</button>`).join('')}</div>`; }
function n(key) { return Store.rows(key).length; }

// ---------------------------------------------------------------------------------------------
// Today
// ---------------------------------------------------------------------------------------------
route('today', () => {
  const d = Store.d, h = d.health;
  const hs = Store.metric('HealthScore'); const prev = hs.length > 1 ? hs[hs.length - 2].v : null; const delta = prev !== null ? Math.round(h.score - prev) : null;
  const hour = new Date().getHours(); const greet = hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
  const open = Store.findings.filter(f => !['done', 'accepted'].includes(State.fix(f.id).status));
  const top = open.filter(f => f.severity === 'High').slice(0, 5);
  const label = h.score >= 80 ? ['Healthy', 'p-good'] : h.score >= 55 ? ['Needs attention', 'p-med'] : ['At risk', 'p-high'];
  const C = 2 * Math.PI * 88, arc = C * .75;
  window.afterRender = main => { const a = $('.score .arc', main); if (a) requestAnimationFrame(() => requestAnimationFrame(() => { a.style.strokeDashoffset = String(arc * (1 - h.score / 100)); })); };

  // expiring this month: Apple tokens, app credentials, SAML, renewals
  const exp = [];
  for (const a of Store.rows('AppleTokens')) if (a.DaysLeft !== null && a.DaysLeft <= 45) exp.push({ d: a.DaysLeft, t: a.Token, k: a.Type, ic: 'apple', go: '#/devices/apple' });
  for (const c of Store.rows('AppCredentials')) if (c.DaysLeft !== null && c.DaysLeft >= -7 && c.DaysLeft <= 45) exp.push({ d: c.DaysLeft, t: c.App, k: `App ${String(c.Type).toLowerCase()}`, ic: 'key', go: '#/app/' + encodeURIComponent(c.App) });
  for (const s of Store.rows('SamlCertificates')) if (s.DaysLeft !== null && s.DaysLeft >= -7 && s.DaysLeft <= 45) exp.push({ d: s.DaysLeft, t: s.App, k: 'SAML certificate', ic: 'lock', go: '#/app/' + encodeURIComponent(s.App) });
  for (const r of Store.rows('Renewals')) if (r.DaysLeft !== null && r.DaysLeft <= 45) exp.push({ d: r.DaysLeft, t: r.Subscription, k: r.Trial ? 'Trial ends' : r.Status === 'Enabled' ? 'Renewal' : 'In grace period', ic: 'calendar', go: '#/licences/renewals' });
  exp.sort((a, b) => a.d - b.d);
  const expHtml = exp.slice(0, 7).map(e => { const c = e.d < 0 ? 'high' : e.d <= 14 ? 'high' : e.d <= 30 ? 'med' : 'low'; return `<li data-go="${e.go}" style="cursor:pointer"><span class="ico-c" style="background:var(--${c}-soft);color:var(--${c})">${icon(e.ic, 17)}</span><div><div style="font-weight:500">${esc(e.t)}</div><div class="faint" style="font-size:12px">${esc(e.k)}</div></div><span class="when"><span class="pill p-${c}">${e.d < 0 ? 'Expired' : esc(daysText(e.d))}</span></span></li>`; }).join('');

  const changes = Store.rows('Changes').slice(0, 6).map(c => { const cl = c.Impact === 'Worse' ? 'high' : c.Impact === 'Better' ? 'good' : c.Impact === 'Review' ? 'med' : 'na'; return `<li><span class="ico-c" style="background:var(--${cl}-soft);color:var(--${cl})">${icon(c.Impact === 'Better' ? 'check' : c.Impact === 'Worse' ? 'warn' : 'eye', 16)}</span><div><div style="font-weight:500">${esc(c.Change)}</div><div class="faint" style="font-size:12px;max-width:420px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(c.Detail || (c.From + ' to ' + c.To))}</div></div><span class="when">${esc(c.Area)}</span></li>`; }).join('');

  const waste = Store.overview('Potential savings'), lw = Store.overview('Licence waste');
  const cop = Store.tile('Usage & Storage', 'Copilot readiness');
  const tilesWanted = [['Secure Score', 'SecureScorePct', '#/insights'], ['MFA registered', 'MfaPct', '#/people/mfa'], ['Device compliance', 'DeviceCompliancePct', '#/devices'], ['Windows 11', 'Win11Pct', '#/devices'], ['Global Admins', 'GlobalAdmins', '#/people/admins'], ['Risky users', 'RiskyUsers', '#/people/risk'], ['App credentials', 'AppCredExpiring', '#/apps/credentials'], ['Open security alerts', 'OpenAlerts', '#/insights']];
  return `
  <div class="page-head"><div><h1>${greet}${firstName() ? ', ' + esc(firstName()) : ''}</h1><div class="answer">${esc(d.tenant.name)} · refreshed ${esc(fmtWhen(d.collected))} · <b>${open.filter(f => f.severity === 'High').length} high-priority issues</b> and <b>${exp.filter(e => e.d <= 30).length} things expiring</b> in the next 30 days.</div></div>
  <div class="actions">${refreshBtn()}<button class="btn" data-go="#/dashboards">${icon('tv', 16)} TV mode</button>${exportBtn()}</div></div>
  <div class="grid g-today">
    <div class="card hero">
      <div class="score"><svg viewBox="0 0 200 200"><circle class="track" cx="100" cy="100" r="88" fill="none" stroke-width="14" stroke-dasharray="${arc} ${C}" stroke-linecap="round"/><circle class="arc" cx="100" cy="100" r="88" fill="none" stroke="${scoreColour(h.score)}" stroke-width="14" stroke-dasharray="${arc} ${C}" stroke-dashoffset="${arc}"/></svg>
        <div class="num"><div><b>${h.score}</b><small>estate health</small><em class="${label[1]}">${label[0]}</em></div></div></div>
      <div>
        <h2>${h.high} high-priority issues need attention</h2>
        <p>${open.length} open findings across ${new Set(open.map(f => f.area)).size} areas. ${delta !== null ? `Health is <span class="delta ${delta >= 0 ? 'up' : 'down'}">${delta >= 0 ? '+' : ''}${delta}</span> since the last snapshot.` : ''}</p>
        <div class="sev-row"><div class="sev-box" style="background:var(--high-soft);color:var(--high)"><b>${h.high}</b><span>High</span></div><div class="sev-box" style="background:var(--med-soft);color:var(--med)"><b>${h.medium}</b><span>Medium</span></div><div class="sev-box" style="background:var(--low-soft);color:var(--low)"><b>${h.low}</b><span>Low</span></div></div>
        <div class="split"><button class="btn primary" data-go="#/fix">${icon('fix', 16)} Open the Fix list</button><button class="btn" data-go="#/frameworks">${icon('shield', 16)} Frameworks</button></div>
      </div>
    </div>
    <div class="card fixnext"><div class="card-head"><h2>Fix next</h2><span class="sub">highest impact first</span><a class="more" href="#/fix">All ${open.length}</a></div>
      <ul>${top.map(f => `<li data-go="#/fix/${f.id}"><span class="dot" style="background:var(--high)"></span><div><div class="f">${esc(f.finding)}</div><div class="a">${esc(f.area)}${f.tags.length ? ' · ' + esc(f.tags[0]) : ''}</div></div><span class="go">${icon('chev', 16)}</span></li>`).join('')}</ul>
    </div>
  </div>
  <div class="tiles tiles-4" style="margin-top:16px">${tilesWanted.map(([t, m, g]) => tileHtml(Store.overview(t), { metric: m, go: g })).join('')}</div>
  <div class="grid g-3" style="margin-top:8px">
    <div class="card mini-list"><div class="card-head"><h2>Expiring soon</h2><span class="sub">next 45 days</span></div><ul>${expHtml || '<div class="empty">Nothing expiring</div>'}</ul></div>
    <div class="card mini-list"><div class="card-head"><h2>Since you last looked</h2><a class="more" href="#/changes">Changes</a></div><ul>${changes || '<div class="empty">No changes</div>'}</ul></div>
    <div class="card"><div class="card-head"><h2>Money and readiness</h2></div>
      <div class="money"><div class="m"><b>${esc(waste ? waste.value : '-')}</b><span>possible savings</span></div><div class="m"><b>${esc(lw ? lw.value : '-')}</b><span>licences wasted</span></div><div class="m" data-go="#/data/copilot" style="cursor:pointer"><b>${esc(cop ? cop.value : '-')}</b><span>Copilot readiness</span></div></div>
      <div style="margin-top:18px" class="card-head"><h3 style="font-size:13px">Health and Secure Score</h3><span class="sub">last ${Store.metric('HealthScore').length} snapshots</span></div>
      ${Chart.line([{ name: 'Health', colour: 'var(--accent)', pts: Store.metric('HealthScore') }, { name: 'Secure Score %', colour: 'var(--teal)', pts: Store.metric('SecureScorePct') }], { h: 150, w: 420, min: 0, max: 100, label: 'Health and Secure Score over time' })}
    </div>
  </div>`;
});

// ---------------------------------------------------------------------------------------------
// Fix list
// ---------------------------------------------------------------------------------------------
const FixUi = { sev: new Set(['High', 'Medium', 'Low']), area: null, status: 'open', fw: null };
const OWNERS = ['Alex Morgan', 'Priya Shah', 'Tom Hughes', 'Isla Chen', 'Sam Patel'];
function seedDemoState() {
  if (!Store.d.demo || State.all.seeded) return;
  const hi = Store.findings.filter(f => f.severity === 'High');
  hi.forEach((f, i) => { if (i < 7) State.all.fix[f.id] = { owner: OWNERS[i % OWNERS.length], due: new Date(Date.now() + (i * 3 + 2) * 864e5).toISOString().slice(0, 10), status: i === 2 ? 'progress' : i === 5 ? 'progress' : 'open', ticket: i === 0 ? 'INC0042187' : '' }; });
  const md = Store.findings.filter(f => f.severity === 'Medium');
  if (md[3]) State.all.fix[md[3].id] = { status: 'done', owner: 'Priya Shah' };
  if (md[6]) State.all.fix[md[6].id] = { status: 'done', owner: 'Tom Hughes' };
  if (md[9]) State.all.fix[md[9].id] = { status: 'accepted', owner: 'Alex Morgan', reason: 'Legacy line-of-business app, replaced in Q2' };
  State.all.seeded = true; State.save();
}
function codeHtml(ps) {
  return String(ps).split('\n').map(line => {
    if (/^\s*#/.test(line)) return `<span class="c">${esc(line)}</span>`;
    return esc(line).replace(/\b((?:Get|Set|Invoke|Select|Where|Resolve|Connect|New|Remove|Update)-[A-Za-z]+)\b/g, '<span class="k">$1</span>').replace(/(&#39;.*?&#39;|&quot;.*?&quot;)/g, '<span class="s">$1</span>');
  }).join('\n');
}
function findingCard(f, open) {
  const st = State.fix(f.id); const sc = sevClass(f.severity);
  const statusLbl = { open: 'Open', progress: 'In progress', done: 'Fixed', accepted: 'Risk accepted' }[st.status || 'open'];
  const statusCls = { open: 'na', progress: 'accent', done: 'good', accepted: 'med' }[st.status || 'open'];
  return `<div class="finding ${open ? 'open' : ''}" id="${f.id}"><div class="fh" data-toggle="${f.id}"><div class="sevbar" style="background:var(--${sc === 'na' ? 'na' : sc})"></div>
    <div><div class="ft">${esc(f.finding)}</div><div class="fd">${esc(f.detail)}</div></div>
    <div class="meta">${sevPill(f.severity)}<span class="pill p-na">${esc(f.area)}</span><span class="pill p-${statusCls}">${statusLbl}</span>${st.owner ? `<span class="owner">${avatar(st.owner, 20)}${esc(st.owner.split(' ')[0])}</span>` : ''}${st.due ? `<span class="faint" style="font-size:12px">due ${esc(new Date(st.due).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }))}</span>` : ''}</div></div>
    <div class="fb"><div class="fb-grid"><div><h5>Why it matters</h5><p>${esc(f.why || 'See the detail above.')}</p></div><div><h5>How to fix it</h5><p>${esc(f.how || 'Review the items listed and decide whether each one is expected.')}</p></div></div>
    ${f.powershell ? `<pre class="code">${codeHtml(f.powershell)}</pre>` : ''}
    <div class="tags">${f.tags.map(t => `<span class="tag">${esc(t)}</span>`).join('')}</div>
    <div class="fb-actions"><select class="btn sm" data-owner="${f.id}"><option value="">Owner</option>${OWNERS.map(o => `<option ${st.owner === o ? 'selected' : ''}>${esc(o)}</option>`).join('')}</select><input class="btn sm" type="date" data-due="${f.id}" value="${esc(st.due || '')}"><button class="btn sm" data-status="${f.id}|progress">${icon('play', 14)} Start</button><button class="btn sm" data-status="${f.id}|done">${icon('check', 14)} Mark fixed</button><button class="btn sm" data-status="${f.id}|accepted">Accept risk</button>${f.powershell ? `<button class="btn sm" data-copy="${esc(f.powershell)}">${icon('copy', 14)} Copy PowerShell</button>` : ''}${f.doc ? `<button class="btn sm subtle" data-host='${esc(JSON.stringify({ type: 'openUrl', url: f.doc, toast: 'Opens Microsoft Learn in your browser' }))}'>${icon('ext', 14)} Microsoft Learn</button>` : ''}<button class="btn sm subtle" data-copy="${esc(f.finding + '\n\n' + f.detail + '\n\nWhy: ' + f.why + '\nFix: ' + f.how)}">${icon('doc', 14)} Copy as ticket</button></div></div></div>`;
}
route('fix', arg => {
  seedDemoState();
  const all = Store.findings;
  const stOf = f => State.fix(f.id).status || 'open';
  const done = all.filter(f => stOf(f) === 'done').length, acc = all.filter(f => stOf(f) === 'accepted').length, prog = all.filter(f => stOf(f) === 'progress').length;
  let list = all.filter(f => FixUi.sev.has(f.severity));
  if (FixUi.area) list = list.filter(f => f.area === FixUi.area);
  if (FixUi.status === 'open') list = list.filter(f => !['done', 'accepted'].includes(stOf(f))); else if (FixUi.status !== 'all') list = list.filter(f => stOf(f) === FixUi.status);
  if (FixUi.fw) list = list.filter(f => f.tags.some(t => t.startsWith(FixUi.fw)));
  const areas = [...new Set(all.map(f => f.area))].sort();
  const cnt = (fn) => all.filter(fn).length;
  window.afterRender = main => {
    $$('[data-toggle]', main).forEach(el => el.onclick = () => el.parentElement.classList.toggle('open'));
    $$('[data-fsev]', main).forEach(el => el.onchange = () => { el.checked ? FixUi.sev.add(el.dataset.fsev) : FixUi.sev.delete(el.dataset.fsev); render(); });
    $$('[data-farea]', main).forEach(el => el.onclick = () => { FixUi.area = FixUi.area === el.dataset.farea ? null : el.dataset.farea; render(); });
    $$('[data-fstatus]', main).forEach(el => el.onclick = () => { FixUi.status = el.dataset.fstatus; render(); });
    $$('[data-ffw]', main).forEach(el => el.onclick = () => { FixUi.fw = FixUi.fw === el.dataset.ffw ? null : el.dataset.ffw; render(); });
    $$('[data-status]', main).forEach(el => el.onclick = e => { e.stopPropagation(); const [id, s] = el.dataset.status.split('|'); State.setFix(id, { status: s }); toast(s === 'done' ? 'Marked as fixed' : s === 'accepted' ? 'Risk accepted for 90 days' : 'Marked as in progress'); renderNav(); render(); });
    $$('[data-owner]', main).forEach(el => el.onchange = () => { State.setFix(el.dataset.owner, { owner: el.value }); render(); });
    $$('[data-due]', main).forEach(el => el.onchange = () => { State.setFix(el.dataset.due, { due: el.value }); });
    if (arg) { const el = document.getElementById(arg); if (el) { el.classList.add('open'); el.scrollIntoView({ block: 'center' }); } }
  };
  const pct = Math.round(100 * (done + acc) / Math.max(1, all.length));
  return head('Fix list', `<b>${all.length - done - acc} open</b> of ${all.length} findings, ranked by severity. ${prog} in progress, ${done} fixed and ${acc} accepted as a known risk.`, `${refreshBtn()}<button class="btn" data-go="#/reports">${icon('export', 16)} Export tracker</button>`) + `
  <div class="fix-layout"><div class="facets">
    <div class="card progress-card"><div class="faint" style="font-size:12px">Progress this month</div><div style="font-family:var(--font-display);font-size:24px;font-weight:600">${pct}%</div><div class="bar"><i style="width:${pct}%"></i></div><div class="faint" style="font-size:12px">${done + acc} of ${all.length} closed</div></div>
    <div class="facet"><h4>Status</h4>${[['open', 'Open', all.length - done - acc], ['progress', 'In progress', prog], ['done', 'Fixed', done], ['accepted', 'Risk accepted', acc], ['all', 'Everything', all.length]].map(([k, l, c]) => `<label data-fstatus="${k}" style="${FixUi.status === k ? 'background:var(--accent-soft);color:var(--accent-text);font-weight:600' : ''}"><span>${l}</span><span>${c}</span></label>`).join('')}</div>
    <div class="facet"><h4>Severity</h4>${['High', 'Medium', 'Low'].map(s => `<label><input type="checkbox" data-fsev="${s}" ${FixUi.sev.has(s) ? 'checked' : ''}><span class="dot" style="background:var(--${sevClass(s)})"></span><span>${s}</span><span>${cnt(f => f.severity === s)}</span></label>`).join('')}</div>
    <div class="facet"><h4>Area</h4>${areas.map(a => `<label data-farea="${esc(a)}" style="${FixUi.area === a ? 'background:var(--accent-soft);color:var(--accent-text);font-weight:600' : ''}"><span>${esc(a)}</span><span>${cnt(f => f.area === a)}</span></label>`).join('')}</div>
    <div class="facet"><h4>Framework</h4>${['CE', 'SCuBA', 'CIS', 'ZT'].map(k => `<label data-ffw="${k}" style="${FixUi.fw === k ? 'background:var(--accent-soft);color:var(--accent-text);font-weight:600' : ''}"><span>${({ CE: 'Cyber Essentials', SCuBA: 'CISA SCuBA', CIS: 'CIS', ZT: 'Zero Trust' })[k]}</span><span>${cnt(f => f.tags.some(t => t.startsWith(k)))}</span></label>`).join('')}</div>
  </div><div>${list.map(f => findingCard(f, f.id === arg)).join('') || '<div class="card empty">Nothing matches these filters.</div>'}</div></div>`;
});

// ---------------------------------------------------------------------------------------------
// Insights: attack paths, CA gaps, hygiene
// ---------------------------------------------------------------------------------------------
route('insights', () => {
  const paths = [];
  for (const u of Store.users.values()) {
    if (u.roles.length && u.mfa && u.mfa.MfaRegistered === false) paths.push({ start: u.name, steps: ['No MFA registered', u.roles.map(r => r.Role).slice(0, 2).join(', ')], end: 'One stolen password gives admin control', fix: 'Register phishing-resistant MFA for this admin today and require it for admin roles.', go: '#/user/' + encodeURIComponent(u.upn) });
    if (u.roles.length && u.legacy.length) paths.push({ start: u.name, steps: ['Legacy authentication in use', u.roles[0].Role], end: 'MFA can be bypassed', fix: 'Block legacy authentication with Conditional Access.', go: '#/user/' + encodeURIComponent(u.upn) });
  }
  const fw = Store.rows('Forwarding'); if (fw.length) paths.push({ start: `${fw.length} mailbox(es)`, steps: ['Auto-forward to external addresses', 'Mail leaves unseen'], end: 'Classic sign of a compromised mailbox', fix: 'Review each rule and block external auto-forwarding in Exchange.', go: '#/data/forwarding' });
  const dorm = Store.rows('DormantApps').filter(a => a.Kind === 'App registration'); if (dorm.length) paths.push({ start: `${dorm.length} dormant app(s)`, steps: ['Live secrets nobody uses', 'Unwatched service principal'], end: 'Quiet persistence for an attacker', fix: 'Remove unused secrets and certificates, then delete apps nobody owns.', go: '#/apps/dormant' });
  const any = Store.rows('SharingLinks').filter(l => l.Scope === 'Anyone' && l.Sensitive); if (any.length) paths.push({ start: `${any.length} Anyone link(s)`, steps: ['Sensitive sites', 'No sign-in needed'], end: 'Client and HR data open to anyone with the URL', fix: 'Remove these links and set Anyone links to expire.', go: '#/data/oversharing' });
  const risky = Store.rows('RiskyUsers'); if (risky.length) paths.push({ start: `${risky.length} risky user(s)`, steps: ['Flagged by Entra ID Protection', 'Still signing in'], end: 'Possible account takeover', fix: 'Require a password change on high user risk with a risk-based policy.', go: '#/people/risk' });
  const hyg = Store.rows('AdminHygiene');
  return head('Insights', `What an auditor or an attacker would notice first: <b>${paths.length} attack paths</b>, Conditional Access gaps and admin hygiene.`, refreshBtn()) + `
  <div class="card"><div class="card-head"><h2>Attack paths</h2><span class="sub">weaknesses that combine into a route to admin rights or data loss</span></div>
  ${paths.map(p => `<div class="attack"><span class="n start" ${p.go ? `data-go="${p.go}" style="cursor:pointer"` : ''}>${esc(p.start)}</span>${p.steps.map(s => `<span class="arr">${icon('chev', 14)}</span><span class="n">${esc(s)}</span>`).join('')}<span class="arr">${icon('chev', 14)}</span><span class="n end">${esc(p.end)}</span><div class="fix">${icon('check', 13)} ${esc(p.fix)}</div></div>`).join('') || '<div class="empty">No attack paths found</div>'}</div>
  ${section('CaCoverage', { title: 'Who no enabled Conditional Access policy protects', link: r => '#/user/' + encodeURIComponent(r.UPN) })}
  ${section('CaPolicies', { title: 'Conditional Access policies', fmt: { State: v => statusPill(v) } })}
  ${section('AdminHygiene', { link: r => '#/user/' + encodeURIComponent(r.UPN) })}
  ${section('LegacySignIns', { link: r => '#/user/' + encodeURIComponent(r.UPN) })}
  ${section('Alerts')}`;
});

// ---------------------------------------------------------------------------------------------
// Explore pages
// ---------------------------------------------------------------------------------------------
const userLink = r => '#/user/' + encodeURIComponent(r.UPN || r.Email || r.UpnOrAppId || r.User);
route('people', tab => {
  tab = tab || 'all';
  const users = Store.rows('Users'), members = users.filter(u => u.Type === 'Member');
  const mfaOff = Store.rows('MfaUsers').filter(m => !m.MfaRegistered && m.UserType === 'Member').length;
  const t = [{ id: 'all', label: 'Everyone', n: users.length }, { id: 'admins', label: 'Admins', n: n('PrivilegedRoles') }, { id: 'mfa', label: 'MFA', n: n('MfaUsers') }, { id: 'guests', label: 'Guests', n: n('Guests') }, { id: 'risk', label: 'Risk', n: n('RiskyUsers') }, { id: 'unused', label: 'Unused admin rights', n: n('UnusedAdmins') }];
  let body = '';
  if (tab === 'all') body = section('Users', { desc: false, title: 'Every account', link: userLink, cols: ['Name', 'UPN', 'Type', 'Department', 'JobTitle', 'Licences', 'LastSignIn', 'Source', 'Enabled'], chips: [{ label: 'Members', test: r => r.Type === 'Member' }, { label: 'Guests', test: r => r.Type === 'Guest' }, { label: 'Disabled', test: r => !r.Enabled }, { label: 'Inactive 90 days', test: r => r.DaysSinceSignIn === null || r.DaysSinceSignIn >= 90 }, { label: 'Synced', test: r => r.Source !== 'Cloud' }], placeholder: 'Filter by name, UPN, department or title' });
  if (tab === 'admins') body = section('PrivilegedRoles', { link: userLink }) + section('PhishAdmins') + section('PimSummary') + section('PimActivations', { link: r => '#/user/' + encodeURIComponent(r.User) });
  if (tab === 'mfa') body = `<div class="grid g-2" style="margin-top:14px"><div class="card"><div class="card-head"><h2>Registered methods</h2><span class="sub">members</span></div>${Chart.bars(Store.rows('MfaMethods').map(m => ({ label: m.Method, v: m.Members, text: m.PercentOfMembers + '%' })))}</div><div class="card"><div class="card-head"><h2>Phishing-resistant rollout</h2><span class="sub">by department</span></div>${Chart.bars(Store.rows('PhishResistant').slice(0, 8).map(m => ({ label: m.Department, v: m.Percent, text: m.Percent + '%', colour: 'var(--teal)' })))}</div></div>` + section('MfaUsers', { link: userLink, chips: [{ label: 'Not registered', test: r => !r.MfaRegistered }, { label: 'Admins', test: r => r.IsAdmin }, { label: 'Passwordless', test: r => r.Passwordless }] }) + section('AuthMethods');
  if (tab === 'guests') body = section('Guests', { link: r => '#/user/' + encodeURIComponent(r.Email) }) + section('GuestDomains') + section('GuestInviters');
  if (tab === 'risk') body = section('RiskyUsers', { link: userLink }) + section('SignInCountries') + section('LegacySignIns', { link: userLink });
  if (tab === 'unused') body = section('UnusedAdmins', { link: userLink });
  return head('People', `<b>${members.length} members</b> and ${n('Guests')} guests. ${mfaOff ? `<b>${mfaOff}</b> members have no MFA method, ` : ''}${n('PrivilegedRoles')} admin role assignments and ${n('RiskyUsers')} users at risk.`, refreshBtn() + exportBtn()) + `<div class="tiles">${['Users', 'MFA registered', 'MFA policy coverage', 'Global Admins', 'Risky users'].map(x => tileHtml(Store.overview(x), { metric: { 'MFA registered': 'MfaPct', 'MFA policy coverage': 'CaMfaCoveragePct', 'Global Admins': 'GlobalAdmins', 'Risky users': 'RiskyUsers', Users: 'Members' }[x] })).join('')}</div>` + tabs('people', t, tab) + body;
});
route('devices', tab => {
  tab = tab || 'all';
  const dev = Store.rows('Devices'), nc = dev.filter(d => d.Compliance !== 'Compliant').length;
  const t = [{ id: 'all', label: 'All devices', n: dev.length }, { id: 'updates', label: 'Updates', n: n('UpdateCompliance') }, { id: 'defender', label: 'Defender', n: n('Defender') }, { id: 'apple', label: 'Apple tokens', n: n('AppleTokens') }, { id: 'autopilot', label: 'Autopilot', n: n('Autopilot') }, { id: 'apps', label: 'App installs', n: n('AppInstalls') }, { id: 'rooms', label: 'Teams Rooms', n: n('TeamsRooms') }];
  let body = '';
  const os = Store.rows('DeviceOs');
  if (tab === 'all') body = `<div class="grid g-2" style="margin-top:14px"><div class="card"><div class="card-head"><h2>By platform</h2></div>${Chart.bars(os.map(o => ({ label: o.OS, v: o.Devices, text: `${o.CompliantPercent}% compliant` })), { lw: 90 })}</div><div class="card"><div class="card-head"><h2>Windows releases</h2></div>${Chart.bars(Store.rows('WindowsReleases').map(o => ({ label: o.Release, v: o.Devices, colour: /Windows 10/.test(o.Release) ? 'var(--med)' : 'var(--accent)' })), { lw: 150 })}</div></div>` + section('Devices', { desc: false, link: r => '#/device/' + encodeURIComponent(r.Device), cols: ['Device', 'User', 'OS', 'Release', 'Compliance', 'LastSync', 'Encrypted', 'Model'], chips: [{ label: 'Non-compliant', test: r => r.Compliance !== 'Compliant' }, { label: 'Not encrypted', test: r => r.Encrypted === false }, { label: 'Stale 30 days', test: r => r.DaysSinceSync >= 30 }, { label: 'Windows 10', test: r => /Windows 10/.test(r.Release) }] });
  if (tab === 'updates') body = section('UpdateCompliance') + section('UpdateRings') + section('FeatureProfiles') + section('BitLockerMissing', { link: r => '#/device/' + encodeURIComponent(r.Device) });
  if (tab === 'defender') body = section('NotInDefender', { link: r => '#/device/' + encodeURIComponent(r.Device) }) + section('Defender');
  if (tab === 'apple') body = `<div class="callout" style="margin-top:14px">${icon('apple')}<div><b>Apple push certificate and tokens</b><br>Renew the push certificate with the same Apple ID that created it. A new Apple ID means re-enrolling every iPhone, iPad and Mac.</div></div>` + section('AppleTokens', { fmt: { DaysLeft: (v) => v === null ? '' : `<span class="pill p-${v < 0 ? 'high' : v <= 30 ? 'med' : 'good'}">${v < 0 ? 'Expired' : v + ' days'}</span>` } });
  if (tab === 'autopilot') body = section('Autopilot');
  if (tab === 'apps') body = section('AppInstalls') + section('CompliancePolicies');
  if (tab === 'rooms') body = section('TeamsRooms');
  return head('Devices', `<b>${dev.length} devices</b> managed by Intune. <b>${nc}</b> are not compliant, ${n('NotInDefender')} are missing from Defender and ${Store.rows('AppleTokens').filter(a => a.Status !== 'OK').length} Apple tokens need attention.`, refreshBtn() + exportBtn()) + `<div class="tiles">${['Device compliance', 'Stale devices', 'Windows 11'].map(x => tileHtml(Store.overview(x), { metric: { 'Device compliance': 'DeviceCompliancePct', 'Windows 11': 'Win11Pct' }[x] })).join('')}${(Store.page.Devices.tiles || []).filter(t => /Apple|patch|BitLocker/.test(t.title)).map(t => tileHtml(t)).join('')}</div>` + tabs('devices', t, tab) + body;
});
route('apps', tab => {
  tab = tab || 'all';
  const t = [{ id: 'all', label: 'App registrations', n: n('AppRegistrations') }, { id: 'credentials', label: 'Secrets and certificates', n: n('AppCredentials') + n('SamlCertificates') }, { id: 'permissions', label: 'Permissions and consent', n: n('Consents') }, { id: 'dormant', label: 'Dormant apps', n: n('DormantApps') }];
  const appLink = r => '#/app/' + encodeURIComponent(r.App);
  let body = '';
  if (tab === 'all') body = section('AppRegistrations', { link: appLink, chips: [{ label: 'No owner', test: r => r.Owners === 0 }, { label: 'No sign-in 90 days', test: r => r.DaysSinceSignIn === null || r.DaysSinceSignIn >= 90 }] }) + section('SsoModes');
  if (tab === 'credentials') body = section('AppCredentials', { link: appLink, chips: [{ label: 'Expired', test: r => r.Status === 'Expired' }, { label: 'Expiring', test: r => r.Status === 'Expiring' }] }) + section('SamlCertificates', { link: appLink });
  if (tab === 'permissions') body = section('Consents', { link: appLink, chips: [{ label: 'High risk', test: r => r.Risk === 'High' }, { label: 'Application', test: r => r.Permission === 'Application' }] }) + section('ConsentSettings') + section('ConsentRequests');
  if (tab === 'dormant') body = section('DormantApps', { link: appLink });
  const exp = Store.rows('AppCredentials').filter(c => c.Status !== 'OK').length;
  return head('Apps', `<b>${n('AppRegistrations')} app registrations</b>, ${Store.rows('Consents').filter(c => c.Risk === 'High').length} third-party apps with high-risk permissions, <b>${exp}</b> secrets or certificates expired or expiring and ${n('DormantApps')} dormant apps.`, refreshBtn() + exportBtn()) + `<div class="tiles">${['App credentials', 'SAML certificates'].map(x => tileHtml(Store.overview(x), { metric: { 'App credentials': 'AppCredExpiring', 'SAML certificates': 'SamlAttention' }[x] })).join('')}</div>` + tabs('apps', t, tab) + body;
});
route('groups', tab => {
  tab = tab || 'all';
  const t = [{ id: 'all', label: 'All groups', n: n('Groups') }, { id: 'teams', label: 'Teams', n: n('TeamsList') }];
  const gl = r => '#/group/' + encodeURIComponent(r.Name || r.Team);
  const sum = Store.rows('GroupSummary');
  const body = tab === 'teams' ? section('TeamsList', { link: gl, chips: [{ label: 'No owner', test: r => r.Owners === 0 }, { label: 'Public', test: r => r.Visibility === 'Public' }] }) : section('Groups', { link: gl, chips: [{ label: 'Ownerless', test: r => r.Owners === 0 }, { label: 'Dynamic', test: r => r.Dynamic }, { label: 'Teams', test: r => r.Team }, { label: 'Synced', test: r => r.Source !== 'Cloud' }] });
  return head('Groups & Teams', `<b>${n('Groups')} groups</b> including ${n('TeamsList')} Teams. ${sum.reduce((a, s) => a + (s.Ownerless || 0), 0)} have no owner.`, refreshBtn()) + `<div class="tiles">${sum.map(s => tileHtml({ title: s.Type, value: s.Groups, detail: `${s.Dynamic} dynamic, ${s.Ownerless} ownerless`, state: s.Ownerless ? 'warn' : 'good' })).join('')}</div>` + tabs('groups', t, tab) + body;
});
route('data', tab => {
  tab = tab || 'copilot';
  const t = [{ id: 'copilot', label: 'Copilot readiness' }, { id: 'oversharing', label: 'Oversharing', n: n('SharingLinks') }, { id: 'email', label: 'Email authentication', n: n('EmailAuth') }, { id: 'forwarding', label: 'Forwarding', n: n('Forwarding') }, { id: 'storage', label: 'Mailboxes and storage' }, { id: 'labels', label: 'Labels and DLP', n: n('Labels') }];
  const cop = Store.rows('CopilotReadiness'); const ct = Store.tile('Usage & Storage', 'Copilot readiness'); const score = ct ? parseInt(ct.value) : null;
  let body = '';
  if (tab === 'copilot') body = `<div class="grid" style="grid-template-columns:300px 1fr;margin-top:14px"><div class="card" style="text-align:center"><div class="card-head"><h2>Readiness score</h2></div><div style="display:grid;place-items:center">${Chart.ring(score, scoreColour(score), 150)}</div><p class="muted" style="font-size:13px">${score >= 80 ? 'Ready to switch Copilot on more widely.' : score >= 55 ? 'Nearly ready: fix the blockers first.' : 'Not ready: Copilot would surface overshared content.'}</p><button class="btn primary" data-go="#/fix">${icon('fix', 16)} Fix the blockers</button></div>
    <div class="card"><div class="card-head"><h2>What the score is made of</h2><span class="sub">weighted, lowest first</span></div>${cop.map(c => `<div style="display:grid;grid-template-columns:150px 1fr 60px 96px;gap:12px;align-items:center;padding:9px 0;border-bottom:1px solid var(--divider)"><b style="font-weight:600;font-size:13px">${esc(c.Factor)}<span class="faint" style="font-weight:400;font-size:11.5px;display:block">weight ${c.Weight}%</span></b><div><div class="bar" style="height:8px"><i style="width:${c.Score || 0}%;background:${scoreColour(c.Score)}"></i></div><div class="faint" style="font-size:12px;margin-top:4px">${esc(c.Detail)}</div></div><b style="text-align:right;font-family:var(--font-display);font-size:18px">${c.Score === null ? '-' : c.Score}</b><span style="text-align:right">${statusPill(c.Status)}</span></div>`).join('')}</div></div>` + section('CopilotDept') + section('CopilotInactive', { link: userLink });
  if (tab === 'oversharing') body = `<div class="grid g-3" style="margin-top:14px">${[['Anyone links', Store.rows('SharingLinks').filter(l => l.Scope === 'Anyone').length, 'no sign-in needed', 'high'], ['On sensitive sites', Store.rows('SharingLinks').filter(l => l.Scope === 'Anyone' && l.Sensitive).length, 'HR, finance, legal, client', 'high'], ['Organisation-wide links', Store.rows('SharingLinks').filter(l => l.Scope === 'Organisation').length, 'anyone in the tenant', 'med']].map(x => `<div class="tile"><span class="state st-${x[3] === 'high' ? 'bad' : 'warn'}"></span><div class="t">${x[0]}</div><div class="v">${x[1]}</div><div class="s">${x[2]}</div></div>`).join('')}</div>` + section('OversharingSites', { fmt: { Risk: v => sevPill(v) } }) + section('SharingLinks', { chips: [{ label: 'Anyone', test: r => r.Scope === 'Anyone' }, { label: 'Sensitive', test: r => r.Sensitive }, { label: 'Never expires', test: r => r.Expires === 'Never' }, { label: 'Edit', test: r => r.Access === 'Edit' }] }) + section('SharingSettings');
  if (tab === 'email') body = `<div class="grid g-3" style="margin-top:14px">${Store.rows('EmailAuth').map(e => `<div class="card"><div class="card-head"><h3 class="mono" style="font-size:13px">${esc(e.Domain)}</h3><span class="more">${statusPill(e.Status === 'Microsoft domain' ? 'Managed' : e.Status)}</span></div><dl class="kv" style="grid-template-columns:70px 1fr"><dt>SPF</dt><dd>${statusPill(e.SPF)}</dd><dt>DKIM</dt><dd>${statusPill(e.DKIM)}</dd><dt>DMARC</dt><dd>${statusPill(e.DMARC === 'Missing' ? 'Missing' : e.DMARC === 'p=none' ? 'Weak: p=none' : 'Good: ' + e.DMARC)}</dd></dl>${e.Fix ? `<div class="callout" style="margin-top:12px;padding:10px 12px;font-size:12.5px">${icon('info', 16)}<div>${esc(e.Fix)}</div></div>` : ''}${e.SpfRecord ? `<pre class="code" style="font-size:11px">${esc(e.SpfRecord)}${e.DmarcRecord ? '\n' + esc(e.DmarcRecord) : ''}</pre>` : ''}</div>`).join('')}</div><p class="desc" style="margin-top:12px">Looked up from this PC with your own DNS resolver. Nothing is sent to a third-party service.</p>`;
  if (tab === 'forwarding') body = section('Forwarding', { link: userLink }) + section('SharedLicensed');
  if (tab === 'storage') body = section('UsageServices') + section('Mailboxes', { link: userLink, chips: [{ label: 'Over 90%', test: r => r.UsedPercent >= 90 }, { label: 'No archive', test: r => !r.HasArchive }] }) + section('MailboxNoArchive') + section('OneDrive', { link: userLink }) + section('SharePoint');
  if (tab === 'labels') body = section('Labels') + section('DlpAlerts');
  return head('Data & sharing', `Copilot readiness <b>${score}/100</b>, <b>${Store.rows('SharingLinks').filter(l => l.Scope === 'Anyone').length} Anyone links</b> found and ${Store.rows('EmailAuth').filter(e => e.Status === 'Good').length} of ${Store.rows('EmailAuth').filter(e => e.Status !== 'Microsoft domain').length} email domains fully protected against spoofing.`, refreshBtn() + exportBtn()) + tabs('data', t, tab) + body;
});
route('licences', tab => {
  tab = tab || 'all';
  const lic = Store.rows('Licences'), ren = Store.rows('Renewals');
  const t = [{ id: 'all', label: 'Subscriptions', n: lic.length }, { id: 'renewals', label: 'Renewal calendar', n: ren.length }, { id: 'waste', label: 'Waste' }];
  let body = '';
  if (tab === 'all') body = section('Licences', { cols: ['Licence', 'Purchased', 'Assigned', 'Available', 'UsedPercent', 'OnDisabledUsers', 'InactiveAssigned', 'PricePerMonth', 'WastePerMonth', 'Status'], fmt: { PricePerMonth: v => v ? '$' + num(v) : '', WastePerMonth: v => v ? `<b style="color:var(--high)">$${num(v)}</b>` : '' } });
  if (tab === 'renewals') {
    const now = new Date(); const y = now.getFullYear(), m = now.getMonth();
    const months = [0, 1, 2].map(k => new Date(y, m + k, 1));
    const ev = ren.filter(r => r.Date);
    const cal = mo => { const first = new Date(mo.getFullYear(), mo.getMonth(), 1); const startDay = (first.getDay() + 6) % 7; const days = new Date(mo.getFullYear(), mo.getMonth() + 1, 0).getDate(); let h = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].map(d => `<div class="dh">${d}</div>`).join(''); for (let i = 0; i < startDay; i++) h += '<div class="d out"></div>'; for (let dd = 1; dd <= days; dd++) { const iso = `${mo.getFullYear()}-${String(mo.getMonth() + 1).padStart(2, '0')}-${String(dd).padStart(2, '0')}`; const es = ev.filter(e => e.Date === iso); const today = iso === now.toISOString().slice(0, 10); h += `<div class="d ${today ? 'today' : ''}">${dd}${es.map(e => `<span class="ev" style="background:var(--${e.Status !== 'Enabled' ? 'high' : e.Trial ? 'med' : 'accent'}-soft);color:var(--${e.Status !== 'Enabled' ? 'high' : e.Trial ? 'med' : 'accent-text'})" title="${esc(e.Note)}">${esc(e.Subscription)}</span>`).join('')}</div>`; } return `<div class="card"><div class="card-head"><h2>${mo.toLocaleDateString('en-GB', { month: 'long', year: 'numeric' })}</h2></div><div class="cal">${h}</div></div>`; };
    body = `<div class="grid g-3" style="margin-top:14px">${months.map(cal).join('')}</div>` + section('Renewals', { fmt: { DaysLeft: v => v === null ? '' : `<span class="pill p-${v < 0 ? 'high' : v <= 14 ? 'high' : v <= 30 ? 'med' : 'na'}">${esc(daysText(v))}</span>`, Status: v => statusPill(v) } });
  }
  if (tab === 'waste') body = `<div class="card" style="margin-top:14px"><div class="card-head"><h2>Monthly waste by licence</h2><span class="sub">disabled and inactive accounts</span></div>${Chart.bars(lic.filter(l => l.WastePerMonth).sort((a, b) => b.WastePerMonth - a.WastePerMonth).map(l => ({ label: l.Licence, v: l.WastePerMonth, text: '$' + num(l.WastePerMonth), colour: 'var(--high)' })), { lw: 200 })}</div><div class="card" style="margin-top:16px"><div class="card-head"><h2>Waste over time</h2></div>${Chart.line([{ name: 'Monthly waste', colour: 'var(--high)', pts: Store.metric('MonthlyWaste') }], { area: true, h: 180 })}</div>`;
  const w = Store.overview('Potential savings');
  return head('Licences & cost', `<b>${esc(w ? w.value : '')}</b> could be saved: ${esc(w ? w.detail : '')}. ${ren.filter(r => r.DaysLeft !== null && r.DaysLeft <= 30).length} subscriptions renew or expire in the next 30 days.`, refreshBtn() + exportBtn()) + `<div class="tiles">${['Paid licences used', 'Licence waste', 'Potential savings'].map(x => tileHtml(Store.overview(x), { metric: { 'Licence waste': 'LicenceWaste', 'Potential savings': 'MonthlyWaste' }[x], sparkColour: 'var(--high)' })).join('')}${(Store.page.Licences.tiles || []).filter(t => /Renewals/.test(t.title)).map(t => tileHtml(t, { go: '#/licences/renewals' })).join('')}</div>` + tabs('licences', t, tab) + body;
});
route('azure', () => {
  const az = Store.page.Azure;
  if (!az) return head('Azure & servers', 'Cost, Advisor, Arc servers, backup, policy and Key Vault, read with your Azure Reader access.') + `<div class="card" style="text-align:center;padding:48px 24px"><div style="display:inline-grid;place-items:center;width:64px;height:64px;border-radius:16px;background:var(--brand);color:#fff;margin-bottom:14px">${icon('azure', 30)}</div><h2 style="margin:0 0 6px">Connect Azure</h2><p class="muted" style="max-width:520px;margin:0 auto 18px">AEV reads Azure with the same read-only approach: month-to-date cost and forecast, Advisor, Defender for Cloud, Arc servers and ESU, backup coverage, policy compliance, Key Vault expiry and internet-exposed management ports. It needs Reader on the subscriptions you want to see.</p><div class="split" style="justify-content:center"><button class="btn primary" data-host='{"type":"connectAzure","toast":"Opens the Azure sign-in"}'>${icon('plug', 16)} Connect Azure</button><button class="btn" data-go="#/permissions">What it needs</button></div></div>`;
  return head('Azure & servers', esc(az.subtitle)) + `<div class="tiles">${(az.tiles || []).map(t => tileHtml(t)).join('')}</div>` + (az.sections || []).map(s => section(s.key)).join('');
});
route('tenant', () => head('Tenant & health', `${esc(Store.d.tenant.name)} · ${esc(Store.d.tenant.domain)} · ${Store.rows('ServiceIssues').length} open service incidents and advisories.`, refreshBtn()) + `<div class="tiles">${['Service incidents', 'Message centre', 'Directory sync'].map(x => tileHtml(Store.overview(x))).join('')}</div>` + section('ServiceIssues') + section('ServiceHealth') + section('MessageCentre', { chips: [{ label: 'Action needed', test: r => r.DaysUntilAction !== null && r.DaysUntilAction !== '' }, { label: 'Major change', test: r => r.MajorChange }] }) + section('TenantInfo') + section('Domains'));

// ---------------------------------------------------------------------------------------------
// 360 pages
// ---------------------------------------------------------------------------------------------
function caForUser(e) {
  const pols = (Store.d.caModel && Store.d.caModel.Policies) || []; const cu = e.ca; if (!cu) return [];
  return pols.filter(p => p.State !== 'disabled').map(p => {
    const inc = (p.IncUsers || []).includes('All') || (p.IncUsers || []).includes(cu.Id) || (cu.Guest && (p.IncUsers || []).includes('GuestsOrExternalUsers')) || (p.IncRoles || []).some(r => (cu.Roles || []).includes(r));
    const exc = (p.ExcUsers || []).includes(cu.Id) || (p.ExcRoles || []).some(r => (cu.Roles || []).includes(r));
    return { p, applies: inc && !exc, excluded: inc && exc };
  }).filter(x => x.applies || x.excluded);
}
route('user', upn => {
  const e = Store.users.get(String(upn).toLowerCase());
  if (!e) return head('Not found', 'That person is not in this snapshot.');
  const u = e.user || {}, g = e.guest; const name = e.name || upn;
  const ca = caForUser(e); const fs = Store.findingsFor(e.upn).concat(Store.findingsFor(name)).filter((f, i, a) => a.indexOf(f) === i);
  const badges = [u.Type === 'Guest' || g ? '<span class="pill p-med">Guest</span>' : '<span class="pill p-accent">Member</span>', u.Enabled === false ? '<span class="pill p-high">Disabled</span>' : '<span class="pill p-good">Enabled</span>', e.roles.length ? `<span class="pill p-high">${e.roles.length} admin role(s)</span>` : '', e.mfa ? (e.mfa.MfaRegistered ? (e.mfa.Passwordless ? '<span class="pill p-good">Passwordless</span>' : '<span class="pill p-good">MFA registered</span>') : '<span class="pill p-high">No MFA</span>') : '', e.risk ? `<span class="pill p-high">Risk: ${esc(e.risk.RiskLevel)}</span>` : '', u.Source && u.Source !== 'Cloud' ? `<span class="pill p-na">Synced from ${esc(u.Source)}</span>` : '', e.breakGlass ? '<span class="pill p-med">Break-glass account</span>' : ''].join('');
  const lic = String(u.LicenceNames || '').split(';').map(x => x.trim()).filter(Boolean);
  return `<div class="crumbs"><a href="#/people">People</a>${icon('chev', 12)}<span>${esc(name)}</span></div>
  <div class="ent-head">${`<div class="ent-av" style="background:${colourFor(name)}">${esc(initials(name))}</div>`}<div><h1>${esc(name)}</h1><div class="sub">${esc([u.JobTitle, u.Department, u.Office].filter(Boolean).join(' · ') || e.upn)}</div><div class="badges">${badges}</div></div>
  <div class="actions split"><button class="btn" data-host='${esc(JSON.stringify({ type: 'openPortal', kind: 'user', upn: e.upn, toast: 'Opens this user in the Entra admin centre' }))}'>${icon('ext', 15)} Open in Entra</button><button class="btn" data-go="#/tool/who-can">${icon('tools', 15)} What can they do?</button></div></div>
  <div class="ent-grid">
    <div class="card"><div class="card-head"><h2>Account</h2></div><dl class="kv"><dt>UPN</dt><dd class="mono">${esc(e.upn)}</dd><dt>Last sign-in</dt><dd>${esc(u.LastSignIn || (g && g.LastSignIn) || 'Never')} <span class="faint">(${esc(relDays(u.DaysSinceSignIn !== undefined ? u.DaysSinceSignIn : g && g.DaysSinceSignIn))})</span></dd><dt>Created</dt><dd>${esc(u.Created || (g && g.Invited) || '')}</dd><dt>Source</dt><dd>${esc(u.Source || 'Cloud')}</dd><dt>Country</dt><dd>${esc(u.Country || '')}</dd><dt>Company</dt><dd>${esc(u.Company || (g && g.Domain) || '')}</dd></dl></div>
    <div class="card"><div class="card-head"><h2>Sign-in security</h2></div><dl class="kv"><dt>MFA</dt><dd>${e.mfa ? (e.mfa.MfaRegistered ? '<span class="pill p-good">Registered</span>' : '<span class="pill p-high">Not registered</span>') : '-'}</dd><dt>Default method</dt><dd>${esc(e.mfa && e.mfa.DefaultMethod || '-')}</dd><dt>Methods</dt><dd>${esc(e.mfa && e.mfa.Methods || '-')}</dd><dt>Passwordless</dt><dd>${e.mfa ? (e.mfa.Passwordless ? 'Yes' : 'No') : '-'}</dd><dt>Self-service reset</dt><dd>${e.mfa ? (e.mfa.SsprRegistered ? 'Registered' : 'Not registered') : '-'}</dd><dt>Legacy auth</dt><dd>${e.legacy.length ? `<span class="pill p-high">${esc(e.legacy.map(l => l.Protocol).join(', '))}</span>` : 'None in 7 days'}</dd></dl></div>
    <div class="card"><div class="card-head"><h2>Licences</h2><span class="sub">${lic.length}</span></div><div class="row-list"><ul>${lic.map(l => `<li>${icon('licence', 16)}<span>${esc(l)}</span>${e.copilotInactive && /Copilot/.test(l) ? '<span class="r pill p-med">Unused 30 days</span>' : ''}</li>`).join('') || '<div class="empty">No licences</div>'}</ul></div>${e.mailbox ? `<div class="faint" style="font-size:12px;margin-top:10px">Mailbox ${e.mailbox.StorageGB} GB of ${e.mailbox.QuotaGB} GB · OneDrive ${e.onedrive ? e.onedrive.StorageGB + ' GB' : '-'}</div>` : ''}</div>
    <div class="card span2"><div class="card-head"><h2>Conditional Access</h2><span class="sub">${ca.filter(c => c.applies).length} enabled or report-only policies apply</span><a class="more" href="#/insights">What If</a></div>${ca.map(c => `<div class="ca-row"><div><b style="font-weight:600">${esc(c.p.Name)}</b><div class="faint" style="font-size:12px">${esc([(c.p.Grant || []).join(` ${c.p.Operator || 'OR'} `), c.p.Strength ? 'strength: ' + c.p.Strength : '', c.p.Session].filter(Boolean).join(' · ') || 'session controls')}</div></div><div>${c.excluded ? '<span class="pill p-med">Excluded</span>' : c.p.State === 'enabled' ? '<span class="pill p-good">Applies</span>' : '<span class="pill p-na">Report-only</span>'}</div></div>`).join('') || '<div class="empty">No Conditional Access policy applies to this account</div>'}</div>
    <div class="card"><div class="card-head"><h2>Admin roles</h2><span class="sub">${e.roles.length}</span></div><div class="row-list"><ul>${e.roles.map(r => `<li>${icon('shield', 16)}<span>${esc(r.Role)}</span><span class="r pill ${r.Assignment === 'Active' ? 'p-high' : 'p-accent'}">${esc(r.Assignment)}</span></li>`).join('') || '<div class="empty">No admin roles</div>'}</ul></div>${e.unused ? e.unused.map(x => `<div class="callout" style="margin-top:10px;padding:10px 12px;font-size:12.5px;background:var(--med-soft)">${icon('warn', 16)}<div><b>${esc(x.Signal)}</b> on ${esc(x.Role)}. ${esc(x.Recommendation)}.</div></div>`).join('') : ''}${e.pim.length ? `<div class="faint" style="font-size:12px;margin-top:10px">${e.pim.length} PIM activation(s) in 30 days, last ${esc(e.pim[0].Activated)}</div>` : ''}</div>
    <div class="card"><div class="card-head"><h2>Devices</h2><span class="sub">${e.devices.length}</span></div><div class="row-list"><ul>${e.devices.map(d => `<li data-go="#/device/${encodeURIComponent(d.Device)}" style="cursor:pointer">${icon('device', 16)}<div><div style="font-weight:500">${esc(d.Device)}</div><div class="faint" style="font-size:12px">${esc(d.Model)} · ${esc(d.Release || d.OS)}</div></div><span class="r">${statusPill(d.Compliance)}</span></li>`).join('') || '<div class="empty">No managed devices</div>'}</ul></div></div>
    <div class="card span2"><div class="card-head"><h2>Findings that mention ${esc(name.split(' ')[0])}</h2><span class="sub">${fs.length}</span></div><div class="row-list"><ul>${fs.map(f => `<li data-go="#/fix/${f.id}" style="cursor:pointer"><span class="dot" style="background:var(--${sevClass(f.severity)})"></span><span>${esc(f.finding)}</span><span class="r">${sevPill(f.severity)}</span></li>`).join('') || '<div class="empty">Nothing to fix for this account</div>'}</ul></div>${e.forwarding.length ? `<div class="callout" style="margin-top:10px;background:var(--high-soft)">${icon('mail')}<div><b>Mail forwarding</b>: ${esc(e.forwarding.map(f => f.Rule + ' to ' + f.ExternalTargets).join('; '))}</div></div>` : ''}</div>
  </div>`;
});
route('device', name => {
  const e = Store.devices.get(String(name).toLowerCase()); if (!e) return head('Not found', 'That device is not in this snapshot.');
  const d = e.device; const owner = Store.users.get(String(d.User).toLowerCase());
  const fs = Store.findingsFor(d.Device);
  return `<div class="crumbs"><a href="#/devices">Devices</a>${icon('chev', 12)}<span>${esc(d.Device)}</span></div>
  <div class="ent-head"><div class="ent-av" style="background:var(--brand)">${icon('device', 30)}</div><div><h1>${esc(d.Device)}</h1><div class="sub">${esc(d.Manufacturer)} ${esc(d.Model)} · ${esc(d.Release || d.OS)}</div><div class="badges">${statusPill(d.Compliance)}${d.Encrypted ? '<span class="pill p-good">Encrypted</span>' : '<span class="pill p-high">Not encrypted</span>'}${e.mde ? `<span class="pill p-${e.mde.Exposure === 'High' ? 'high' : 'good'}">Defender: ${esc(e.mde.Onboarding)}</span>` : '<span class="pill p-high">Not in Defender</span>'}${d.DaysSinceSync >= 30 ? '<span class="pill p-med">Stale</span>' : ''}</div></div>
  <div class="actions split"><button class="btn" data-host='${esc(JSON.stringify({ type: 'openPortal', kind: 'device', name: d.Device, toast: 'Opens this device in Intune' }))}'>${icon('ext', 15)} Open in Intune</button><button class="btn" data-go="#/tool/intune-errors">${icon('tools', 15)} Explain an Intune error</button></div></div>
  <div class="ent-grid">
    <div class="card"><div class="card-head"><h2>Hardware and OS</h2></div><dl class="kv"><dt>Serial</dt><dd class="mono">${esc(d.Serial)}</dd><dt>OS version</dt><dd class="mono">${esc(d.OsVersion)}</dd><dt>Release</dt><dd>${esc(d.Release)}</dd><dt>Ownership</dt><dd>${esc(d.Ownership)}</dd><dt>Management</dt><dd>${esc(d.Management)}</dd><dt>Enrolled</dt><dd>${esc(d.Enrolled)}</dd></dl></div>
    <div class="card"><div class="card-head"><h2>Health</h2></div><dl class="kv"><dt>Compliance</dt><dd>${statusPill(d.Compliance)}</dd><dt>Last check-in</dt><dd>${esc(d.LastSync)} <span class="faint">(${esc(relDays(d.DaysSinceSync))})</span></dd><dt>BitLocker key</dt><dd>${e.bitlocker ? '<span class="pill p-high">Not escrowed</span>' : d.Encrypted ? '<span class="pill p-good">In Entra ID</span>' : '-'}</dd><dt>Defender</dt><dd>${e.mde ? esc(e.mde.Sensor + ', exposure ' + e.mde.Exposure) : 'Not onboarded'}</dd><dt>Autopilot</dt><dd>${e.autopilot ? esc(e.autopilot.Profile || 'Registered, no profile') : 'Not registered'}</dd></dl></div>
    <div class="card"><div class="card-head"><h2>Primary user</h2></div>${owner ? `<div class="row-list"><ul><li data-go="#/user/${encodeURIComponent(owner.upn)}" style="cursor:pointer">${avatar(owner.name, 32)}<div><div style="font-weight:600">${esc(owner.name)}</div><div class="faint" style="font-size:12px">${esc(owner.upn)}</div></div><span class="r">${icon('chev', 16)}</span></li></ul></div><dl class="kv" style="margin-top:8px"><dt>MFA</dt><dd>${owner.mfa && owner.mfa.MfaRegistered ? 'Registered' : 'Not registered'}</dd><dt>Other devices</dt><dd>${owner.devices.length - 1}</dd></dl>` : '<div class="empty">No primary user</div>'}</div>
    <div class="card span3"><div class="card-head"><h2>Findings that mention this device</h2><span class="sub">${fs.length}</span></div><div class="row-list"><ul>${fs.map(f => `<li data-go="#/fix/${f.id}" style="cursor:pointer"><span class="dot" style="background:var(--${sevClass(f.severity)})"></span><span>${esc(f.finding)}</span><span class="r">${sevPill(f.severity)}</span></li>`).join('') || '<div class="empty">Nothing to fix on this device</div>'}</ul></div></div>
  </div>`;
});
route('app', name => {
  const e = Store.apps.get(String(name).toLowerCase()); if (!e) return head('Not found', 'That app is not in this snapshot.');
  const r = e.reg || {}; const fs = Store.findingsFor(e.name);
  const high = e.consents.filter(c => c.Risk === 'High');
  return `<div class="crumbs"><a href="#/apps">Apps</a>${icon('chev', 12)}<span>${esc(e.name)}</span></div>
  <div class="ent-head"><div class="ent-av" style="background:${colourFor(e.name)}">${esc(initials(e.name))}</div><div><h1>${esc(e.name)}</h1><div class="sub">${esc(r.AppId ? 'App registration · ' + r.Audience : 'Enterprise app')}</div><div class="badges">${high.length ? '<span class="pill p-high">High-risk permissions</span>' : ''}${e.dormant ? '<span class="pill p-med">Dormant</span>' : ''}${r.Owners === 0 ? '<span class="pill p-med">No owner</span>' : ''}${e.creds.some(c => c.Status !== 'OK') ? '<span class="pill p-high">Credential expiring</span>' : ''}${e.saml ? statusPill('SAML: ' + e.saml.Status) : ''}</div></div>
  <div class="actions split"><button class="btn" data-host='${esc(JSON.stringify({ type: 'openPortal', kind: 'app', appId: r.AppId, toast: 'Opens the app in Entra' }))}'>${icon('ext', 15)} Open in Entra</button><button class="btn" data-go="#/tool/permissions">${icon('tools', 15)} Explain permissions</button></div></div>
  <div class="ent-grid">
    <div class="card"><div class="card-head"><h2>Registration</h2></div><dl class="kv"><dt>App ID</dt><dd class="mono">${esc(r.AppId || '-')}</dd><dt>Audience</dt><dd>${esc(r.Audience || '-')}</dd><dt>Owners</dt><dd>${esc(r.Owners !== undefined ? r.Owners : '-')}</dd><dt>Last sign-in</dt><dd>${esc(r.LastSignIn || (e.dormant && e.dormant.LastSignIn) || '-')}</dd><dt>Created</dt><dd>${esc(r.Created || '-')}</dd></dl></div>
    <div class="card span2"><div class="card-head"><h2>Secrets and certificates</h2><span class="sub">${e.creds.length + (e.saml ? 1 : 0)}</span></div><div class="row-list"><ul>${e.creds.map(c => `<li>${icon('key', 16)}<div><div style="font-weight:500">${esc(c.Type)}${c.Description ? ' · ' + esc(c.Description) : ''}</div><div class="faint" style="font-size:12px">expires ${esc(c.Expires)}</div></div><span class="r">${statusPill(c.Status)}</span></li>`).join('')}${e.saml ? `<li>${icon('lock', 16)}<div><div style="font-weight:500">SAML signing certificate</div><div class="faint" style="font-size:12px">expires ${esc(e.saml.CertExpires)}</div></div><span class="r">${statusPill(e.saml.Status)}</span></li>` : ''}</ul>${!e.creds.length && !e.saml ? '<div class="empty">No secrets or certificates</div>' : ''}</div></div>
    <div class="card span3"><div class="card-head"><h2>Permissions</h2><span class="sub">${e.consents.length} grant(s)</span></div>${e.consents.map(c => `<div class="ca-row"><div><b style="font-weight:600">${esc(c.Api)} · ${esc(c.Permission)}</b><div class="faint mono" style="font-size:11.5px;margin-top:2px">${esc(c.Scopes)}</div></div><div class="split">${c.HighRisk ? `<span class="pill p-high">${esc(c.HighRisk)}</span>` : ''}<span class="pill p-na">${esc(c.ConsentedBy)}</span></div></div>`).join('') || '<div class="empty">No delegated or application permissions recorded</div>'}${e.dormant ? `<div class="callout" style="margin-top:12px;background:var(--med-soft)">${icon('warn')}<div><b>Dormant:</b> ${esc(e.dormant.Holds)}, last sign-in ${esc(e.dormant.LastSignIn)}. ${esc(e.dormant.Recommendation)}.</div></div>` : ''}</div>
    <div class="card span3"><div class="card-head"><h2>Findings that mention this app</h2></div><div class="row-list"><ul>${fs.map(f => `<li data-go="#/fix/${f.id}" style="cursor:pointer"><span class="dot" style="background:var(--${sevClass(f.severity)})"></span><span>${esc(f.finding)}</span><span class="r">${sevPill(f.severity)}</span></li>`).join('') || '<div class="empty">Nothing to fix for this app</div>'}</ul></div></div>
  </div>`;
});
route('group', name => {
  const e = Store.groups.get(String(name).toLowerCase()); if (!e) return head('Not found', 'That group is not in this snapshot.');
  const g = e.group; const pols = ((Store.d.caModel && Store.d.caModel.Policies) || []).filter(p => /exclude|breakglass/i.test(g.Name) ? (p.ExcGroups || []).length : false);
  return `<div class="crumbs"><a href="#/groups">Groups & Teams</a>${icon('chev', 12)}<span>${esc(g.Name)}</span></div>
  <div class="ent-head"><div class="ent-av" style="background:${colourFor(g.Name)}">${icon('groups', 30)}</div><div><h1>${esc(g.Name)}</h1><div class="sub">${esc(g.Type)}${g.Team ? ' · Team' : ''}${g.Dynamic ? ' · Dynamic' : ''}</div><div class="badges">${g.Owners === 0 ? '<span class="pill p-med">No owner</span>' : `<span class="pill p-good">${g.Owners} owner(s)</span>`}${g.Visibility ? `<span class="pill p-na">${esc(g.Visibility)}</span>` : ''}${g.Source !== 'Cloud' ? `<span class="pill p-na">Synced</span>` : ''}</div></div><div class="actions"><button class="btn" data-go="#/tool/dynamic-groups">${icon('tools', 15)} Test a dynamic rule</button></div></div>
  <div class="ent-grid"><div class="card span2"><div class="card-head"><h2>Details</h2></div><dl class="kv"><dt>Mail</dt><dd>${esc(g.Mail || '-')}</dd><dt>Created</dt><dd>${esc(g.Created)}</dd><dt>Source</dt><dd>${esc(g.Source)}</dd><dt>Membership rule</dt><dd class="mono">${esc(g.Rule || '-')}</dd></dl></div>
  <div class="card"><div class="card-head"><h2>Used by Conditional Access</h2></div>${pols.length ? pols.map(p => `<div class="ca-row"><span>${esc(p.Name)}</span><span class="pill p-med">Excluded</span></div>`).join('') : '<div class="empty">Not referenced by a policy</div>'}</div></div>`;
});

// ---------------------------------------------------------------------------------------------
// Track: Changes, Frameworks, Reports, Dashboards
// ---------------------------------------------------------------------------------------------
route('changes', arg => {
  const hist = Store.d.history || []; const i = arg !== '' && arg !== undefined && !isNaN(+arg) ? Math.max(0, Math.min(hist.length - 1, +arg)) : hist.length - 1;
  const snap = hist[i] || { Metrics: {} }, M = snap.Metrics || {}, L = (hist[hist.length - 1] || {}).Metrics || {};
  window.afterRender = main => { const s = $('#snapSlider', main); if (s) s.oninput = () => go('#/changes/' + s.value); };
  const comp = [['Health score', 'HealthScore', ''], ['Secure Score', 'SecureScorePct', '%'], ['MFA registered', 'MfaPct', '%'], ['Device compliance', 'DeviceCompliancePct', '%'], ['Windows 11', 'Win11Pct', '%'], ['Global Admins', 'GlobalAdmins', ''], ['Monthly waste', 'MonthlyWaste', '$'], ['High findings', 'HighFindings', '']];
  return head('Changes', `What changed since the last refresh, and how the estate has moved over <b>${hist.length} snapshots</b>. Drag the slider to see the estate on any earlier date.`, refreshBtn()) + `
  <div class="card"><div class="card-head"><h2>Time slider</h2><span class="sub">${esc(new Date(snap.Date).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' }))}${i === hist.length - 1 ? ' (latest)' : ''}</span></div>
  <input type="range" class="slider" id="snapSlider" min="0" max="${hist.length - 1}" value="${i}">
  <div class="grid g-4" style="margin-top:14px">${comp.map(([l, k, u]) => { const v = M[k], now = L[k]; const d = (now !== undefined && v !== undefined) ? Math.round((now - v) * 10) / 10 : null; const good = k === 'GlobalAdmins' || k === 'MonthlyWaste' || k === 'HighFindings' ? d < 0 : d > 0; return `<div class="tile"><div class="t">${l}</div><div class="v">${u === '$' ? '$' + num(v) : esc(v)}${u === '%' ? '%' : ''}</div><div class="s">${i === hist.length - 1 ? 'latest snapshot' : d ? `<span class="delta ${good ? 'up' : 'down'}">${d > 0 ? '+' : ''}${u === '$' ? '$' : ''}${num(d)}</span> by today` : 'no change since'}</div></div>`; }).join('')}</div></div>
  <div class="grid g-2" style="margin-top:16px"><div class="card"><div class="card-head"><h2>Security posture</h2></div>${Chart.line([{ name: 'Secure Score %', colour: 'var(--accent)', pts: Store.metric('SecureScorePct') }, { name: 'MFA %', colour: 'var(--teal)', pts: Store.metric('MfaPct') }, { name: 'Device compliance %', colour: '#7A4FD6', pts: Store.metric('DeviceCompliancePct') }], { h: 210, mark: i, label: 'Posture trend' })}</div>
  <div class="card"><div class="card-head"><h2>Findings</h2></div>${Chart.line([{ name: 'High', colour: 'var(--high)', pts: Store.metric('HighFindings') }, { name: 'Medium', colour: 'var(--med)', pts: Store.metric('MediumFindings') }], { h: 210, mark: i, label: 'Findings trend' })}</div></div>
  ${section('Changes', { chips: [{ label: 'Worse', test: r => r.Impact === 'Worse' }, { label: 'Review', test: r => r.Impact === 'Review' }, { label: 'Better', test: r => r.Impact === 'Better' }], fmt: { Impact: v => statusPill(v === 'Better' ? 'Good' : v === 'Worse' ? 'Fail' : v) } })}`;
});
route('frameworks', tab => {
  tab = tab || 'overview';
  const sum = Store.rows('Frameworks');
  const key = { 'CIS Microsoft 365 Foundations': 'cis', 'Cyber Essentials': 'ce', 'CISA SCuBA': 'scuba', 'Microsoft Zero Trust': 'zt' };
  const cards = sum.map(f => `<div class="card fw-card" data-go="#/frameworks/${key[f.Framework]}">${Chart.ring(f.Score, scoreColour(f.Score))}<div><h3>${esc(f.Framework)}</h3><div class="s">${f.Pass} pass · ${f.Fail} fail · ${f.Review} review</div>${Chart.stack([{ v: f.Pass, c: 'var(--good)' }, { v: f.Review, c: 'var(--med)' }, { v: f.Fail, c: 'var(--high)' }])}</div></div>`).join('');
  const t = [{ id: 'overview', label: 'Overview' }, { id: 'ce', label: 'Cyber Essentials' }, { id: 'scuba', label: 'CISA SCuBA' }, { id: 'cis', label: 'CIS' }, { id: 'zt', label: 'Zero Trust' }];
  let body = '';
  if (tab === 'overview') {
    const ce = Store.rows('CyberEssentials'); const areas = [...new Set(ce.map(c => c.Area))];
    body = `<div class="card" style="margin-top:14px"><div class="card-head"><h2>Cyber Essentials by control area</h2><span class="sub">evidence for your self-assessment</span><button class="btn sm more" data-host='{"type":"export","kind":"EvidencePack","framework":"CyberEssentials","toast":"Writes the Cyber Essentials evidence pack (PDF and Excel)"}'>${icon('export', 14)} Evidence pack</button></div>${areas.map(a => { const rs = ce.filter(c => c.Area === a); const p = rs.filter(r => r.Result === 'Pass').length; return `<div style="display:grid;grid-template-columns:220px 1fr 90px;gap:14px;align-items:center;padding:10px 0;border-bottom:1px solid var(--divider)"><b style="font-weight:600;font-size:13px">${esc(a)}</b>${Chart.stack(rs.map(r => ({ v: 1, c: r.Result === 'Pass' ? 'var(--good)' : r.Result === 'Fail' ? 'var(--high)' : r.Result === 'Review' ? 'var(--med)' : 'var(--na)' })))}<span class="faint" style="text-align:right;font-size:12.5px">${p} of ${rs.length} pass</span></div>`; }).join('')}</div>` + `<div class="card" style="margin-top:16px"><div class="card-head"><h2>Zero Trust pillars</h2></div>${Chart.bars(Store.rows('ZeroTrust').map(z => ({ label: z.Pillar, v: z.Score, text: z.Score + '/100', colour: scoreColour(z.Score) })), { lw: 160 })}</div>`;
  }
  const resFmt = { Result: v => statusPill(v) };
  if (tab === 'ce') body = `<div class="split" style="margin:14px 0 0"><button class="btn primary" data-host='{"type":"export","kind":"EvidencePack","framework":"CyberEssentials","toast":"Writes the Cyber Essentials evidence pack"}'>${icon('export', 16)} Export evidence pack</button></div>` + section('CyberEssentials', { fmt: resFmt, chips: [{ label: 'Fail', test: r => r.Result === 'Fail' }, { label: 'Pass', test: r => r.Result === 'Pass' }] });
  if (tab === 'scuba') body = section('Scuba', { fmt: resFmt, chips: [{ label: 'Fail', test: r => r.Result === 'Fail' }, { label: 'Pass', test: r => r.Result === 'Pass' }] });
  if (tab === 'cis') body = section('Cis', { fmt: resFmt, chips: [{ label: 'Fail', test: r => r.Result === 'Fail' }, { label: 'Level 1', test: r => /1/.test(r.Level) }] });
  if (tab === 'zt') body = section('ZeroTrust');
  return head('Frameworks', `AEV's checks mapped to <b>CIS</b>, <b>Cyber Essentials</b>, <b>CISA SCuBA</b> and <b>Microsoft Zero Trust</b>. Read-only evidence for audits and self-assessments, not a certificate.`, exportBtn()) + `<div class="grid g-4">${cards}</div>` + tabs('frameworks', t, tab) + body;
});
route('reports', () => {
  const r = [['report', 'HTML report', 'Every page as one web page you can share.', 'Html'], ['pdf', 'PDF report', 'The same report as a PDF, made with Microsoft Edge.', 'Pdf'], ['table', 'Excel workbook', 'Every table as its own sheet.', 'Xlsx'], ['json', 'JSON (aev-export v2)', 'Stable, versioned data for pipelines and IaC tooling.', 'Json'], ['md', 'Markdown', 'Every table in one document for wikis and client reports.', 'Md'], ['board', 'Board one-pager', 'One A4 page with red, amber and green per area.', 'Board'], ['shield', 'Cyber Essentials evidence pack', 'Each control area with pass, fail and evidence.', 'EvidencePack'], ['key', 'Expiring credentials', 'Secrets, certificates, SAML and Apple tokens.', 'Credentials']];
  return head('Reports', 'Export the estate, schedule it, or hand a client a branded pack. Everything is written on this PC.') + `<div class="grid g-4">${r.map(x => `<div class="card report-card"><div class="ri">${icon(x[0], 22)}</div><div><h3>${esc(x[1])}</h3><p>${esc(x[2])}</p><button class="btn sm" data-host='${esc(JSON.stringify({ type: 'export', kind: x[3], toast: 'Saves the ' + x[1] }))}'>${icon('export', 14)} Export</button></div></div>`).join('')}</div>
  <div class="grid g-2" style="margin-top:16px"><div class="card"><div class="card-head"><h2>Scheduled reports</h2><span class="sub">run headless with app-only sign-in</span></div><div class="row-list"><ul><li>${icon('clock', 16)}<div><div style="font-weight:500">Weekly estate report</div><div class="faint" style="font-size:12px">Mondays 07:00 · HTML and PDF · emailed to it-team@</div></div><span class="r pill p-good">On</span></li><li>${icon('clock', 16)}<div><div style="font-weight:500">Expiring credentials</div><div class="faint" style="font-size:12px">Daily 06:30 · alerts only</div></div><span class="r pill p-good">On</span></li></ul></div><button class="btn" style="margin-top:10px" data-host='{"type":"scheduleWizard","toast":"Opens the schedule wizard"}'>${icon('calendar', 15)} New schedule</button></div>
  <div class="card"><div class="card-head"><h2>Branding</h2><span class="sub">for MSPs and consultants</span></div><dl class="kv"><dt>Company</dt><dd>Your company name</dd><dt>Logo</dt><dd>PNG or SVG, shown on every cover page</dd><dt>Colour</dt><dd><span class="dot" style="background:var(--accent)"></span> Accent used for headings</dd></dl><pre class="code">.\\AEV.ps1 -Report -Format Json,Md,Pdf -OutputPath D:\\Reports</pre></div></div>`;
});
route('dashboards', () => {
  const sc = Store.overview('Secure Score'), mfa = Store.overview('MFA registered'), dc = Store.overview('Device compliance');
  return head('Dashboards', 'One-screen views for the team or a wall screen. TV mode cycles through them every 30 seconds.', `<button class="btn primary" data-host='{"type":"tvMode","toast":"Opens TV mode full screen"}'>${icon('tv', 16)} Start TV mode</button>`) + `
  <div class="grid g-3">${[['Executive', 'Health, money, top risks'], ['Security', 'Secure Score, alerts, risky users'], ['Identity', 'MFA, admins, Conditional Access'], ['Endpoints', 'Compliance, patching, Defender'], ['Cost', 'Licences, waste, renewals'], ['Infrastructure', 'Azure, Arc and backup']].map((x, i) => `<div class="card" style="cursor:pointer"><div class="card-head"><h2>${x[0]}</h2><span class="sub">${x[1]}</span></div>${i === 0 ? `<div class="money"><div class="m"><b>${Store.d.health.score}</b><span>health</span></div><div class="m"><b>${esc(sc.value)}</b><span>Secure Score</span></div><div class="m"><b>${Store.d.health.high}</b><span>high issues</span></div></div>` : i === 1 ? Chart.line([{ name: 'Secure Score', colour: 'var(--accent)', pts: Store.metric('SecureScorePct') }], { h: 90, w: 360 }) : i === 2 ? `<div class="money"><div class="m"><b>${esc(mfa.value)}</b><span>MFA</span></div><div class="m"><b>${esc(Store.overview('Global Admins').value)}</b><span>Global Admins</span></div><div class="m"><b>${esc(Store.overview('Conditional Access').value)}</b><span>CA on</span></div></div>` : i === 3 ? Chart.line([{ name: 'Compliance', colour: 'var(--teal)', pts: Store.metric('DeviceCompliancePct') }], { h: 90, w: 360 }) : i === 4 ? Chart.line([{ name: 'Waste', colour: 'var(--high)', pts: Store.metric('MonthlyWaste') }], { h: 90, w: 360 }) : '<div class="empty" style="padding:14px">Connect Azure to fill this board</div>'}</div>`).join('')}</div>
  <div class="card" style="margin-top:16px"><div class="card-head"><h2>Sign-ins by hour</h2><span class="sub">last 7 days, local time</span></div>${heatmap()}</div>`;
});
function heatmap() {
  const rows = Store.rows('SignInHeatmap'); const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']; const mx = Math.max(1, ...rows.flatMap(r => days.map(d => +r[d] || 0)));
  return `<div style="overflow:auto"><table class="heat" style="border-collapse:collapse"><tr><td></td>${rows.map(r => `<td style="font-size:10px;color:var(--text-3);text-align:center;border:0!important">${r.Hour % 3 === 0 ? r.Hour : ''}</td>`).join('')}</tr>${days.map(d => `<tr><td style="font-size:11px;color:var(--text-3);padding-right:8px!important;border:0!important">${d}</td>${rows.map(r => `<td title="${d} ${r.Hour}:00 · ${r[d]} sign-ins" style="background:rgba(10,91,211,${(0.06 + 0.94 * (r[d] || 0) / mx).toFixed(2)})"></td>`).join('')}</tr>`).join('')}</table></div>`;
}

// ---------------------------------------------------------------------------------------------
// Portfolio and Permissions
// ---------------------------------------------------------------------------------------------
route('portfolio', () => {
  const me = Store.d; const demo = [{ n: me.tenant.name, s: me.health.score, h: me.health.high, u: me.overview[1].value, ss: Store.overview('Secure Score').value, m: Store.overview('MFA registered').value }, { n: 'Northwind Legal', s: 74, h: 3, u: '212', ss: '68.1%', m: '98.2%' }, { n: 'Fabrikam Logistics', s: 58, h: 6, u: '1,140', ss: '55.4%', m: '91.7%' }, { n: 'Tailspin Clinics', s: 81, h: 1, u: '96', ss: '74.9%', m: '100%' }, { n: 'Contoso Retail', s: 46, h: 9, u: '2,388', ss: '49.0%', m: '84.3%' }];
  return head('Portfolio', 'Every tenant you manage on one screen, with baseline drift between them. Tenants are saved on this PC only.', `<button class="btn primary" data-host='{"type":"addTenant","toast":"Signs in to another tenant"}'>${icon('plug', 16)} Add a tenant</button>`) + `<div class="card flush"><table class="t"><thead><tr><th>Tenant</th><th>Health</th><th>High issues</th><th>Users</th><th>Secure Score</th><th>MFA</th><th>Drift from baseline</th></tr></thead><tbody>${demo.map((t, i) => `<tr><td><span class="split">${avatar(t.n, 26)}<b style="font-weight:600">${esc(t.n)}</b>${i === 0 ? '<span class="pill p-accent">current</span>' : ''}</span></td><td><span class="split"><div class="bar" style="width:90px"><i style="width:${t.s}%;background:${scoreColour(t.s)}"></i></div>${t.s}</span></td><td>${t.h ? `<span class="pill p-high">${t.h}</span>` : '0'}</td><td>${esc(t.u)}</td><td>${esc(t.ss)}</td><td>${esc(t.m)}</td><td>${[2, 4, 7, 1, 11][i]} settings</td></tr>`).join('')}</tbody></table></div><p class="desc" style="margin-top:12px">${Store.d.demo ? 'The other tenants here are sample data for the demo.' : ''}</p>`;
});
route('permissions', () => {
  const perms = [['User.Read.All', 'People, guests, sign-in activity', true], ['Directory.Read.All', 'Tenant, domains, roles, subscriptions', true], ['AuditLog.Read.All', 'Last sign-in, guest invitations, PIM history', true], ['Policy.Read.All', 'Conditional Access, authentication methods, consent settings', true], ['Reports.Read.All', 'Usage, MFA registration, Copilot adoption', true], ['DeviceManagementManagedDevices.Read.All', 'Intune devices and compliance', true], ['DeviceManagementServiceConfig.Read.All', 'Apple push certificate, ABM tokens, Autopilot', true], ['DeviceManagementApps.Read.All', 'App installs, VPP tokens', true], ['Application.Read.All', 'App registrations, secrets, SAML, consents', true], ['SecurityAlert.Read.All', 'Defender XDR alerts', true], ['Sites.Read.All', 'New in 2.0: oversharing scan and Copilot readiness', !!Store.has('SharingLinks')], ['SharePointTenantSettings.Read.All', 'Sharing settings', true], ['ThreatHunting.Read.All', 'Defender for Endpoint coverage', true], ['MailboxSettings.Read (app-only)', 'External forwarding rules', Store.has('Forwarding')]];
  return head('Permissions', 'Every permission AEV uses, whether it is consented, and exactly what is hidden without it. A reduced, read-only setup is supported.', `<button class="btn" data-host='{"type":"setupScript","toast":"Opens the app registration script"}'>${icon('code', 16)} Create my own app registration</button>`) + `<div class="grid g-2"><div class="card"><div class="card-head"><h2>Microsoft Graph</h2><span class="sub">read-only, delegated</span></div>${perms.map(p => `<div class="perm"><b>${esc(p[0])}</b><span>${p[2] ? '<span class="pill p-good">Consented</span>' : '<span class="pill p-med">Not consented</span>'}</span><span class="what">${esc(p[1])}</span></div>`).join('')}</div>
  <div><div class="card"><div class="card-head"><h2>Consent profile</h2></div><div class="row-list"><ul><li>${icon('shield', 16)}<div><div style="font-weight:600">Full (recommended)</div><div class="faint" style="font-size:12px">All read-only permissions. Global Reader covers almost everything.</div></div><span class="r pill p-good">In use</span></li><li>${icon('lock', 16)}<div><div style="font-weight:600">Minimum</div><div class="faint" style="font-size:12px">Users, groups, devices and licences only. Security pages show what is missing.</div></div></li></ul></div></div>
  <div class="card" style="margin-top:16px"><div class="card-head"><h2>Data gaps</h2></div>${Store.rows('DataGaps').length ? Table.html(Store.rows('DataGaps'), { tools: false }) : '<div class="empty">No data gaps: AEV could read everything it needed.</div>'}</div>
  <div class="callout" style="margin-top:16px">${icon('lock')}<div><b>Nothing leaves this PC.</b> AEV signs in as you and talks only to Microsoft. There is no AEV server, no telemetry and no analytics, and the Toolbox runs offline.</div></div></div></div>`;
});
