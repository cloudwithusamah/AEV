/* AEV 2.0: what changed in the settings that matter, sign-in errors explained, access settings and Exchange. */
'use strict';

function whoName(upn) { if (!upn) return ''; const u = Store.users.get(String(upn).toLowerCase()); return u && u.name ? u.name : String(upn).split('@')[0]; }
function timeAgo(iso) { const s = (Date.now() - new Date(iso)) / 1000; if (isNaN(s)) return ''; if (s < 3600) return Math.max(1, Math.round(s / 60)) + 'm ago'; if (s < 86400) return Math.round(s / 3600) + 'h ago'; return Math.round(s / 86400) + 'd ago'; }

const CfgView = { risk: null, area: null, open: null };
const AREA_ICON = { 'Conditional Access': 'shield', 'Named location': 'globe', 'Auth strength': 'key', 'Auth methods': 'key', 'Tenant settings': 'tenant', 'Cross-tenant': 'link', Compliance: 'device', 'Device config': 'settings' };
route('config', arg => {
  if (arg) CfgView.open = arg;
  const all = Store.rows('ConfigChanges');
  const rows = all.filter(c => (!CfgView.risk || c.Risk === CfgView.risk) && (!CfgView.area || c.Area === CfgView.area));
  const weak = all.filter(c => c.Risk === 'Weakens').length, strong = all.filter(c => c.Risk === 'Strengthens').length;
  const who = {}; all.forEach(c => { if (c.Who && !/^Not in/.test(c.Who)) who[c.Who] = (who[c.Who] || 0) + 1; });
  const top = Object.entries(who).sort((a, b) => b[1] - a[1])[0];
  const kpis = kpiStrip([{ label: 'Changes', value: num(all.length), detail: 'since saved history began', state: 'info' }, { label: 'Weakened security', value: num(weak), detail: 'review these first', state: weak ? 'bad' : 'good' }, { label: 'Strengthened', value: num(strong), detail: 'tightened a control', state: 'good' }, { label: 'Most changes by', value: top ? whoName(top[0]) : '-', detail: top ? plural(top[1], 'change') : 'nobody', state: 'info' }]);
  const days = {}; rows.forEach(c => { const k = new Date(c.When).toDateString(); (days[k] = days[k] || []).push(c); });
  const chip = (k, v, label) => `<button class="chip ${CfgView[k] === v ? 'on' : ''}" data-cf="${k}" data-v="${esc(v || '')}">${esc(label)}</button>`;
  const areas = [...new Set(all.map(c => c.Area))];
  window.afterRender = main => {
    $$('[data-cf]', main).forEach(b => b.onclick = () => { const k = b.dataset.cf; CfgView[k] = CfgView[k] === b.dataset.v || !b.dataset.v ? null : b.dataset.v; render(true); });
    $$('.cf-item .cf-h', main).forEach(h => h.onclick = () => { const it = h.parentElement; it.classList.toggle('open'); CfgView.open = it.classList.contains('open') ? it.dataset.name : null; });
    const o = $('.cf-item.open', main); if (o && arg) o.scrollIntoView({ block: 'center' });
  };
  const item = c => {
    const rk = c.Risk === 'Weakens' ? 't-red' : c.Risk === 'Strengthens' ? 't-green' : c.Risk === 'Review' ? 't-amber' : 't-grey';
    const diff = (c.Diff || []).filter(d => !/^displayName$/.test(d.Path));
    return `<article class="cf-item ${CfgView.open === c.Name ? 'open' : ''}" data-name="${esc(c.Name)}"><div class="cf-h" role="button" tabindex="0"><span class="cf-ico">${icon(AREA_ICON[c.Area] || 'settings', 16)}</span><div style="min-width:0"><div class="t1">${esc(c.Name)} <span class="tag ${c.Change === 'Added' ? 't-accent' : c.Change === 'Removed' ? 't-slate' : 't-grey'}">${esc(c.Change)}</span></div><div class="t2">${esc(c.Summary)}</div></div><span class="tag ${rk}">${esc(c.Risk)}</span><span class="who">${/^Not in/.test(c.Who) ? '<span class="faint">unknown</span>' : avatar(whoName(c.Who), 22) + esc(whoName(c.Who))}</span><span class="when">${esc(new Date(c.When).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }))}</span></div>
      <div class="cf-b"><table class="diff"><thead><tr><th>Setting</th><th>Before</th><th>After</th></tr></thead><tbody>${diff.slice(0, 40).map(d => `<tr><td><code>${esc(d.Path)}</code></td><td class="was">${esc(d.Before || '(not set)')}</td><td class="now">${esc(d.After || '(not set)')}</td></tr>`).join('')}</tbody></table>
      <div class="cf-foot">${esc(c.Area)}, ${/^Not in/.test(c.Who) ? 'Not found in the audit log for this window' : `Changed by ${esc(c.Who)}`}${c.Area === 'Conditional Access' ? `, <a href="#/access/whatif">Test it in What if</a>` : ''}</div></div></article>`;
  };
  return head('Setting changes', 'Every change to Conditional Access, named locations, authentication, tenant settings, compliance and device configuration, with who made it. AEV saves a copy of these policies at each refresh and compares.', refreshBtn()) + histTabs('config') +
    `<div class="mt">${kpis}</div><div class="chips mt">${chip('risk', null, 'Everything')}${chip('risk', 'Weakens', 'Weakened')}${chip('risk', 'Strengthens', 'Strengthened')}${chip('risk', 'Review', 'Needs a look')}<span class="sep"></span>${areas.map(a => chip('area', a, a)).join('')}</div>` +
    (Object.keys(days).length ? Object.entries(days).map(([d, cs]) => `<div class="cf-day"><h3>${esc(new Date(d).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' }))}</h3>${cs.map(item).join('')}</div>`).join('') : `<div class="empty mt">${all.length ? 'No changes match these filters' : 'No changes yet. AEV compares against the copy it saves at each refresh, so changes show from the second refresh on.'}</div>`) +
    `<div class="mt">${section('ConfigAudit', { title: 'Policy audit log', fmt: { By: v => esc(whoName(v)) } })}</div>`;
});

