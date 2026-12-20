/* AEV 2.0 pages, part 2: Insights. Attack paths, Conditional Access What If and gaps, sign-ins and Secure Score. */
'use strict';

// ---------------------------------------------------------------------------------------------
// Conditional Access evaluation, a straight port of the classic Invoke-CaWhatIf, so both agree
// ---------------------------------------------------------------------------------------------
const CA_CLIENTS = { 'Browser': 'browser', 'Mobile apps and desktop clients': 'mobileAppsAndDesktopClients', 'Exchange ActiveSync': 'exchangeActiveSync', 'Other (IMAP, POP, SMTP...)': 'other' };
const CA_WORDS = { mfa: 'MFA', compliantDevice: 'a compliant device', domainJoinedDevice: 'a hybrid-joined device', approvedApplication: 'an approved app', compliantApplication: 'an app protection policy', passwordChange: 'a password change', block: 'Block access' };
function caEval(user, app, platform, client) {
  const M = Store.d.caModel || { Policies: [] }; const rows = []; const grants = []; let blocked = false, depends = false;
  const cl = CA_CLIENTS[client]; const plat = String(platform).toLowerCase();
  const has = (arr, v) => (arr || []).includes(v); const any = (a, b) => (a || []).some(x => (b || []).includes(x));
  for (const p of M.Policies || []) {
    if (p.State === 'disabled') continue;
    const inc = has(p.IncUsers, 'All') || has(p.IncUsers, user.Id) || (user.Guest && has(p.IncUsers, 'GuestsOrExternalUsers')) || any(p.IncGroups, user.Groups) || any(p.IncRoles, user.Roles);
    const exc = has(p.ExcUsers, user.Id) || (user.Guest && has(p.ExcUsers, 'GuestsOrExternalUsers')) || any(p.ExcGroups, user.Groups) || any(p.ExcRoles, user.Roles);
    const appOk = has(p.Apps, 'All') || (app === 'Office 365' && has(p.Apps, 'Office365')) || (app === 'Microsoft Admin Portals' && has(p.Apps, 'MicrosoftAdminPortals'));
    let platOk = !(p.Platforms || []).length || has(p.Platforms, 'all') || has(p.Platforms, plat); if (has(p.ExcPlatforms, plat)) platOk = false;
    const clientOk = !(p.ClientApps || []).length || has(p.ClientApps, 'all') || has(p.ClientApps, cl);
    let applies = 'Yes', why = 'All conditions match';
    if (!inc) { applies = 'No'; why = 'User not included'; }
    else if (exc) { applies = 'No'; why = 'User excluded'; }
    else if (!appOk) { applies = 'No'; why = 'App not in scope'; }
    else if (!platOk) { applies = 'No'; why = 'Platform not in scope'; }
    else if (!clientOk) { applies = 'No'; why = 'Client app not in scope'; }
    else if ((p.Locations || []).length && !has(p.Locations, 'All')) { applies = 'Depends'; why = 'Depends on sign-in location'; depends = true; }
    const grantTxt = (p.Grant || []).map(g => CA_WORDS[g] || g).concat(p.Strength ? ['strength: ' + p.Strength] : []).join(` ${String(p.Operator || 'OR').toLowerCase()} `);
    if (applies === 'Yes' && p.State === 'enabled') { if (has(p.Grant, 'block')) blocked = true; else { (p.Grant || []).forEach(g => g && grants.push(CA_WORDS[g] || g)); if (p.Strength) grants.push(`the ${p.Strength} authentication strength`); } }
    rows.push({ Policy: p.Name, State: p.State === 'enabled' ? 'On' : p.State === 'enabledForReportingButNotEnforced' ? 'Report-only' : p.State, Applies: applies, Reason: why, Requires: grantTxt, _o: applies === 'Yes' ? 0 : applies === 'Depends' ? 1 : 2 });
  }
  rows.sort((a, b) => a._o - b._o || a.Policy.localeCompare(b.Policy));
  const uniq = [...new Set(grants)];
  let summary = blocked ? 'Blocked. At least one policy that is on blocks this sign-in.' : uniq.length ? `Allowed once the user has ${uniq.join(', ')}.` : 'Allowed with no Conditional Access requirement at all. If this sign-in should be protected, that is a gap.';
  if (depends) summary += ' Some policies depend on where the sign-in comes from, which AEV cannot know in advance.';
  return { summary, blocked, gap: !blocked && !uniq.length, rows: rows.map(r => { delete r._o; return r; }) };
}
function caUser(upn) { return ((Store.d.caModel && Store.d.caModel.Users) || []).find(u => String(u.Upn).toLowerCase() === String(upn).toLowerCase()); }

