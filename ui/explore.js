/* AEV 2.0 pages, part 3: the Explore pages and the 360 views of a person, device, app and group. */
'use strict';
const T = (page, title, extra) => kpiFromTile(Store.tile(page, title), extra);
const userLink = r => '#/user/' + encodeURIComponent(r.UPN || r.User || r.Email || '');

// ---------------------------------------------------------------------------------------------
// People
// ---------------------------------------------------------------------------------------------
route('people', arg => {
  const tab = arg || 'everyone';
  const users = Store.rows('Users');
  const members = users.filter(u => u.Type === 'Member');
  const T1 = [{ id: 'everyone', label: 'Everyone', n: users.length }, { id: 'admins', label: 'Admins', n: new Set(Store.rows('PrivilegedRoles').map(r => r.UpnOrAppId)).size }, { id: 'mfa', label: 'MFA and passwordless' }, { id: 'guests', label: 'Guests', n: n('Guests') }, { id: 'risk', label: 'Risk and legacy sign-in', n: n('RiskyUsers') + n('LegacySignIns') }, { id: 'signins', label: 'Sign-in errors', n: n('SignInErrors') || null }, { id: 'access', label: 'Access settings' }];
  let body = '';
  const inactive = (Store.d.settings || {}).inactiveDays || 90;
  if (tab === 'everyone') {
    body = section('Users', { title: 'Everyone in the directory', desc: false, link: userLink, cols: ['Name', 'UPN', 'Type', 'Enabled', 'Department', 'JobTitle', 'LicenceNames', 'DaysSinceSignIn'].filter(c => users[0] && c in users[0]), labels: { DaysSinceSignIn: 'Last sign-in', LicenceNames: 'Licences', JobTitle: 'Job title' }, fmt: { DaysSinceSignIn: v => v === null || v === undefined ? '<span class="faint">never</span>' : v > inactive ? `<span class="st warn"><i></i>${relDays(v)}</span>` : relDays(v), Enabled: v => v ? 'Yes' : '<span class="st bad"><i></i>Disabled</span>' }, chips: [{ label: 'Members', test: r => r.Type === 'Member' }, { label: 'Guests', test: r => r.Type === 'Guest' }, { label: 'Disabled', test: r => !r.Enabled }, { label: `Inactive ${inactive}+ days`, test: r => r.Enabled && (r.DaysSinceSignIn === null || r.DaysSinceSignIn > inactive) }, { label: 'Unlicensed', test: r => !r.Licences }], placeholder: 'Filter by name, UPN, department or licence' });
  } else if (tab === 'admins') {
    const roles = Store.rows('PrivilegedRoles');
    const byRole = {}; roles.forEach(r => { byRole[r.Role] = byRole[r.Role] || { a: 0, e: 0 }; byRole[r.Role][/Eligible/.test(r.Assignment) ? 'e' : 'a']++; });
    body = `<div class="mt">${kpiStrip([T('Identity', 'Global Admins', { metric: 'GlobalAdmins', lowerIsBetter: true }), T('Identity', 'Privileged role holders'), T('Identity', 'Phishing-resistant MFA', { metric: 'PhishPct' }), T('Identity', 'Admin hygiene issues'), T('Identity', 'PIM activations (30d)')])}</div>
      <div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Who holds which role</h2><span class="sub">Standing access in blue, eligible through PIM in grey</span></div><div class="pb">${Chart.hbars(Object.entries(byRole).sort((a, b) => (b[1].a + b[1].e) - (a[1].a + a[1].e)).map(([k, v]) => ({ label: k, segs: [{ v: v.a, c: 'var(--accent)' }, { v: v.e, c: 'var(--ink-4)' }], text: `${v.a} standing, ${v.e} eligible` })), { lw: 220 })}</div></section>
      <section class="panel"><div class="ph"><h2>Admin accounts to tidy</h2></div><div class="pb"><ul class="rows">${Store.rows('AdminHygiene').map(h => `<li class="link" data-go="${userLink(h)}">${avatar(h.Admin, 28)}<div style="min-width:0"><div class="t1">${esc(h.Admin)}</div><div class="t2">${esc(h.Issues)}</div></div></li>`).join('') || '<div class="empty">No admin hygiene issues</div>'}</ul></div></section></div>` +
      section('PrivilegedRoles', { link: r => r.PrincipalType === 'User' ? '#/user/' + encodeURIComponent(r.UpnOrAppId) : '#/app/' + encodeURIComponent(r.Principal), chips: [{ label: 'Standing access', test: r => r.Assignment === 'Active' }, { label: 'No MFA', test: r => r.MfaRegistered === 'No' }, { label: 'Apps', test: r => r.PrincipalType !== 'User' }] }) +
      section('UnusedAdmins', { link: userLink }) + section('PhishAdmins', { link: r => '#/user/' + encodeURIComponent(r.Admin) }) + section('PimSummary', { link: r => '#/user/' + encodeURIComponent(r.User) });
  } else if (tab === 'mfa') {
    const pr = Store.rows('PhishResistant');
    body = `<div class="mt">${kpiStrip([T('Identity', 'MFA registered', { metric: 'MfaPct' }), T('Identity', 'MFA policy coverage', { metric: 'CaMfaCoveragePct' }), T('Identity', 'Passwordless capable'), T('Identity', 'Phishing-resistant MFA', { metric: 'PhishPct' })])}</div>
      <div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Methods people have registered</h2><span class="sub">Share of members</span></div><div class="pb">${Chart.hbars(Store.rows('MfaMethods').map(m => ({ label: m.Method, v: m.PercentOfMembers, text: `${m.PercentOfMembers}% · ${num(m.Members)}` })), { lw: 230, max: 100 })}</div></section>
      <section class="panel"><div class="ph"><h2>Passkey and Hello rollout</h2><span class="sub">Phishing-resistant by department</span></div><div class="pb">${Chart.hbars(pr.slice().sort((a, b) => a.Percent - b.Percent).map(p => ({ label: p.Department, v: p.Percent, text: `${p.Percent}% · ${p.Remaining} to go`, colour: p.Percent >= 80 ? 'var(--s-good)' : p.Percent >= 40 ? 'var(--s-warn)' : 'var(--s-bad)' })), { lw: 130, max: 100 })}</div></section></div>` +
      section('MfaUsers', { title: 'Registration by person', link: userLink, cols: ['Name', 'UPN', 'IsAdmin', 'MfaRegistered', 'Passwordless', 'DefaultMethod', 'Methods'], labels: { IsAdmin: 'Admin', MfaRegistered: 'MFA', DefaultMethod: 'Default method' }, fmt: { MfaRegistered: v => statusDot(v ? 'yes' : 'no', v ? 'Registered' : 'Not registered'), IsAdmin: v => v ? '<span class="tag t-accent">Admin</span>' : '' }, chips: [{ label: 'Not registered', test: r => !r.MfaRegistered }, { label: 'Admins', test: r => r.IsAdmin }, { label: 'Passwordless', test: r => r.Passwordless }] }) + section('AuthMethods') + section('AuthPolicy');
  } else if (tab === 'guests') {
    const doms = Store.rows('GuestDomains');
    body = `<div class="mt">${kpiStrip([T('Users', 'Guests', { metric: 'Guests' }), T('Users', 'Pending invitations'), { label: 'Organisations', value: num(doms.length), detail: 'guest home domains', state: 'info' }, { label: 'Invited in 30 days', value: num(n('GuestInvites')), detail: `by ${plural(n('GuestInviters'), 'person', 'people')}`, state: 'info' }])}</div>
      <div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Guests by organisation</h2><span class="sub">Inactive in amber, pending in grey</span></div><div class="pb">${Chart.hbars(doms.map(d => ({ label: d.Domain, segs: [{ v: d.Guests - d.Inactive - d.Pending, c: 'var(--accent)' }, { v: d.Inactive, c: 'var(--s-warn)' }, { v: d.Pending, c: 'var(--ink-4)' }], text: `${d.Guests} guests` })), { lw: 200 })}</div></section>
      <section class="panel"><div class="ph"><h2>Who invites them</h2><span class="sub">Last 30 days</span></div><div class="pb"><ul class="rows">${Store.rows('GuestInviters').map(i => `<li class="link" data-go="#/user/${encodeURIComponent(i.Inviter)}">${personCell(i.Inviter)}<span class="r"><b class="tnum">${i.Invitations}</b><span class="faint" style="font-size:12px">invitations</span></span></li>`).join('')}</ul></div></section></div>` +
      section('Guests', { link: r => '#/user/' + encodeURIComponent(r.Email), chips: [{ label: 'Pending acceptance', test: r => r.State !== 'Accepted' }, { label: `Inactive ${inactive}+ days`, test: r => r.DaysSinceSignIn === null || r.DaysSinceSignIn > inactive }], fmt: { DaysSinceSignIn: v => v === null ? '<span class="faint">never</span>' : relDays(v) }, labels: { DaysSinceSignIn: 'Last sign-in' }, cols: ['Name', 'Email', 'Domain', 'State', 'Invited', 'DaysSinceSignIn'] }) + section('GuestInvites');
  } else if (tab === 'signins') { body = signInErrorsView(); }
  else if (tab === 'access') { body = accessSettingsView(); }
  else {
    body = section('RiskyUsers', { link: userLink }) + section('LegacySignIns', { link: userLink }) + section('Forwarding', { title: 'Mail forwarded outside the company', link: userLink });
  }
  return head('People', `<b>${num(members.length)}</b> members and <b>${num(n('Guests'))}</b> guests. ${Store.tile('Identity', 'MFA registered') ? `${esc(Store.tile('Identity', 'MFA registered').value)} have MFA registered.` : ''}`, `<button class="btn" data-go="#/insights/whatif">${icon('shield', 16)} What If</button>`) + tabs('people', T1, tab) + (tab === 'everyone' ? areaFindings('identity', 4) : '') + body;
});