// ---------------------------------------------------------------------------------------------
// Sign-in errors explained (People tab) and the sign-in panel on a person's page
// ---------------------------------------------------------------------------------------------
function codeTag(c) { return c ? `<span class="tag t-red mono">${esc(c)}</span>` : '<span class="tag t-green">OK</span>'; }
function signInErrorsView() {
  const errs = Store.rows('SignInErrors'); const log = Store.rows('SignInLog');
  const fails = log.filter(r => r.Result === 'Failed'); const users = new Set(fails.map(r => r.UPN));
  const top = errs[0];
  return `<div class="mt">${kpiStrip([{ label: 'Failed sign-ins', value: num(errs.reduce((a, e) => a + e.Count, 0)), detail: 'last 7 days', state: 'warn' }, { label: 'People affected', value: num(users.size), detail: 'at least one failure', state: 'info' }, { label: 'Different errors', value: num(errs.length), detail: 'error codes seen', state: 'info' }, { label: 'Most common', value: top ? top.Code : '-', detail: top ? top.Meaning : '', state: 'info' }])}</div>
    <div class="cols c-wide mt"><section class="panel"><div class="ph"><h2>What went wrong, and what to do</h2><span class="sub">Grouped by error code</span></div><div class="pb"><ul class="err-list">${errs.slice(0, 9).map(e => `<li><div class="err-code">${codeTag(e.Code)}<b>${num(e.Count)}</b></div><div><div class="t1">${esc(e.Meaning)}</div><div class="t2">${esc(e.WhatToDo)}</div></div><span class="faint">${plural(e.Users, 'person', 'people')}</span></li>`).join('')}</ul></div></section>
    <section class="panel"><div class="ph"><h2>By error</h2></div><div class="pb">${Chart.hbars(errs.slice(0, 10).map(e => ({ label: e.Code + '  ' + e.Meaning, segs: [{ v: e.Count, c: 'var(--s-bad)' }], value: num(e.Count) })), { lw: 250 })}</div></section></div>` +
    `<div class="mt">${section('SignInLog', { title: 'Failed sign-ins', rows: fails, link: r => '#/user/' + encodeURIComponent(r.UPN), cols: ['When', 'User', 'App', 'Client', 'Country', 'Code', 'Meaning'], fmt: { Code: v => codeTag(v) }, chips: [{ label: 'Blocked by policy', test: r => /^53/.test(r.Code) }, { label: 'MFA', test: r => /^(50074|50076|500121|50079)$/.test(r.Code) }, { label: 'Password', test: r => /^(50126|50053|50055)$/.test(r.Code) }] })}</div>`;
}
function userSignIns(upn) {
  const rows = Store.rows('SignInLog').filter(r => String(r.UPN).toLowerCase() === String(upn).toLowerCase()).slice(0, 8);
  if (!rows.length) return '';
  return `<section class="panel mt"><div class="ph"><h2>Recent sign-ins</h2><span class="sub">Errors explained</span><a class="more" href="#/people/signins">All sign-in errors</a></div><div class="pb"><ul class="rows si-rows">${rows.map(r => `<li><span class="ico ${r.Result === 'Failed' ? 'bad' : 'ok'}">${icon(r.Result === 'Failed' ? 'warn' : 'check', 15)}</span><div style="min-width:0"><div class="t1">${esc(r.App)} <span class="faint">· ${esc(r.Client)}, ${esc(r.Country)}</span></div><div class="t2">${r.Result === 'Failed' ? `${codeTag(r.Code)} ${esc(r.Meaning)}` : 'Signed in'}</div></div><span class="when">${esc(timeAgo(r.When))}</span></li>`).join('')}</ul></div></section>`;
}
function accessSettingsView() {
  return `<div class="cols c2 mt"><div>${section('NamedLocations', { fmt: { Trusted: v => v === true ? '<span class="tag t-amber">Trusted</span>' : v === false ? 'No' : '' } })}</div><div>${section('CrossTenant')}</div></div>` +
    `<div class="cols c2 mt"><div>${section('AuthStrengths', { cols: ['Name', 'Type', 'Methods', 'Allows'] })}</div><div>${section('AccessReviews')}</div></div>`;
}