// ---------------------------------------------------------------------------------------------
// Attack paths: chains built from what was collected, each ending in what an attacker would get
// ---------------------------------------------------------------------------------------------
function attackPaths() {
  const paths = [];
  const roles = Store.rows('PrivilegedRoles');
  const ga = new Set(roles.filter(r => /Global Administrator/.test(r.Role)).map(r => String(r.UpnOrAppId).toLowerCase()));
  const roleOf = upn => { const r = roles.filter(x => String(x.UpnOrAppId).toLowerCase() === String(upn).toLowerCase()); return r.length ? r.map(x => x.Role.replace(' Administrator', ' Admin')).slice(0, 2).join(', ') : ''; };
  const fixFor = rx => { const f = Store.findings.find(x => rx.test(x.finding)); return f ? f.id : null; };

  for (const a of Store.rows('PhishAdmins').slice(0, 2)) {
    const u = Store.users.get(String(a.Admin).toLowerCase()); const nm = u ? u.name : a.Admin; const mfa = u && u.mfa;
    paths.push({ sev: ga.has(String(a.Admin).toLowerCase()) ? 'High' : 'Medium', start: { t: nm, go: '#/user/' + encodeURIComponent(a.Admin) }, steps: [mfa && mfa.MfaRegistered ? `${mfa.DefaultMethod || 'Push'} MFA can be phished` : 'No MFA, password is enough', roleOf(a.Admin) || 'Admin role'], end: ga.has(String(a.Admin).toLowerCase()) ? 'Whole tenant' : 'Admin access', fix: 'Register a passkey or Windows Hello and require phishing-resistant MFA for admins', fid: fixFor(/phishing-resistant/) });
  }
  for (const l of Store.rows('LegacySignIns').filter(x => x.Succeeded > 0).slice(0, 1)) paths.push({ sev: 'High', start: { t: l.User, go: '#/user/' + encodeURIComponent(l.UPN) }, steps: [`${l.Protocol}, no MFA possible`, 'Mailbox'], end: 'Send mail as the company', fix: 'Block legacy authentication with Conditional Access and move the device to OAuth or a relay', fid: fixFor(/legacy authentication/) });
  for (const d of Store.rows('DormantApps').filter(x => /secret|certificate/.test(x.Holds)).slice(0, 1)) {
    const c = Store.rows('Consents').find(x => x.App === d.App && x.HighRisk);
    paths.push({ sev: 'High', start: { t: d.App, go: '#/app/' + encodeURIComponent(d.App) }, steps: [`Unused for ${Math.round(d.DaysSinceSignIn / 30)} months, ${d.Holds}`, c ? c.HighRisk : 'Its permissions, with no one watching'], end: 'Data across the tenant', fix: d.Recommendation, fid: fixFor(/not signed in for 90 days/) });
  }
  for (const r of Store.rows('RiskyUsers').slice(0, 1)) { const f = Store.rows('Forwarding')[0]; paths.push({ sev: 'High', start: { t: r.Name, go: '#/user/' + encodeURIComponent(r.UPN) }, steps: [`Flagged ${String(r.RiskLevel).toLowerCase()} risk by Entra ID Protection`, f ? 'Inbox rule forwards mail outside' : 'Mailbox and OneDrive'], end: 'Client data leaves quietly', fix: 'Confirm compromise or dismiss it, reset the password, revoke sessions and remove forwarding rules', fid: fixFor(/flagged at risk/) }); }
  for (const e of Store.rows('AzExposure').slice(0, 1)) { const vms = String(e.VMsWithPublicIP || '').split(',').map(x => x.trim()).filter(Boolean); paths.push({ sev: 'High', start: { t: 'The internet' }, steps: [`${e.NSG} allows port ${e.Ports}`, `${vms.length} VMs with public IPs`], end: vms.some(v => /dc/.test(v)) ? 'A domain controller' : 'Servers on the network', fix: 'Remove the rule and use Azure Bastion or just-in-time access', fid: fixFor(/expose management ports/) }); }
  for (const s of Store.rows('OversharingSites').filter(x => x.Sensitive && x.AnyoneLinks).slice(0, 1)) paths.push({ sev: 'Medium', start: { t: 'Anyone with the link' }, steps: [`${s.AnyoneLinks} Anyone links on ${s.Site}`, 'No sign-in needed'], end: 'Sensitive documents', fix: 'Remove the links, then switch the tenant default to specific people', fid: fixFor(/'Anyone' link/) });
  return paths;
}