route('user', upn => {
  const u = Store.users.get(String(upn).toLowerCase());
  if (!u) return head('Not found', `Nobody called ${esc(upn)} was in the last refresh.`, '', '<a href="#/people">People</a>');
  const x = u.user || {}, g = u.guest;
  const inactive = (Store.d.settings || {}).inactiveDays || 90;
  const v = [];
  if (u.risk) v.push(['bad', 'alert', `<b>Flagged ${esc(String(u.risk.RiskLevel).toLowerCase())} risk</b> by Entra ID Protection on ${esc(shortDate(u.risk.Updated))}. Confirm or dismiss it.`]);
  if (u.forwarding.length) v.push(['bad', 'mail', `<b>Forwards mail outside the company</b> to ${esc(u.forwarding.map(f => f.ExternalTargets).join(', '))}.`]);
  if (u.legacy.length) v.push(['bad', 'lock', `<b>Signs in with legacy authentication</b> (${esc(u.legacy.map(l => l.Protocol).join(', '))}), so MFA cannot apply.`]);
  if (u.mfa && !u.mfa.MfaRegistered) v.push([u.roles.length ? 'bad' : 'warn', 'shield', `<b>No MFA method registered.</b>${u.roles.length ? ' This account holds an admin role.' : ''}`]);
  else if (u.mfa) v.push(['good', 'check', `<b>MFA registered</b>, usually ${esc(String(u.mfa.DefaultMethod || '').toLowerCase())}.${u.mfa.Passwordless ? ' Passwordless capable.' : ''}`]);
  if (u.caGap) v.push(['warn', 'shield', `<b>Outside the MFA policy.</b> ${esc(u.caGap.Reason)}.`]);
  if (u.breakGlass) v.push(['good', 'key', `<b>Break-glass account.</b> Last used ${esc(relDays(u.breakGlass.DaysSinceSignIn))}.`]);
  if (u.roles.length) v.push([u.roles.some(r => r.Assignment === 'Active' && /Global/.test(r.Role)) ? 'warn' : 'good', 'key', `<b>${plural(u.roles.length, 'admin role')}</b>: ${esc(u.roles.map(r => `${r.Role} (${/Eligible/.test(r.Assignment) ? 'eligible' : 'standing'})`).join(', '))}.`]);
  if (u.hygiene) v.push(['warn', 'user', `<b>Admin hygiene:</b> ${esc(u.hygiene.Issues)}.`]);
  if (u.unused.length) v.push(['warn', 'clock', `<b>Unused admin rights:</b> ${esc(u.unused.map(a => a.Role + ', ' + a.Signal.toLowerCase()).join('; '))}.`]);
  if (u.copilotInactive) v.push(['warn', 'copilot', `<b>Copilot licence not used</b> since ${esc(shortDate(u.copilotInactive.LastCopilotUse))}.`]);
  if (x.Enabled === false) v.push(['warn', 'user', '<b>Account disabled.</b>' + (x.Licences ? ` Still holds ${plural(x.Licences, 'licence')}.` : '')]);
  else if (x.DaysSinceSignIn > inactive) v.push(['warn', 'clock', `<b>Not signed in for ${x.DaysSinceSignIn} days.</b>`]);
  const ca = caUser(u.upn); const ev = ca ? caEval(ca, 'Office 365', 'Windows', 'Mobile apps and desktop clients') : null;
  const tags = [x.Type || (g ? 'Guest' : ''), x.Department, x.Source === 'Synced' || x.OnPremSync ? 'Synced from AD' : 'Cloud', x.Enabled === false ? 'Disabled' : ''].filter(Boolean);
  const dev = u.devices.map(d => `<li class="link" data-go="#/device/${encodeURIComponent(d.Device)}"><span class="ico">${icon(d.OS === 'iOS' || d.OS === 'macOS' ? 'apple' : 'device', 15)}</span><div style="min-width:0"><div class="t1">${esc(d.Device)}</div><div class="t2">${esc(d.Model || d.OS)} · ${esc(d.Release || d.OsVersion || '')}</div></div><span class="r">${statusDot(d.Compliance)}</span></li>`).join('');
  return `<div class="crumbs"><a href="#/people">People</a>${icon('chev', 12)}<span>${esc(u.name)}</span></div>
    <div class="ent"><div class="av" style="background:${colourFor(u.name)};border-radius:50%">${esc(initials(u.name))}</div><div><h1>${esc(u.name)}</h1><div class="sub">${esc(x.JobTitle || '')}${x.JobTitle ? ' · ' : ''}${esc(u.upn)}</div><div class="tags">${tags.map(t => `<span class="tag t-grey">${esc(t)}</span>`).join('')}</div></div>
    <div class="actions"><button class="btn" id="u-wi">${icon('shield', 15)} What If</button><button class="btn" data-host='${esc(JSON.stringify({ type: 'openPortal', kind: 'user', upn: u.upn, toast: 'Opens this user in the Entra admin centre' }))}'>${icon('ext', 15)} Entra admin centre</button>${Act.userMenu(u)}</div></div>
    <div class="cols c-wide"><section class="panel"><div class="ph"><h2>What stands out</h2></div><div class="pb verdicts">${v.map(([k, ic, t]) => `<div class="verdict-row ${k}">${icon(ic, 16)}<div>${t}</div></div>`).join('') || '<div class="verdict-row good">' + icon('check', 16) + '<div>Nothing stands out about this account.</div></div>'}</div></section>
    <section class="panel"><div class="ph"><h2>Details</h2></div><div class="pb"><dl class="kv">${[['Office', x.Office], ['Country', x.Country], ['Manager', x.Manager], ['Created', shortDate(x.Created)], ['Last sign-in', x.DaysSinceSignIn === null || x.DaysSinceSignIn === undefined ? (g ? relDays(g.DaysSinceSignIn) : 'never') : relDays(x.DaysSinceSignIn)], ['Licences', x.LicenceNames], ['Mailbox', u.mailbox ? `${u.mailbox.StorageGB} of ${u.mailbox.QuotaGB} GB${u.mailbox.HasArchive ? ', archive on' : ''}` : ''], ['OneDrive', u.onedrive ? `${u.onedrive.StorageGB} GB, ${num(u.onedrive.Files)} files` : ''], ['Object ID', x.Id]].filter(r => r[1]).map(r => `<dt>${r[0]}</dt><dd class="${r[0] === 'Object ID' ? 'mono' : ''}">${esc(r[1])}</dd>`).join('')}</dl></div></section></div>
    <div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Conditional Access</h2><span class="sub">Office 365 on Windows, desktop apps</span><a class="more" href="#" id="u-wi2">Try other sign-ins</a></div><div class="pb">${ev ? `<div class="wi-summary ${ev.blocked ? 'bad' : ev.gap ? 'warn' : 'good'}" style="margin-top:0">${esc(ev.summary)}</div>${ev.rows.filter(r => r.Applies !== 'No').map(r => `<div class="ca"><div><div>${esc(r.Policy)}</div><div class="g">${esc(r.Requires || 'session controls only')}</div></div>${statusDot(r.Applies === 'Yes' ? 'applies' : 'warning', r.Applies === 'Yes' ? 'Applies' : 'Depends')}</div>`).join('')}` : '<div class="empty">Not in the Conditional Access model</div>'}</div></section>
    <section class="panel"><div class="ph"><h2>Devices</h2><span class="sub">${plural(u.devices.length, 'device')}</span></div><div class="pb"><ul class="rows">${dev || '<div class="empty">No managed devices</div>'}</ul></div></section></div>` +
    (u.pim.length ? `<section class="panel mt"><div class="ph"><h2>Role activations</h2><span class="sub">Last 30 days</span></div><div class="pb"><ul class="rows">${u.pim.slice(0, 6).map(p => `<li><span class="ico">${icon('key', 15)}</span><div><div class="t1">${esc(p.Role)}</div><div class="t2">${esc(p.Justification || 'No justification given')}</div></div><span class="r faint tnum" style="font-size:12px">${esc(p.Activated)}</span></li>`).join('')}</ul></div></section>` : '') +
    userSignIns(u.upn) + relatedFindings(u.upn, u.name) + whatIfHook(u.upn);
});
function whatIfHook(upn) { window.afterRender = main => { [$('#u-wi', main), $('#u-wi2', main)].forEach(b => b && (b.onclick = e => { e.preventDefault(); WhatIf.upn = upn; go('#/insights/whatif'); })); }; return ''; }