// ---------------------------------------------------------------------------------------------
// Exchange Online (Data & sharing tab). Optional: needs the ExchangeOnlineManagement module.
// ---------------------------------------------------------------------------------------------
function exchangeView() {
  if (!Store.has('ExoSummary')) return `<section class="panel mt connect-card"><div class="pb"><div class="cc-ico">${icon('mail', 26)}</div><div><h2>Connect Exchange Online</h2><p>Mail flow rules, connectors, forwarding, mailbox delegations, DKIM and the preset security policies. AEV signs in with Exchange Online PowerShell as you, reads, and keeps nothing off this PC.</p><button class="btn primary" data-host='{"type":"connectExchange","toast":"In the app this signs in to Exchange Online"}'>${icon('plug', 15)} Connect Exchange Online</button></div></div></section>`;
  const sum = Object.fromEntries(Store.rows('ExoSummary').map(r => [r.Setting, r.Value]));
  const fw = Store.rows('ExoForwarding'), rules = Store.rows('ExoTransportRules');
  return `<div class="mt">${kpiStrip([{ label: 'Mailboxes', value: sum['User mailboxes'] || '-', detail: `${sum['Shared mailboxes'] || 0} shared`, state: 'info' }, { label: 'External forwarding', value: num(fw.filter(f => f.External).length), detail: 'mailboxes sending mail out', state: fw.some(f => f.External) ? 'bad' : 'good' }, { label: 'Auto-forwarding', value: sum['Automatic forwarding to outside'] || '-', detail: 'outbound spam policy', state: /Allowed/.test(sum['Automatic forwarding to outside']) ? 'warn' : 'good' }, { label: 'Rules bypassing spam', value: num(rules.filter(r => r.Bypass).length), detail: 'set SCL to -1', state: rules.some(r => r.Bypass) ? 'warn' : 'good' }, { label: 'Preset policies', value: sum['Preset security policies'] || '-', detail: 'Standard or Strict', state: sum['Preset security policies'] === 'On' ? 'good' : 'warn' }])}</div>` +
    `<div class="mt">${section('ExoForwarding', { cols: ['Mailbox', 'ForwardsTo', 'External', 'KeepsCopy'], labels: { ForwardsTo: 'Forwards to', KeepsCopy: 'Keeps a copy' }, fmt: { External: v => v ? '<span class="tag t-red">Outside</span>' : '<span class="tag t-grey">Internal</span>' } })}</div>` +
    `<div class="cols c2 mt"><div>${section('ExoTransportRules', { fmt: { Bypass: v => v ? '<span class="tag t-amber">Bypasses spam</span>' : '' } })}</div><div>${section('ExoDelegations', { link: r => '#/user/' + encodeURIComponent(r.Delegate) })}</div></div>` +
    `<div class="cols c2 mt"><div>${section('ExoConnectors')}</div><div>${section('ExoDkim', { fmt: { Enabled: v => v ? '<span class="tag t-green">On</span>' : '<span class="tag t-red">Off</span>' } })}</div></div>`;
}