route('insights', arg => {
  const tab = arg || 'paths';
  const paths = attackPaths();
  const gaps = n('CaCoverage');
  const off = Store.rows('CaPolicies').filter(p => p.State !== 'On').length;
  const T = [{ id: 'paths', label: 'Attack paths', n: paths.length }, { id: 'whatif', label: 'What If' }, { id: 'gaps', label: 'Conditional Access gaps', n: gaps + off }, { id: 'signins', label: 'Sign-ins' }, { id: 'score', label: 'Secure Score and alerts', n: n('Alerts') }];
  let body = '';
  if (tab === 'paths') {
    body = `<p class="sec-desc" style="margin-top:16px">Each line is a route an attacker could take today, built from what AEV read. Fixing the step in the middle breaks the chain.</p><section class="panel">${paths.map(p => `<div class="path"><span class="sev-dot ${p.sev}" style="margin-right:6px"></span><span class="n s"${p.start.go ? ` data-go="${p.start.go}"` : ''}>${esc(p.start.t)}</span>${p.steps.map(s => `<span class="ar">${icon('chev', 14)}</span><span class="n">${esc(s)}</span>`).join('')}<span class="ar">${icon('chev', 14)}</span><span class="n e">${esc(p.end)}</span><div class="fx">${icon('fix', 14)} ${esc(p.fix)}${p.fid ? ` <a href="#/fix/${p.fid}" style="margin-left:6px">Open the fix</a>` : ''}</div></div>`).join('') || '<div class="empty">No attack paths found in what was collected</div>'}</section>`;
  } else if (tab === 'whatif') {
    const users = ((Store.d.caModel && Store.d.caModel.Users) || []).slice().sort((a, b) => String(a.Name).localeCompare(b.Name));
    const pre = WhatIf.upn || (Store.rows('BreakGlass')[0] || {}).UPN || (users[0] || {}).Upn || '';
    body = `<p class="sec-desc" style="margin-top:16px">Pick a person and a sign-in to see which Conditional Access policies apply and what they will be asked for. Worked out on this PC from the ${plural(((Store.d.caModel || {}).Policies || []).length, 'policy', 'policies')} AEV read.</p>
      <section class="panel"><div class="pb"><form class="whatif-form" id="wiForm"><div><label class="lbl" for="wiU">User</label><input class="field" id="wiU" list="wiUsers" value="${esc(pre)}" autocomplete="off"><datalist id="wiUsers">${users.map(u => `<option value="${esc(u.Upn)}">${esc(u.Name)}</option>`).join('')}</datalist></div>
        <div><label class="lbl" for="wiA">Cloud app</label><select class="field" id="wiA">${['Office 365', 'All cloud apps', 'Microsoft Admin Portals', 'Another app'].map(x => `<option${WhatIf.app === x ? ' selected' : ''}>${x}</option>`).join('')}</select></div>
        <div><label class="lbl" for="wiP">Device platform</label><select class="field" id="wiP">${['Windows', 'macOS', 'iOS', 'Android', 'Linux'].map(x => `<option${WhatIf.plat === x ? ' selected' : ''}>${x}</option>`).join('')}</select></div>
        <div><label class="lbl" for="wiC">Client app</label><select class="field" id="wiC">${Object.keys(CA_CLIENTS).map(x => `<option${WhatIf.client === x ? ' selected' : ''}>${esc(x)}</option>`).join('')}</select></div>
        <button class="btn primary" type="submit">${icon('play', 15)} Evaluate</button></form><div id="wiOut"></div></div></section>`;
    window.afterRender = main => { const f = $('#wiForm', main); f.onsubmit = e => { e.preventDefault(); runWhatIf(main); }; ['#wiA', '#wiP', '#wiC'].forEach(s => $(s, main).onchange = () => runWhatIf(main)); runWhatIf(main); };
  } else if (tab === 'gaps') {
    const pol = Store.rows('CaPolicies');
    body = `<div class="mt">${kpiStrip([
      { label: 'Policies', value: num(pol.length), detail: `${pol.filter(p => p.State === 'On').length} on, ${pol.filter(p => p.State === 'Report-only').length} report-only, ${pol.filter(p => p.State === 'Off').length} off`, state: 'info' },
      kpiFromTile(Store.tile('Identity', 'MFA policy coverage'), { metric: 'CaMfaCoveragePct' }),
      { label: 'People outside MFA', value: num(gaps), detail: 'excluded or not included', state: gaps ? 'warn' : 'good' },
      kpiFromTile(Store.tile('Identity', 'Break-glass accounts')),
      kpiFromTile(Store.tile('Identity', 'Security defaults'))])}</div>` +
      section('CaCoverage', { title: 'Who is outside the MFA policy', link: r => '#/user/' + encodeURIComponent(r.UPN), cols: ['Name', 'UPN', 'Department', 'Reason', 'Source'] }) +
      section('BreakGlass', { link: r => '#/user/' + encodeURIComponent(r.UPN) }) +
      section('CaPolicies', { chips: [{ label: 'Off or report-only', test: r => r.State !== 'On' }, { label: 'With exclusions', test: r => r.Exclusions > 0 }] });
  } else if (tab === 'signins') {
    const heat = Store.rows('SignInHeatmap'); const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']; const mx = Math.max(1, ...heat.flatMap(r => days.map(d => +r[d] || 0)));
    const cell = v => `<td style="background:color-mix(in srgb, var(--accent) ${Math.round(8 + (v / mx) * 92)}%, var(--sunk))" title="${num(v)} sign-ins"></td>`;
    const ctry = Store.rows('SignInCountries');
    body = `<div class="cols c2 mt"><section class="panel"><div class="ph"><h2>When people sign in</h2><span class="sub">Last 7 days, local time</span></div><div class="pb" style="overflow:auto"><table class="heat"><tr><th></th>${heat.filter((_, i) => i % 3 === 0).map(r => `<th colspan="3" style="text-align:left">${esc(r.Hour.slice(0, 2))}</th>`).join('')}</tr>${days.map(d => `<tr><th>${d}</th>${heat.map(r => cell(+r[d] || 0)).join('')}</tr>`).join('')}</table><p class="faint" style="font-size:12px;margin:10px 0 0">Sign-ins at 3am on a Sunday are worth a look. Darker means more.</p></div></section>
      <section class="panel"><div class="ph"><h2>Where from</h2><span class="sub">Failed sign-ins in red</span></div><div class="pb">${Chart.hbars(ctry.slice(0, 9).map(c => ({ label: c.Country, segs: [{ v: c.SignIns - c.Failed, c: 'var(--accent)' }, { v: c.Failed, c: 'var(--s-bad)' }], text: `${num(c.SignIns)} · ${c.FailedPercent}% failed` })), { lw: 60 })}</div></section></div>` + section('LegacySignIns', { title: 'Legacy authentication', link: r => '#/user/' + encodeURIComponent(r.UPN) }) + section('RiskyUsers', { link: r => '#/user/' + encodeURIComponent(r.UPN) });
  } else {
    const ss = Store.rows('SecureScoreControls').filter(c => c.PointsAvailable > 0).sort((a, b) => b.PointsAvailable - a.PointsAvailable);
    body = `<div class="mt">${kpiStrip([kpiFromTile(Store.tile('Security', 'Secure Score'), { metric: 'SecureScorePct' }), kpiFromTile(Store.tile('Security', 'Open security alerts'), { metric: 'OpenAlerts', lowerIsBetter: true }), kpiFromTile(Store.tile('Security', 'Risky users'), { metric: 'RiskyUsers', lowerIsBetter: true }), kpiFromTile(Store.tile('Security', 'Sign-ins (7 days)'))])}</div>
      <div class="cols c-wide mt"><section class="panel"><div class="ph"><h2>Points on the table</h2><span class="sub">Secure Score actions with the most to gain</span></div><div class="pb">${Chart.hbars(ss.slice(0, 10).map(c => ({ label: c.Control, v: c.PointsAvailable, text: `+${c.PointsAvailable} pts · ${c.UserImpact} impact` })), { lw: 280 })}</div></section>
      <section class="panel"><div class="ph"><h2>Compared with others</h2></div><div class="pb">${Chart.hbars(Store.rows('SecureScoreCompare').map(c => ({ label: c.ComparedWith, v: c.AveragePercent, text: c.AveragePercent + '%', colour: c.ComparedWith === 'This tenant' ? 'var(--accent)' : 'var(--ink-4)' })), { lw: 130, max: 100 })}</div></section></div>` + section('Alerts') + section('SecureScoreControls', { title: 'All improvement actions' });
  }
  return head('Insights', `Where an attacker would get in, and what Conditional Access really does for each person. <b>${plural(paths.length, 'attack path')}</b> found.`, '') + tabs('insights', T, tab) + body;
});
const WhatIf = { upn: '', app: 'Office 365', plat: 'Windows', client: 'Mobile apps and desktop clients' };
function runWhatIf(main) {
  WhatIf.upn = $('#wiU', main).value.trim(); WhatIf.app = $('#wiA', main).value; WhatIf.plat = $('#wiP', main).value; WhatIf.client = $('#wiC', main).value;
  const u = caUser(WhatIf.upn); const out = $('#wiOut', main);
  if (!u) { out.innerHTML = `<div class="empty">Pick someone from the list. Start typing a name or UPN.</div>`; return; }
  const r = caEval(u, WhatIf.app, WhatIf.plat, WhatIf.client);
  out.innerHTML = `<div class="wi-summary ${r.blocked ? 'bad' : r.gap ? 'warn' : 'good'}">${icon(r.blocked ? 'x' : r.gap ? 'alert' : 'check', 17)} <span><b>${esc(u.Name)}</b>: ${esc(r.summary)}</span></div>` + Table.html(r.rows, { tools: false, maxh: 420, fmt: { Applies: v => statusDot(v === 'Yes' ? 'applies' : v === 'Depends' ? 'warning' : 'na', v), State: v => statusDot(v === 'On' ? 'on' : v === 'Report-only' ? 'report-only' : 'off', v) } });
  bindPage(out);
}