// ---------------------------------------------------------------------------------------------
// Devices
// ---------------------------------------------------------------------------------------------
route('devices', arg => {
  const tab = arg || 'all';
  const devs = Store.rows('Devices'); const stale = (Store.d.settings || {}).staleDeviceDays || 30;
  const T1 = [{ id: 'all', label: 'All devices', n: devs.length }, { id: 'health', label: 'Compliance and patching' }, { id: 'defender', label: 'Defender', n: n('NotInDefender') }, { id: 'apple', label: 'Apple', n: n('AppleTokens') }, { id: 'apps', label: 'App installs', n: n('AppInstalls') }, { id: 'autopilot', label: 'Autopilot', n: n('Autopilot') }, { id: 'rooms', label: 'Teams Rooms', n: n('TeamsRooms') }];
  let body = '';
  if (tab === 'all') {
    const os = Store.rows('DeviceOs');
    body = `<div class="mt">${kpiStrip([T('Devices', 'Device compliance', { metric: 'DeviceCompliancePct' }), T('Devices', 'Windows 11', { metric: 'Win11Pct' }), T('Devices', 'On latest patch', { metric: 'PatchedPct' }), T('Devices', 'Stale devices'), T('Devices', 'Not encrypted (Windows)'), T('Devices', 'Defender coverage')])}</div>
      <section class="panel mt"><div class="ph"><h2>By platform</h2><span class="sub">Compliant, non-compliant and stale</span></div><div class="pb">${Chart.hbars(os.map(o => ({ label: o.OS, segs: [{ v: o.Compliant, c: 'var(--s-good)' }, { v: o.Noncompliant, c: 'var(--s-bad)' }, { v: o.OtherState, c: 'var(--ink-4)' }], text: `${num(o.Devices)} · ${o.CompliantPercent}% compliant` })), { lw: 110 })}</div></section>` + areaFindings('devices', 4) +
      section('Devices', { desc: false, link: r => '#/device/' + encodeURIComponent(r.Device), cols: ['Device', 'User', 'OS', 'Release', 'Model', 'Compliance', 'Encrypted', 'Ownership', 'DaysSinceSync'].filter(c => devs[0] && c in devs[0]), labels: { DaysSinceSync: 'Last check-in' }, fmt: { User: v => personCell(v), DaysSinceSync: v => v > stale ? `<span class="st warn"><i></i>${relDays(v)}</span>` : relDays(v), Encrypted: v => v ? 'Yes' : '<span class="st bad"><i></i>No</span>' }, chips: [{ label: 'Non-compliant', test: r => r.Compliance !== 'Compliant' }, { label: `Stale ${stale}+ days`, test: r => r.DaysSinceSync > stale }, { label: 'Not encrypted', test: r => r.Encrypted === false }, { label: 'Windows 10', test: r => /Windows 10/.test(r.Release || '') }, { label: 'Personal', test: r => /ersonal/.test(r.Ownership || '') }], placeholder: 'Filter by device, person, model or serial' });
  } else if (tab === 'health') {
    const uc = Store.rows('UpdateCompliance'), rel = Store.rows('WindowsReleases');
    body = `<div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Windows releases</h2></div><div class="pb">${Chart.hbars(rel.map(r => ({ label: r.Release, segs: [{ v: r.Devices - r.Noncompliant, c: /Windows 10/.test(r.Release) ? 'var(--s-warn)' : 'var(--accent)' }, { v: r.Noncompliant, c: 'var(--s-bad)' }], text: `${num(r.Devices)} devices` })), { lw: 150 })}</div></section>
      <section class="panel"><div class="ph"><h2>On the latest patch</h2><span class="sub">By release, active devices</span></div><div class="pb">${Chart.hbars(uc.map(r => ({ label: r.Release, v: r.Percent, text: `${r.Percent}% · ${r.Behind} behind`, colour: r.Percent >= 80 ? 'var(--s-good)' : r.Percent >= 50 ? 'var(--s-warn)' : 'var(--s-bad)' })), { lw: 150, max: 100 })}</div></section></div>` +
      section('UpdateCompliance') + section('UpdateRings', { fmt: { QualityPaused: v => v ? '<span class="st bad"><i></i>Paused</span>' : 'No', FeaturePaused: v => v ? '<span class="st bad"><i></i>Paused</span>' : 'No' } }) + section('FeatureProfiles') + section('CompliancePolicies') + section('BitLockerMissing', { link: r => '#/device/' + encodeURIComponent(r.Device) });
  } else if (tab === 'defender') {
    body = section('NotInDefender', { link: r => '#/device/' + encodeURIComponent(r.Device), fmt: { User: v => personCell(v) } }) + section('Defender', { chips: [{ label: 'High exposure', test: r => r.Exposure === 'High' }, { label: 'Sensor not active', test: r => r.Sensor !== 'Active' }] });
  } else if (tab === 'apple') {
    const ap = Store.rows('AppleTokens');
    body = `<section class="panel mt"><div class="ph"><h2>Apple certificates and tokens</h2><span class="sub">If the push certificate lapses, every Apple device has to re-enrol</span></div><div class="runway">${Chart.runway(ap.filter(a => a.DaysLeft !== null).map(a => ({ d: a.DaysLeft, t: a.Token, k: a.Type })), { days: 240 })}</div><ul class="rw-list">${ap.map(a => `<li><span class="when tnum ${a.DaysLeft <= 30 ? 'late' : ''}">${a.DaysLeft < 0 ? 'expired' : a.DaysLeft + ' days'}</span><span class="ico ${a.DaysLeft <= 14 ? 'red' : a.DaysLeft <= 30 ? 'amber' : ''}">${icon('apple', 15)}</span><div><div class="t1">${esc(a.Token)}</div><div class="t2">${esc(a.Type)} · ${esc(a.AppleId || '')}</div></div>${statusDot(a.Status)}</li>`).join('')}</ul></section>` + section('AppleTokens', { title: 'Details' });
  } else if (tab === 'apps') {
    const ai = Store.rows('AppInstalls');
    body = `<section class="panel mt"><div class="ph"><h2>Install failures</h2><span class="sub">Failure rate by app</span></div><div class="pb">${Chart.hbars(ai.slice().sort((a, b) => b.FailureRate - a.FailureRate).map(a => ({ label: a.App, v: a.FailureRate, text: `${a.FailureRate}% · ${a.Failed} failed`, colour: a.FailureRate > 5 ? 'var(--s-bad)' : a.FailureRate > 2 ? 'var(--s-warn)' : 'var(--accent)' })), { lw: 220 })}</div></section>` + section('AppInstalls');
  } else if (tab === 'autopilot') { body = section('Autopilot', { fmt: { User: v => personCell(v) } }); }
  else { body = section('TeamsRooms', { chips: [{ label: 'Offline', test: r => r.Health !== 'Healthy' }] }); }
  return head('Devices', `<b>${num(devs.length)}</b> managed devices. ${Store.tile('Devices', 'Device compliance') ? esc(Store.tile('Devices', 'Device compliance').value) + ' compliant' : ''}${Store.tile('Devices', 'Windows 11') ? ', ' + esc(Store.tile('Devices', 'Windows 11').value) + ' of Windows on Windows 11.' : '.'}`, '') + tabs('devices', T1, tab) + body;
});
route('device', name => {
  const e = Store.devices.get(String(name).toLowerCase());
  if (!e) return head('Not found', `No device called ${esc(name)} was in the last refresh.`, '', '<a href="#/devices">Devices</a>');
  const d = e.device; const stale = (Store.d.settings || {}).staleDeviceDays || 30;
  const v = [];
  v.push([d.Compliance === 'Compliant' ? 'good' : 'bad', 'shield', d.Compliance === 'Compliant' ? '<b>Compliant</b> with its Intune policies.' : `<b>${esc(d.Compliance)}</b>. Conditional Access that needs a compliant device will block it.`]);
  if (d.Encrypted === false) v.push(['bad', 'lock', '<b>Not encrypted.</b> A lost laptop means lost data.']);
  if (e.bitlocker) v.push(['warn', 'key', `<b>${esc(e.bitlocker.Issue)}.</b>`]);
  if (d.DaysSinceSync > stale) v.push(['warn', 'clock', `<b>Last checked in ${relDays(d.DaysSinceSync)}.</b>`]);
  if (/Windows 10/.test(d.Release || '')) v.push(['warn', 'device', '<b>Still on Windows 10</b>, which is out of support without ESU.']);
  if (e.mde) v.push([e.mde.Exposure === 'High' ? 'warn' : 'good', 'shield', `<b>Defender for Endpoint:</b> ${esc(String(e.mde.Onboarding).toLowerCase())}, sensor ${esc(String(e.mde.Sensor).toLowerCase())}, ${esc(String(e.mde.Exposure).toLowerCase())} exposure.`]);
  else if (d.OS === 'Windows') v.push(['bad', 'shield', '<b>Not onboarded to Defender for Endpoint.</b>']);
  if (e.autopilot) v.push(['good', 'check', `<b>Registered with Autopilot</b>, group tag ${esc(e.autopilot.GroupTag || 'none')}.`]);
  return `<div class="crumbs"><a href="#/devices">Devices</a>${icon('chev', 12)}<span>${esc(d.Device)}</span></div>
    <div class="ent"><div class="av" style="background:${colourFor(d.Model || d.OS)}">${icon(d.OS === 'iOS' || d.OS === 'macOS' ? 'apple' : 'device', 28)}</div><div><h1>${esc(d.Device)}</h1><div class="sub">${esc([d.Manufacturer, d.Model].filter(Boolean).join(' '))}${d.Serial ? ' · ' + esc(d.Serial) : ''}</div><div class="tags">${[d.OS, d.Release, d.Ownership].filter(Boolean).map(t => `<span class="tag t-grey">${esc(t)}</span>`).join('')}</div></div>
    <div class="actions"><button class="btn" data-host='${esc(JSON.stringify({ type: 'openPortal', kind: 'device', name: d.Device, toast: 'Opens this device in Intune' }))}'>${icon('ext', 15)} Intune</button></div></div>
    <div class="cols c-wide"><section class="panel"><div class="ph"><h2>What stands out</h2></div><div class="pb verdicts">${v.map(([k, ic, t]) => `<div class="verdict-row ${k}">${icon(ic, 16)}<div>${t}</div></div>`).join('')}</div></section>
    <section class="panel"><div class="ph"><h2>Details</h2></div><div class="pb"><dl class="kv">${[['Primary user', d.User ? personCell(d.User) : ''], ['OS version', esc(d.OsVersion)], ['Last check-in', esc(relDays(d.DaysSinceSync))], ['Enrolled', esc(shortDate(d.Enrolled))], ['Encrypted', d.Encrypted ? 'Yes' : 'No'], ['Management', esc(d.Management || '')], ['Serial', esc(d.Serial || '')]].filter(r => r[1]).map(r => `<dt>${r[0]}</dt><dd>${r[1]}</dd>`).join('')}</dl></div></section></div>` + relatedFindings(d.Device);
});

// ---------------------------------------------------------------------------------------------
// Apps & SSO
// ---------------------------------------------------------------------------------------------
route('apps', arg => {
  const tab = arg || 'expiring';
  const T1 = [{ id: 'expiring', label: 'Certificates and secrets', n: n('AppCredentials') + n('SamlCertificates') }, { id: 'permissions', label: 'Permissions', n: n('Consents') }, { id: 'dormant', label: 'Dormant apps', n: n('DormantApps') }, { id: 'registrations', label: 'App registrations', n: n('AppRegistrations') }, { id: 'consent', label: 'Consent settings', n: n('ConsentRequests') }];
  const days = (Store.d.settings || {}).credentialExpiryDays || 60;
  let body = '';
  if (tab === 'expiring') {
    const items = []; Store.rows('AppCredentials').forEach(c => c.DaysLeft !== null && c.DaysLeft <= 120 && items.push({ d: c.DaysLeft, t: c.App, k: c.Type, go: '#/app/' + encodeURIComponent(c.App) })); Store.rows('SamlCertificates').forEach(s => s.DaysLeft !== null && s.DaysLeft <= 120 && items.push({ d: s.DaysLeft, t: s.App, k: 'SAML certificate', go: '#/app/' + encodeURIComponent(s.App) }));
    body = `<div class="mt">${kpiStrip([T('Apps & SSO', 'App credentials', { metric: 'AppCredExpiring', lowerIsBetter: true }), T('Apps & SSO', 'SAML certificates', { metric: 'SamlAttention', lowerIsBetter: true }), T('Apps & SSO', 'App registrations'), T('Apps & SSO', 'Enterprise apps')])}</div>
      <section class="panel mt"><div class="ph"><h2>Expiry runway</h2><span class="sub">Next 120 days, anything already expired on the left</span></div><div class="runway">${Chart.runway(items, { days: 120 })}</div></section>` +
      section('SamlCertificates', { link: r => '#/app/' + encodeURIComponent(r.App), chips: [{ label: `Within ${days} days`, test: r => r.DaysLeft !== null && r.DaysLeft <= days }], sort: 'DaysLeft', dir: 1, cols: ['App', 'Enabled', 'CertExpires', 'DaysLeft', 'Status'] }) +
      section('AppCredentials', { link: r => '#/app/' + encodeURIComponent(r.App), chips: [{ label: 'Expired', test: r => r.DaysLeft < 0 }, { label: `Within ${days} days`, test: r => r.DaysLeft >= 0 && r.DaysLeft <= days }], sort: 'DaysLeft', dir: 1, cols: ['App', 'Type', 'Description', 'Expires', 'DaysLeft', 'Status'] });
  } else if (tab === 'permissions') {
    body = `<section class="panel mt"><div class="ph"><h2>High-risk permissions</h2><span class="sub">Apps that can read or change data across the organisation</span></div><div class="pb"><ul class="rows">${Store.rows('Consents').filter(c => c.Risk === 'High').map(c => `<li class="link" data-go="#/app/${encodeURIComponent(c.App)}"><span class="ico red">${icon('apps', 15)}</span><div style="min-width:0"><div class="t1">${esc(c.App)}</div><div class="t2">${esc(c.HighRisk)} · ${esc(c.Permission)} permission, consented by ${esc(String(c.ConsentedBy).toLowerCase())}</div></div><span class="r">${sevTag('High')}</span></li>`).join('') || '<div class="empty">No high-risk app permissions</div>'}</ul></div></section>` + section('Consents', { link: r => '#/app/' + encodeURIComponent(r.App) });
  } else if (tab === 'dormant') { body = section('DormantApps', { link: r => '#/app/' + encodeURIComponent(r.App) }); }
  else if (tab === 'registrations') { const sso = Store.rows('SsoModes'); body = `<section class="panel mt"><div class="ph"><h2>Enterprise apps by sign-in type</h2></div><div class="pb">${Chart.hbars(sso.map(s => ({ label: s.SsoMode, v: s.Apps })), { lw: 140 })}</div></section>` + section('AppRegistrations', { link: r => '#/app/' + encodeURIComponent(r.App), fmt: { DaysSinceSignIn: v => v === null ? '<span class="faint">never</span>' : relDays(v) }, labels: { DaysSinceSignIn: 'Last sign-in' }, chips: [{ label: 'No owner', test: r => !r.Owners }, { label: 'Unused 90+ days', test: r => r.DaysSinceSignIn === null || r.DaysSinceSignIn > 90 }, { label: 'Multi-tenant', test: r => /Multi|any/i.test(r.Audience) }] }); }
  else { body = section('ConsentSettings') + section('ConsentRequests'); }
  return head('Apps & SSO', `<b>${num(n('AppRegistrations'))}</b> app registrations and their secrets, certificates and permissions. ${expiringItems(days).filter(e => /App|SAML/.test(e.k)).length} expire within ${days} days.`, `<button class="btn" data-go="#/tool/secret-expiry">${icon('tools', 15)} Secret expiry tool</button>`) + tabs('apps', T1, tab) + (tab === 'expiring' ? areaFindings('apps', 3) : '') + body;
});
route('app', name => {
  const a = Store.apps.get(String(name).toLowerCase());
  if (!a) return head('Not found', `No app called ${esc(name)} was in the last refresh.`, '', '<a href="#/apps">Apps &amp; SSO</a>');
  const v = [];
  a.creds.forEach(c => v.push([c.DaysLeft < 0 ? 'bad' : c.DaysLeft <= 30 ? 'warn' : 'good', 'key', `<b>${esc(c.Type)}${c.Description ? ' "' + esc(c.Description) + '"' : ''}</b> ${c.DaysLeft < 0 ? `expired ${-c.DaysLeft} days ago` : `expires in ${c.DaysLeft} days`} (${esc(shortDate(c.Expires))}).`]));
  if (a.saml) v.push([a.saml.DaysLeft < 0 ? 'bad' : a.saml.DaysLeft <= 30 ? 'warn' : 'good', 'lock', `<b>SAML signing certificate</b> ${a.saml.DaysLeft < 0 ? `expired ${-a.saml.DaysLeft} days ago. Sign-in to this app is failing.` : `expires in ${a.saml.DaysLeft} days.`}`]);
  a.consents.forEach(c => v.push([c.Risk === 'High' ? 'bad' : 'good', 'shield', `<b>${esc(c.Permission)} permissions on ${esc(c.Api)}:</b> ${esc(c.Scopes)}${c.Risk === 'High' ? ', which reach data across the organisation' : ''}.`]));
  if (a.dormant) v.push(['warn', 'clock', `<b>Dormant.</b> Last signed in ${esc(relDays(a.dormant.DaysSinceSignIn))} and ${esc(a.dormant.Holds)}. ${esc(a.dormant.Recommendation)}.`]);
  if (a.reg && !a.reg.Owners) v.push(['warn', 'user', '<b>No owner.</b> Nobody will notice when it breaks.']);
  const r = a.reg || {};
  return `<div class="crumbs"><a href="#/apps">Apps &amp; SSO</a>${icon('chev', 12)}<span>${esc(a.name)}</span></div>
    <div class="ent"><div class="av" style="background:${colourFor(a.name)}">${esc(initials(a.name))}</div><div><h1>${esc(a.name)}</h1><div class="sub">${a.reg ? 'App registration' : 'Enterprise app'}${r.Audience ? ' · ' + esc(r.Audience) : ''}</div><div class="tags">${a.saml ? '<span class="tag t-grey">SAML</span>' : ''}${a.consents.some(c => c.Risk === 'High') ? '<span class="tag t-red">High-risk permissions</span>' : ''}${a.dormant ? '<span class="tag t-amber">Dormant</span>' : ''}</div></div>
    <div class="actions"><button class="btn" data-host='${esc(JSON.stringify({ type: 'openPortal', kind: 'app', appId: r.AppId || (a.creds[0] || {}).AppId || (a.saml || {}).AppId || '', toast: 'Opens this app in the Entra admin centre' }))}'>${icon('ext', 15)} Entra admin centre</button></div></div>
    <div class="cols c-wide"><section class="panel"><div class="ph"><h2>What stands out</h2></div><div class="pb verdicts">${v.map(([k, ic, t]) => `<div class="verdict-row ${k}">${icon(ic, 16)}<div>${t}</div></div>`).join('') || `<div class="verdict-row good">${icon('check', 16)}<div>Nothing stands out about this app.</div></div>`}</div></section>
    <section class="panel"><div class="ph"><h2>Details</h2></div><div class="pb"><dl class="kv">${[['Application ID', r.AppId || (a.creds[0] || {}).AppId || (a.saml || {}).AppId], ['Owners', r.Owners !== undefined ? String(r.Owners) : ''], ['Credentials', r.Credentials !== undefined ? String(r.Credentials) : String(a.creds.length)], ['Last sign-in', r.DaysSinceSignIn !== undefined ? relDays(r.DaysSinceSignIn) : ''], ['Created', shortDate(r.Created)]].filter(x => x[1]).map(x => `<dt>${x[0]}</dt><dd class="${x[0] === 'Application ID' ? 'mono' : ''}">${esc(x[1])}</dd>`).join('')}</dl></div></section></div>` + relatedFindings(a.name);
});

// ---------------------------------------------------------------------------------------------
// Groups & Teams
// ---------------------------------------------------------------------------------------------
route('groups', () => {
  const gs = Store.rows('GroupSummary');
  return head('Groups & Teams', `<b>${num(n('Groups'))}</b> groups and <b>${num(n('TeamsList'))}</b> Teams. ${esc((Store.tile('Groups & Teams', 'Ownerless M365 groups') || {}).value || 0)} Microsoft 365 groups have no owner.`, '') +
    `<div class="mt">${kpiStrip([T('Groups & Teams', 'Groups'), T('Groups & Teams', 'Teams'), T('Groups & Teams', 'Ownerless M365 groups'), T('Collaboration', 'Public Teams'), T('Collaboration', 'Ownerless Teams')])}</div>
    <section class="panel mt"><div class="ph"><h2>By type</h2><span class="sub">Ownerless in red</span></div><div class="pb">${Chart.hbars(gs.map(g => ({ label: g.Type, segs: [{ v: g.Groups - g.Ownerless, c: 'var(--accent)' }, { v: g.Ownerless, c: 'var(--s-bad)' }], text: `${g.Groups} groups${g.Dynamic ? `, ${g.Dynamic} dynamic` : ''}` })), { lw: 140 })}</div></section>` +
    section('Groups', { desc: false, link: r => '#/group/' + encodeURIComponent(r.Name), cols: ['Name', 'Type', 'Team', 'Dynamic', 'Owners', 'Visibility', 'Source', 'Created'], fmt: { Owners: v => v === 0 ? '<span class="st bad"><i></i>None</span>' : num(v), Team: v => v ? 'Yes' : '' }, chips: [{ label: 'No owner', test: r => !r.Owners }, { label: 'Teams', test: r => r.Team }, { label: 'Dynamic', test: r => r.Dynamic }, { label: 'Public', test: r => r.Visibility === 'Public' }] }) + section('TeamsList', { title: 'Teams', fmt: { Owners: v => v === 0 ? '<span class="st bad"><i></i>None</span>' : num(v) } });
});
route('group', name => {
  const e = Store.groups.get(String(name).toLowerCase());
  if (!e) return head('Not found', `No group called ${esc(name)} was in the last refresh.`, '', '<a href="#/groups">Groups &amp; Teams</a>');
  const g = e.group, t = e.team; const caUse = ((Store.d.caModel || {}).Policies || []).filter(p => { const id = Object.entries((Store.d.caModel || {}).GroupNames || {}).find(([, v]) => v === g.Name); return id && ((p.IncGroups || []).includes(id[0]) || (p.ExcGroups || []).includes(id[0])); });
  const v = [];
  if (!g.Owners) v.push(['bad', 'user', '<b>No owner.</b> Nobody reviews who is in it.']);
  if (g.Visibility === 'Public') v.push(['warn', 'globe', '<b>Public.</b> Anyone in the organisation can join and read its files.']);
  if (g.Dynamic) v.push(['good', 'bolt', `<b>Dynamic membership:</b> <span class="mono">${esc(g.Rule)}</span>`]);
  if (caUse.length) v.push(['warn', 'shield', `<b>Used by Conditional Access:</b> ${esc(caUse.map(p => p.Name).join(', '))}. Changing its members changes who is protected.`]);
  if (t) v.push(['good', 'groups', `<b>Has a Team</b>, ${esc(String(t.Visibility).toLowerCase())}.`]);
  return `<div class="crumbs"><a href="#/groups">Groups &amp; Teams</a>${icon('chev', 12)}<span>${esc(g.Name)}</span></div>
    <div class="ent"><div class="av" style="background:${colourFor(g.Name)}">${icon('groups', 28)}</div><div><h1>${esc(g.Name)}</h1><div class="sub">${esc(g.Type)}${g.Mail ? ' · ' + esc(g.Mail) : ''}</div><div class="tags">${[g.Source, g.Dynamic ? 'Dynamic' : 'Assigned', g.Visibility].filter(Boolean).map(x => `<span class="tag t-grey">${esc(x)}</span>`).join('')}</div></div>${g.Dynamic ? `<div class="actions"><button class="btn" data-go="#/tool/dynamic-groups">${icon('tools', 15)} Test the rule</button></div>` : ''}</div>
    <div class="cols c-wide"><section class="panel"><div class="ph"><h2>What stands out</h2></div><div class="pb verdicts">${v.map(([k, ic, x]) => `<div class="verdict-row ${k}">${icon(ic, 16)}<div>${x}</div></div>`).join('') || `<div class="verdict-row good">${icon('check', 16)}<div>Nothing stands out about this group.</div></div>`}</div></section>
    <section class="panel"><div class="ph"><h2>Details</h2></div><div class="pb"><dl class="kv">${[['Owners', String(g.Owners)], ['Created', shortDate(g.Created)], ['Source', g.Source]].filter(x => x[1]).map(x => `<dt>${x[0]}</dt><dd>${esc(x[1])}</dd>`).join('')}</dl></div></section></div>` + relatedFindings(g.Name);
});

// ---------------------------------------------------------------------------------------------
// Data & sharing
// ---------------------------------------------------------------------------------------------
route('data', arg => {
  const tab = arg || 'sharing';
  const T1 = [{ id: 'sharing', label: 'Oversharing', n: n('SharingLinks') }, { id: 'copilot', label: 'Copilot readiness' }, { id: 'email', label: 'Email authentication', n: n('EmailAuth') }, { id: 'mail', label: 'Mail and mailboxes' }, { id: 'storage', label: 'Storage' }, { id: 'labels', label: 'Labels and DLP', n: n('Labels') }, { id: 'exchange', label: 'Exchange', n: Store.has('ExoSummary') ? null : undefined }];
  let body = '';
  if (tab === 'sharing') {
    const sites = Store.rows('OversharingSites').slice().sort((a, b) => (b.AnyoneLinks * 3 + b.OrgLinks) - (a.AnyoneLinks * 3 + a.OrgLinks)).slice(0, 10);
    body = `<div class="mt">${kpiStrip([T('Collaboration', 'External sharing'), T('Collaboration', 'Anyone links'), { label: 'Organisation-wide links', value: num(Store.rows('SharingLinks').filter(l => l.Scope !== 'Anyone').length), detail: 'anyone in the company can open', state: 'warn' }, { label: 'On sensitive sites', value: num(Store.rows('SharingLinks').filter(l => l.Sensitive).length), detail: 'links on sites marked sensitive', state: 'bad' }])}</div>
      <section class="panel mt"><div class="ph"><h2>Which sites overshare</h2><span class="sub">Anyone links in red, organisation-wide in amber</span></div><div class="pb">${Chart.hbars(sites.map(s => ({ label: s.Site + (s.Sensitive ? '  ·  sensitive' : ''), segs: [{ v: s.AnyoneLinks, c: 'var(--s-bad)' }, { v: s.OrgLinks, c: 'var(--s-warn)' }], text: `${s.AnyoneLinks + s.OrgLinks} links` })), { lw: 220 })}</div></section>` +
      section('SharingLinks', { chips: [{ label: 'Anyone', test: r => r.Scope === 'Anyone' }, { label: 'Can edit', test: r => r.Access === 'Edit' }, { label: 'No expiry', test: r => !r.Expires }, { label: 'Sensitive sites', test: r => r.Sensitive }], fmt: { Scope: v => v === 'Anyone' ? '<span class="tag t-red">Anyone</span>' : '<span class="tag t-amber">Organisation</span>', Sensitive: v => v ? '<span class="tag t-red">Sensitive</span>' : '', Expires: v => v ? esc(v) : '<span class="st warn"><i></i>Never</span>' } }) + section('SharingSettings');
  } else if (tab === 'copilot') {
    const f = Store.rows('CopilotReadiness'); const t = Store.tile('Usage & Storage', 'Copilot readiness'); const score = t ? parseInt(t.value) : null;
    body = `<div class="cols c-wide mt"><section class="panel"><div class="ph"><h2>Is the tenant ready for Copilot?</h2><span class="sub">Copilot can find anything a person can open, so oversharing comes first</span></div><div class="pb">${f.map(x => `<div class="ce-area" style="grid-template-columns:200px minmax(0,1fr) 90px;padding:11px 0"><div><b style="font-weight:600">${esc(x.Factor)}</b><div class="faint" style="font-size:12px">${x.Weight}% of the score</div></div><div><div class="faint" style="font-size:12.5px;margin-bottom:6px">${esc(x.Detail)}</div><div class="stack"><i style="width:${x.Score}%;background:${x.Score >= 80 ? 'var(--s-good)' : x.Score >= 50 ? 'var(--s-warn)' : 'var(--s-bad)'}"></i></div></div><div style="text-align:right">${statusDot(x.Status)}</div></div>`).join('')}</div></section>
      <section class="panel"><div class="ph"><h2>Readiness</h2></div><div class="pb" style="display:grid;place-items:center;padding:24px">${Chart.ring(score, healthColour(score || 0), 150, 'Copilot readiness')}<div class="faint" style="margin-top:12px;text-align:center;font-size:13px">${esc(t ? t.detail : '')}</div></div></section></div>
      <section class="panel mt"><div class="ph"><h2>Adoption by department</h2><span class="sub">Licensed people who used Copilot in the last 30 days</span></div><div class="pb">${Chart.hbars(Store.rows('CopilotDept').map(c => ({ label: c.Department, v: c.Percent, text: `${c.Active30d} of ${c.Licensed}`, colour: c.Percent >= 70 ? 'var(--s-good)' : c.Percent >= 40 ? 'var(--s-warn)' : 'var(--s-bad)' })), { lw: 140, max: 100 })}</div></section>` + section('CopilotInactive', { link: userLink });
  } else if (tab === 'email') {
    const ea = Store.rows('EmailAuth');
    body = `<div class="cols c3 mt">${ea.map(d => `<section class="panel"><div class="ph"><h2 style="font-family:var(--mono);font-size:13px">${esc(d.Domain)}</h2><span class="more">${statusDot(d.Status)}</span></div><div class="pb"><dl class="kv" style="grid-template-columns:60px 1fr"><dt>SPF</dt><dd>${statusDot(/fail|-all/i.test(d.SPF) ? 'ok' : /missing/i.test(d.SPF) ? 'missing' : 'warning', d.SPF)}</dd><dt>DKIM</dt><dd>${statusDot(/managed|enabled|ok/i.test(d.DKIM) ? 'ok' : 'missing', d.DKIM)}</dd><dt>DMARC</dt><dd>${statusDot(/reject|quarantine/i.test(d.DMARC) ? 'ok' : /missing/i.test(d.DMARC) ? 'missing' : 'warning', d.DMARC)}</dd></dl>${d.Fix ? `<div class="callout amber" style="margin-top:12px">${icon('fix', 15)}<div>${esc(d.Fix)}</div></div>` : ''}${d.DmarcRecord ? `<pre class="code" style="margin-top:10px">${esc(d.DmarcRecord)}</pre>` : ''}</div></section>`).join('')}</div>` + section('EmailAuth', { title: 'All domains', cols: ['Domain', 'SPF', 'DKIM', 'DMARC', 'Reports', 'Status'] });
  } else if (tab === 'exchange') { body = exchangeView(); }
  else if (tab === 'mail') { body = section('Forwarding', { link: userLink }) + section('SharedLicensed') + section('MailboxNoArchive', { link: userLink }); }
  else if (tab === 'storage') {
    const sp = Store.rows('SharePoint').slice().sort((a, b) => b.StorageGB - a.StorageGB).slice(0, 10);
    body = `<div class="mt">${kpiStrip([T('Usage & Storage', 'SharePoint storage'), T('Usage & Storage', 'OneDrive storage'), T('Usage & Storage', 'Mailbox storage'), T('Collaboration', 'Mailboxes near quota')])}</div><section class="panel mt"><div class="ph"><h2>Largest sites</h2><span class="sub">Inactive for a year in amber</span></div><div class="pb">${Chart.hbars(sp.map(s => ({ label: s.Site.replace(/^https?:\/\/[^/]+\/sites\//, ''), v: s.StorageGB, text: `${num(Math.round(s.StorageGB))} GB`, colour: s.DaysInactive > 365 ? 'var(--s-warn)' : 'var(--accent)' })), { lw: 180 })}</div></section>` + section('SharePoint', { chips: [{ label: 'Inactive a year', test: r => r.DaysInactive > 365 }] }) + section('Mailboxes', { link: userLink }) + section('OneDrive', { link: userLink }) + section('UsageServices');
  } else { body = section('Labels') + section('DlpAlerts'); }
  return head('Data & sharing', `What can be reached, by whom, and from where. <b>${num(Store.rows('SharingLinks').filter(l => l.Scope === 'Anyone').length)}</b> Anyone links need no sign-in at all.`, `<button class="btn" data-go="#/tool/email-security">${icon('tools', 15)} Email security tool</button>`) + tabs('data', T1, tab) + (tab === 'sharing' ? areaFindings('data', 4) : '') + body;
});

// ---------------------------------------------------------------------------------------------
// Licences & cost
// ---------------------------------------------------------------------------------------------
route('licences', arg => {
  const tab = arg || 'subs';
  const L = Store.rows('Licences'), R = Store.rows('Renewals');
  const T1 = [{ id: 'subs', label: 'Subscriptions', n: L.length }, { id: 'renewals', label: 'Renewal calendar', n: R.length }, { id: 'waste', label: 'Waste' }];
  let body = '';
  if (tab === 'subs') {
    body = `<div class="mt">${kpiStrip([T('Licences', 'Potential savings', { metric: 'MonthlyWaste', lowerIsBetter: true }), T('Licences', 'Paid licences used'), T('Licences', 'Licence waste', { metric: 'LicenceWaste', lowerIsBetter: true }), T('Licences', 'Renewals in 30 days')])}</div>
      <section class="panel mt"><div class="ph"><h2>Used, wasted and spare</h2><span class="sub">Assigned to active people in blue, on disabled or inactive accounts in amber, unassigned in grey</span></div><div class="pb">${Chart.hbars(L.filter(l => l.Purchased > 0 && l.Purchased < 100000).sort((a, b) => b.Purchased - a.Purchased).map(l => { const waste = (l.OnDisabledUsers || 0) + (l.InactiveAssigned || 0); return { label: l.Licence, segs: [{ v: Math.max(0, l.Assigned - waste), c: 'var(--accent)' }, { v: waste, c: 'var(--s-warn)' }, { v: Math.max(0, l.Available), c: 'var(--line-strong)' }], text: `${num(l.Assigned)} of ${num(l.Purchased)}` }; }), { lw: 220 })}</div></section>` + areaFindings('licences', 4) + section('Licences', { cols: Object.keys(L[0] || {}).filter(c => !/SkuPartNumber|AppliesTo/.test(c)) });
  } else if (tab === 'renewals') {
    const now = new Date(); const months = [0, 1, 2].map(k => new Date(now.getFullYear(), now.getMonth() + k, 1));
    const cal = m => { const key = `${m.getFullYear()}-${String(m.getMonth() + 1).padStart(2, '0')}`; const ev = R.filter(r => String(r.Date || '').startsWith(key)).sort((a, b) => a.Date.localeCompare(b.Date)); return `<section class="panel"><div class="ph"><h2>${m.toLocaleDateString('en-GB', { month: 'long', year: 'numeric' })}</h2><span class="sub">${plural(ev.length, 'date')}</span></div><div class="pb"><ul class="agenda">${ev.map(e => { const dt = new Date(e.Date); return `<li><div class="day"><b>${dt.getDate()}</b><span>${dt.toLocaleDateString('en-GB', { weekday: 'short' })}</span></div><div style="min-width:0"><div class="t1">${esc(e.Subscription)}</div><div class="t2">${esc(e.Note)} · ${num(e.Licences)} licences</div></div>${e.Trial ? '<span class="tag t-amber">Trial</span>' : statusDot(e.Status === 'Enabled' ? 'ok' : 'warning', e.Status === 'Enabled' ? 'Renews' : e.Status)}</li>`; }).join('') || '<div class="empty">Nothing renews or ends this month</div>'}</ul></div></section>`; };
    body = `<div class="cols c3 mt">${months.map(cal).join('')}</div>` + section('Renewals', { sort: 'DaysLeft', dir: 1, fmt: { Trial: v => v ? '<span class="tag t-amber">Trial</span>' : '' } });
  } else {
    body = section('Licences', { title: 'Where the waste is', cols: ['Licence', 'Assigned', 'OnDisabledUsers', 'InactiveAssigned', 'Available', 'UsedPercent'], sort: 'OnDisabledUsers', dir: -1, labels: { OnDisabledUsers: 'On disabled accounts', InactiveAssigned: 'On inactive accounts' } }) + section('Users', { title: 'Licensed but disabled or inactive', desc: false, rows: Store.rows('Users').filter(r => r.Licences && (!r.Enabled || r.DaysSinceSignIn === null || r.DaysSinceSignIn > ((Store.d.settings || {}).inactiveDays || 90))), link: userLink, cols: ['Name', 'UPN', 'Enabled', 'LicenceNames', 'DaysSinceSignIn'], labels: { LicenceNames: 'Licences', DaysSinceSignIn: 'Last sign-in' }, fmt: { DaysSinceSignIn: v => v === null ? '<span class="faint">never</span>' : relDays(v), Enabled: v => v ? 'Yes' : '<span class="st bad"><i></i>Disabled</span>' }, chips: [{ label: 'Disabled', test: r => !r.Enabled }] });
  }
  const save = Store.tile('Licences', 'Potential savings');
  return head('Licences & cost', `${save ? `About <b>${esc(save.value)}</b> could be saved on unused licences. ` : ''}${R.filter(r => r.DaysLeft !== null && r.DaysLeft <= 30).length} subscriptions renew or end in the next 30 days.`, `<button class="btn" data-go="#/tool/skus">${icon('tools', 15)} Licence planner</button>`) + tabs('licences', T1, tab) + body;
});

// ---------------------------------------------------------------------------------------------
// Azure & servers
// ---------------------------------------------------------------------------------------------
route('azure', arg => {
  const tab = arg || 'overview';
  const az = Store.page.Azure;
  if (!Store.azure() || (az && az.needsConnect)) {
    const busy = Store.d.azureBusy;
    return head('Azure & servers', 'Subscriptions, cost, Advisor, backups, exposure and Arc-enabled servers.', '') + `<section class="panel mt"><div class="pb" style="padding:44px;text-align:center"><div class="logo big" style="margin-bottom:18px">${icon('azure', 38)}</div><h2 style="margin:0 0 6px;font-size:18px">${busy ? 'Reading your Azure subscriptions' : 'Connect Azure to see this'}</h2><p class="faint" style="max-width:520px;margin:0 auto 18px">${busy ? 'This takes a minute or two for a large estate. The rest of AEV works while it runs.' : 'AEV signs in to Azure Resource Manager with Reader access. It reads cost, Advisor, Backup, Key Vault expiry, Policy, NSG exposure and Arc servers, and changes nothing.'}</p>${busy ? '<div class="progress-track"><i style="width:45%"></i></div>' : `<button class="btn primary lg" data-host='{"type":"connectAzure","toast":"Signing in to Azure"}'>${icon('azure', 18)} Connect Azure</button>`}</div></section>`;
  }
  const T1 = [{ id: 'overview', label: 'Overview' }, { id: 'cost', label: 'Cost and Advisor', n: n('AzAdvisor') }, { id: 'exposure', label: 'Exposure', n: n('AzExposure') + n('AzPublicVms') }, { id: 'backup', label: 'Backup', n: Store.rows('AzBackup').filter(b => !b.Protected).length }, { id: 'keyvault', label: 'Key Vault', n: n('AzKeyVaults') }, { id: 'governance', label: 'Tags and policy', n: n('AzUntagged') }, { id: 'servers', label: 'Arc servers', n: n('ArcServers') }, { id: 'patching', label: 'Patching', n: n('ArcNoSchedule') }];
  let body = '';
  const subs = Store.rows('AzSubscriptions'); const cur = (subs.find(s => s.Currency) || {}).Currency || 'GBP';
  if (tab === 'overview') {
    const tiles = (az.tiles || []);
    const pick = t => kpiFromTile(tiles.find(x => x.title === t));
    body = `<div class="mt">${kpiStrip([pick('Month-to-date cost'), pick('Forecast this month'), pick('Advisor savings'), pick('Defender for Cloud'), pick('Backup coverage'), pick('Internet-exposed management')])}</div>
      <div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Subscriptions</h2></div><div class="pb"><ul class="rows">${subs.map(s => `<li><span class="ico">${icon('azure', 15)}</span><div style="min-width:0"><div class="t1">${esc(s.Subscription)}</div><div class="t2">Defender for Cloud ${s.DefenderScore ?? '-'}%</div></div><span class="r"><b class="tnum">${money(s.CostMonthToDate, s.Currency || cur)}</b><span class="faint" style="font-size:12px">this month</span></span></li>`).join('')}</ul></div></section>
      <section class="panel"><div class="ph"><h2>What runs where</h2><span class="sub">Resources by type</span></div><div class="pb">${Chart.hbars(Store.rows('AzTypes').slice(0, 8).map(t => ({ label: t.ResourceType.replace(/^microsoft\./, ''), v: t.Count })), { lw: 220 })}</div></section></div>` + areaFindings('azure', 5);
  } else if (tab === 'cost') {
    const months = Store.rows('AzCostMonths');
    const thisMonth = new Date().toISOString().slice(0, 7); const fc = Store.rows('AzCostTrend').reduce((a, r) => a + (+r.ForecastThisMonth || 0), 0);
    const pts = months.map(m => ({ date: m.Month + '-01', v: m.Month === thisMonth && fc ? fc : m.Cost }));
    body = (months.length ? `<section class="panel mt"><div class="ph"><h2>Cost by month</h2><span class="sub">All subscriptions${months.some(m => m.Month === thisMonth) && fc ? '. This month is the forecast, the dashed line marks today' : ''}</span></div><div class="pb">${Chart.line([{ name: 'Cost', colour: 'var(--accent)', pts }], { area: true, fmt: v => money(v, cur), h: 220, w: 900, mark: months.some(m => m.Month === thisMonth) ? pts.length - 1 : null })}</div></section>` : '') + section('AzCostTrend') + section('AzAdvisor', { chips: [{ label: 'Cost', test: r => r.Category === 'Cost' }, { label: 'Security', test: r => r.Category === 'Security' }, { label: 'High impact', test: r => r.Severity === 'High' }], fmt: { AnnualSavings: (v, r) => v ? money(v, r.Currency) + '/yr' : '' } }) + section('AzDisks') + section('AzPips') + section('AzCommitments');
  } else if (tab === 'exposure') { body = section('AzExposure') + section('AzPublicVms') + section('AzVms', { chips: [{ label: 'Stopped, still billed', test: r => r.Power === 'stopped' }, { label: 'Deallocated', test: r => r.Power === 'deallocated' }] }); }
  else if (tab === 'backup') { body = section('AzBackup', { chips: [{ label: 'Not protected', test: r => !r.Protected }, { label: 'Last backup failed', test: r => r.Protected && r.LastStatus !== 'Completed' }], fmt: { Protected: v => v ? 'Yes' : '<span class="st bad"><i></i>No</span>' } }) + section('AzBackupOther'); }
  else if (tab === 'keyvault') { body = section('AzKeyVaults', { fmt: { PurgeProtection: v => v ? 'Yes' : '<span class="st warn"><i></i>Off</span>' } }) + section('AzKeyVaultItems', { sort: 'DaysLeft', dir: 1 }); }
  else if (tab === 'governance') { body = section('AzTagSummary') + section('AzPolicy') + section('AzUntagged'); }
  else if (tab === 'servers') {
    const srv = Store.rows('ArcServers'); const st = {}; srv.forEach(s => st[s.Status] = (st[s.Status] || 0) + 1);
    const sp = Store.page.Servers || { tiles: [] }; const pick = t => kpiFromTile((sp.tiles || []).find(x => x.title === t));
    body = `<div class="mt">${kpiStrip([pick('Arc servers'), pick('Missing critical updates'), pick('Out of support'), pick('Server 2016 ESU'), pick('Defender extension'), pick('SQL out of support')])}</div>` + section('ArcServers', { chips: [{ label: 'Disconnected', test: r => r.Status !== 'Connected' }, { label: 'Critical updates missing', test: r => r.Critical > 0 }, { label: 'Reboot pending', test: r => r.RebootPending }, { label: 'Out of support', test: r => /out of support|ended/i.test(r.Support || '') }] }) + section('ArcSql') + section('ArcExtFail');
  } else { body = section('ArcNoSchedule') + section('ArcPatchNever') + section('ArcSchedules') + section('ArcPatchSummary', { chips: [{ label: 'Last run failed', test: r => r.LastStatus === 'Failed' }] }) + section('ArcPatchRuns'); }
  const mtd = (az.tiles || []).find(t => t.title === 'Month-to-date cost');
  return head('Azure & servers', `<b>${num(subs.length)}</b> subscriptions and <b>${num(n('ArcServers'))}</b> Arc servers. ${mtd ? `Spend so far this month: <b>${esc(tidyMoney(mtd.value))}</b>.` : ''}`, `<button class="btn" data-host='{"type":"connectAzure","toast":"Refreshing Azure"}'>${icon('refresh', 15)} Refresh Azure</button>`) + tabs('azure', T1, tab) + body;
});

// ---------------------------------------------------------------------------------------------
// Tenant & health
// ---------------------------------------------------------------------------------------------
route('tenant', arg => {
  const tab = arg || 'health';
  const T1 = [{ id: 'health', label: 'Service health', n: n('ServiceIssues') }, { id: 'messages', label: 'Message centre', n: n('MessageCentre') }, { id: 'tenant', label: 'Tenant and domains' }];
  let body = '';
  if (tab === 'health') {
    const svc = Store.rows('ServiceHealth');
    body = `<section class="panel mt"><div class="ph"><h2>Microsoft 365 services</h2><span class="sub">${svc.filter(s => !s.Healthy).length} not fully healthy</span></div><div class="pb"><div class="svc">${svc.map(s => `<div class="${s.Healthy ? '' : /Interruption/.test(s.Status) ? 'bad' : 'warn'}"><span class="sd ${s.Healthy ? 'good' : /Interruption/.test(s.Status) ? 'bad' : 'warn'}"></span>${esc(s.Service)}<small>${s.Healthy ? 'Healthy' : esc(s.Status.replace('Service ', ''))}</small></div>`).join('')}</div></div></section>
      <section class="panel mt"><div class="ph"><h2>Open incidents and advisories</h2></div><div class="pb"><ul class="rows">${Store.rows('ServiceIssues').map(i => `<li><span class="ico ${i.Type === 'Incident' ? 'red' : 'amber'}">${icon('alert', 15)}</span><div style="min-width:0"><div class="t1">${esc(i.Title)}</div><div class="t2">${esc(i.Service)} · ${esc(i.Id)} · since ${esc(i.Started)}</div></div><span class="r">${statusDot(i.Status)}</span></li>`).join('') || '<div class="empty">No open incidents</div>'}</ul></div></section>` + areaFindings('tenant', 3);
  } else if (tab === 'messages') {
    body = section('MessageCentre', { sort: 'DaysUntilAction', dir: 1, chips: [{ label: 'Major changes', test: r => r.MajorChange }, { label: 'Action in 30 days', test: r => r.DaysUntilAction !== null && r.DaysUntilAction <= 30 }], fmt: { MajorChange: v => v ? '<span class="tag t-amber">Major</span>' : '', DaysUntilAction: v => v === null || v === undefined ? '' : `<span class="tag t-${v <= 14 ? 'red' : v <= 30 ? 'amber' : 'grey'}">${v} days</span>` }, labels: { DaysUntilAction: 'Act within' } });
  } else {
    const info = Store.rows('TenantInfo');
    body = `<div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Organisation</h2></div><div class="pb"><dl class="kv" style="grid-template-columns:170px 1fr">${info.map(r => `<dt>${esc(r.Setting)}</dt><dd>${esc(r.Value)}</dd>`).join('')}</dl></div></section><section class="panel"><div class="ph"><h2>Domains</h2></div><div class="pb"><ul class="rows">${Store.rows('Domains').map(d => `<li><span class="ico">${icon('globe', 15)}</span><div><div class="t1 mono">${esc(d.Domain)}</div><div class="t2">${esc(d.Authentication)} · ${esc(d.Services)}</div></div><span class="r">${d.Default ? '<span class="tag t-accent">Default</span>' : ''}${d.Verified ? '' : '<span class="tag t-red">Unverified</span>'}</span></li>`).join('')}</ul></div></section></div>` + section('DataGaps', { title: 'What AEV could not read', empty: 'AEV read everything it asked for' });
  }
  return head('Tenant & health', `${esc(Store.d.tenant.name)} · <span class="mono">${esc(Store.d.tenant.domain)}</span>. ${Store.rows('ServiceHealth').filter(s => !s.Healthy).length ? `<b>${Store.rows('ServiceHealth').filter(s => !s.Healthy).length}</b> Microsoft 365 services are not fully healthy right now.` : 'Every Microsoft 365 service is healthy.'}`, '') + tabs('tenant', T1, tab) + body;
});
