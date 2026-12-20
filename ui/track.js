/* AEV 2.0 pages, part 4: Changes, Frameworks, Reports, Tenants, Permissions and Settings. */
'use strict';

// ---------------------------------------------------------------------------------------------
// Changes and trends
// ---------------------------------------------------------------------------------------------
route('changes', () => {
  const ch = Store.rows('Changes'); const hist = Store.d.history || [];
  const groups = [['Worse', 'Got worse', 'bad'], ['Review', 'Worth a look', 'warn'], ['Better', 'Got better', 'good']];
  const line = (k, nm, c) => ({ name: nm, colour: c, pts: Store.metric(k) });
  return head('Changes', `${hist.length > 1 ? `Compared with the refresh on ${esc(fmtWhen(hist[hist.length - 2].Date))}. ` : ''}<b>${ch.filter(c => c.Impact === 'Worse').length}</b> things got worse and <b>${ch.filter(c => c.Impact === 'Better').length}</b> got better.`, refreshBtn()) +
    `<div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Health score</h2><span class="sub">${plural(hist.length, 'refresh', 'refreshes')} kept</span></div><div class="pb">${Chart.line([line('HealthScore', 'Health score', 'var(--accent)')], { min: 0, max: 100, area: true, h: 190 })}</div></section>
    <section class="panel"><div class="ph"><h2>Security posture</h2><span class="sub">Percent</span></div><div class="pb">${Chart.line([line('SecureScorePct', 'Secure Score', 'var(--accent)'), line('MfaPct', 'MFA registered', '#0E8C9C'), line('DeviceCompliancePct', 'Device compliance', '#6D4BD2')], { h: 190 })}</div></section></div>` +
    `<div class="cols c3 mt">${groups.map(([k, label, dot]) => { const xs = ch.filter(c => c.Impact === k); return `<section class="panel changes"><div class="ph"><h2>${label}</h2><span class="sub">${xs.length}</span></div><ul>${xs.map(c => `<li><span class="sd ${dot}"></span><div style="min-width:0"><div>${esc(c.Change)}${c.From !== '' && c.From !== null && c.From !== undefined && c.To !== '' ? ` <span class="faint">${esc(c.From)} to ${esc(c.To)}</span>` : ''}</div><div class="x">${esc(c.Detail || '')}</div></div><span class="ar">${esc(c.Area)}</span></li>`).join('') || '<div class="empty">Nothing</div>'}</ul></section>`; }).join('')}</div>` +
    section('Changes', { title: 'Every change', rows: ch, desc: false });
});

// ---------------------------------------------------------------------------------------------
// Frameworks: CIS, Cyber Essentials, CISA SCuBA and Zero Trust pillars
// ---------------------------------------------------------------------------------------------
route('frameworks', arg => {
  const tab = arg || 'ce';
  const fw = Store.rows('Frameworks'); const zt = Store.rows('ZeroTrust');
  const ring = (r, go) => `<div class="fw" data-go="${go}">${Chart.ring(r.Score, healthColour(r.Score), 64, r.Framework)}<div><h3>${esc(r.Framework)}</h3><div class="s">${r.Pass} pass, ${r.Fail} fail${r.Review ? `, ${r.Review} to review` : ''}</div>${Chart.stack([{ v: r.Pass, c: 'var(--s-good)' }, { v: r.Review || 0, c: 'var(--s-warn)' }, { v: r.Fail, c: 'var(--s-bad)' }])}</div></div>`;
  const goFor = nm => /Cyber/.test(nm) ? '#/frameworks/ce' : /SCuBA|CISA/.test(nm) ? '#/frameworks/scuba' : /Zero/.test(nm) ? '#/frameworks/zt' : '#/frameworks/cis';
  const T1 = [{ id: 'ce', label: 'Cyber Essentials', n: n('CyberEssentials') }, { id: 'cis', label: 'CIS benchmark', n: n('Cis') }, { id: 'scuba', label: 'CISA SCuBA', n: n('Scuba') }, { id: 'zt', label: 'Zero Trust', n: zt.length }, { id: 'custom', label: 'Custom checks', n: n('Plugins') }];
  let body = '';
  const res = r => statusDot(r === 'Pass' ? 'pass' : r === 'Fail' ? 'fail' : r === 'Not assessed' ? 'na' : 'review', r);
  if (tab === 'ce') {
    const ce = Store.rows('CyberEssentials'); const areas = [...new Set(ce.map(r => r.Area))];
    const cl = r => r.Result === 'Pass' ? 'var(--s-good)' : r.Result === 'Fail' ? 'var(--s-bad)' : r.Result === 'Not assessed' ? 'var(--line)' : 'var(--s-warn)';
    body = `<section class="panel mt"><div class="ph"><h2>The five Cyber Essentials controls</h2><span class="sub">Each square is one requirement AEV can check</span></div><div style="padding:4px 0 8px">${areas.map(a => { const rs = ce.filter(r => r.Area === a); const p = rs.filter(r => r.Result === 'Pass').length; return `<div class="ce-area"><b style="font-weight:600">${esc(a)}</b><div class="ce-cells">${rs.map(r => `<i style="background:${cl(r)}" title="${esc(r.Requirement)}: ${esc(r.Result)}"></i>`).join('')}</div><span class="faint" style="font-size:12.5px;text-align:right">${p} of ${rs.length} pass</span></div>`; }).join('')}</div></section>
      <div class="callout mt">${icon('info', 16)}<div>Cyber Essentials is a self-assessment backed by IASME. AEV checks what Microsoft 365 and Azure can show; firewalls and on-site kit still need your own evidence.</div></div>` + section('CyberEssentials', { fmt: { Result: res }, chips: [{ label: 'Failing', test: r => r.Result === 'Fail' }, { label: 'Not assessed', test: r => r.Result === 'Not assessed' }] });
  } else if (tab === 'cis') { body = section('Cis', { fmt: { Result: res }, chips: [{ label: 'Failing', test: r => r.Result === 'Fail' }, { label: 'Level 1', test: r => r.Level === 'L1' }] }); }
  else if (tab === 'scuba') { body = section('Scuba', { fmt: { Result: res }, chips: [{ label: 'Failing', test: r => r.Result === 'Fail' }] }); }
  else if (tab === 'zt') { body = `<section class="panel mt"><div class="ph"><h2>Zero Trust pillars</h2><span class="sub">Scored on the open issues in each pillar</span></div><div class="pb">${Chart.hbars(zt.filter(z => z.Pillar !== 'Summary').map(z => ({ label: z.Pillar, v: z.Score, text: `${z.Score} · ${z.High} high, ${z.Medium} medium`, colour: healthColour(z.Score) })), { lw: 170, max: 100 })}</div></section>` + section('ZeroTrust'); }
  else { body = `<section class="panel mt"><div class="pb" style="display:flex;gap:16px;align-items:center"><span class="ico" style="width:40px;height:40px">${icon('code', 20)}</span><div style="flex:1"><b>Add your own checks</b><div class="faint" style="font-size:13px">Drop a PowerShell file in the custom checks folder. Each check gets the collected data and returns findings that show up in the Fix list and reports.</div></div><button class="btn" data-host='{"type":"customChecks","toast":"Opens the custom checks folder"}'>${icon('ext', 15)} Open the folder</button></div></section>` + section('Plugins', { empty: 'No custom checks yet' }); }
  return head('Frameworks', 'How the tenant measures up against the standards auditors and insurers ask about.', `<button class="btn" data-host='{"type":"export","kind":"EvidencePack","toast":"Building the evidence pack"}'>${icon('pkg', 16)} Evidence pack</button>`) +
    `<section class="panel"><div class="fw-row">${fw.map(r => ring(r, goFor(r.Framework))).join('')}</div></section>` + tabs('frameworks', T1, tab) + body;
});

// ---------------------------------------------------------------------------------------------
// Reports
// ---------------------------------------------------------------------------------------------
route('reports', () => {
  const R = [
    ['Pdf', 'pdf', 'Executive report', 'A short PDF for leadership: the score, the trend, the five things that matter and what they cost.'],
    ['Board', 'board', 'Board one-pager', 'One page, plain English, no jargon. For the board pack or the insurer.'],
    ['Html', 'report', 'Full report', 'Everything AEV collected as a single web page you can email or archive.'],
    ['Xlsx', 'table', 'Excel workbook', 'Every table on its own sheet, ready to filter and pivot.'],
    ['EvidencePack', 'pkg', 'Evidence pack', 'Cyber Essentials evidence as a PDF: each control area with its result and what AEV found.'],
    ['Credentials', 'key', 'Expiry report', 'Every certificate, secret and token that expires in the next 90 days, with owners.'],
    ['Json', 'json', 'JSON export', 'The stable aev-export schema, for Power BI, scripts or another tool.'],
    ['Md', 'md', 'Markdown summary', 'A summary you can paste into a ticket, a wiki or a Teams post.']];
  const sch = Store.d.schedules || [];
  return head('Reports', `Everything is built on this PC from the last refresh. Nothing is uploaded anywhere.`, '') +
    `<div class="cols c4 mt">${R.map(([k, ic, t, d]) => `<section class="panel report"><span class="ri">${icon(ic, 20)}</span><div><h3>${t}</h3><p>${d}</p><button class="btn sm" data-host='${esc(JSON.stringify({ type: 'export', kind: k, toast: `Building the ${t.toLowerCase()}` }))}'>${icon('export', 14)} Create</button></div></section>`).join('')}</div>
    <div class="sec-title"><h2>Scheduled reports</h2><span class="sub">Run by Windows Task Scheduler, even when AEV is closed</span></div>
    <section class="panel">${sch.length ? `<div class="pb"><ul class="rows">${sch.map(s => `<li><span class="ico">${icon('calendar', 15)}</span><div style="min-width:0"><div class="t1">${esc(s.name)}</div><div class="t2">${s.next ? 'Next run ' + esc(fmtWhen(s.next)) : 'No next run'}${s.last ? ' · last ran ' + esc(fmtWhen(s.last)) + (s.result ? ` with code ${esc(s.result)}` : '') : ''}</div></div><span class="r">${statusDot(s.state === 'Ready' ? 'ready' : s.state === 'Disabled' ? 'off' : 'warning', s.state)}</span></li>`).join('')}</ul></div>` : `<div class="pb" style="display:flex;gap:16px;align-items:center;padding:20px 18px"><span class="ico" style="width:40px;height:40px">${icon('calendar', 20)}</span><div style="flex:1"><b>No scheduled reports yet</b><div class="faint" style="font-size:13px">Send the executive report every Monday morning, or a weekly JSON export to a shared folder for Power BI.</div></div><button class="btn primary" data-host='{"type":"scheduleWizard","toast":"Opens the schedule wizard"}'>${icon('plus', 15)} Schedule a report</button></div>`}</section>
    <div class="sec-title"><h2>Alerts</h2><span class="sub">After each scheduled refresh</span></div>
    <section class="panel"><div class="pb" style="display:flex;gap:16px;align-items:center"><span class="ico" style="width:40px;height:40px">${icon('bell', 20)}</span><div style="flex:1"><b>${(Store.d.settings && Store.d.settings.webhooks && Object.values(Store.d.settings.webhooks).some(Boolean)) ? 'Alerts go to ' + Object.entries(Store.d.settings.webhooks).filter(x => x[1]).map(x => ({ teams: 'Teams', slack: 'Slack', generic: 'a webhook' })[x[0]]).join(' and ') : 'Send alerts to Teams or Slack'}</b><div class="faint" style="font-size:13px">When the score drops, a new Global Admin appears, mail starts forwarding outside or something new goes high priority.</div></div><button class="btn" data-go="#/settings">${icon('settings', 15)} Alert settings</button></div></section>`;
});

// ---------------------------------------------------------------------------------------------
// Tenants (portfolio). Real data from the host; the demo builds four sister tenants like the classic one.
// ---------------------------------------------------------------------------------------------
function portfolioRows() {
  let p = Store.d.portfolio;
  if ((!p || !p.length) && Store.d.demo) {
    const cur = (Store.d.history || []).slice(-1)[0] || { Metrics: {} }; const h = liveHealth();
    const base = Object.assign({}, cur.Metrics, { HealthScore: h.score, HighFindings: h.high, MediumFindings: h.medium });
    const mk = (nm, d) => { const m = {}; for (const [k, v] of Object.entries(base)) m[k] = v === null || isNaN(v) ? v : /Pct$/.test(k) ? Math.max(5, Math.min(100, Math.round((+v + d * .6) * 10) / 10)) : k === 'HealthScore' ? Math.max(5, Math.min(100, +v + d)) : /Findings|Admins|Waste|Risky|Alerts|NonCompliant/.test(k) ? Math.max(0, Math.round(+v * (1 - d / 40))) : v; return { name: nm, current: false, metrics: m, series: Store.metric('HealthScore').map((x, i) => Math.max(5, Math.min(100, +x.v + d + ((i * 7) % 5) - 2))) }; };
    p = [{ name: Store.d.tenant.name, current: true, metrics: base, series: Store.metric('HealthScore').map(x => +x.v) }, mk('Harbourline Asia Pacific', 9), mk('Harbourline Europe', -6), mk('Northgate Chambers (acquired)', -19), mk('Harbourline Ventures', 4)];
  }
  return p || [];
}
route('portfolio', () => {
  const P = portfolioRows();
  const rows = P.map(t => { const m = t.metrics || {}; return { Tenant: t.name, Health: m.HealthScore, High: m.HighFindings, 'Secure Score': m.SecureScorePct, MFA: m.MfaPct, Compliance: m.DeviceCompliancePct, 'Global Admins': m.GlobalAdmins, 'Monthly waste': m.MonthlyWaste, _cur: t.current, _series: t.series }; });
  return head('Tenants', P.length > 1 ? `<b>${P.length}</b> tenants side by side. The worst is <b>${esc(rows.slice().sort((a, b) => a.Health - b.Health)[0].Tenant)}</b> at ${rows.slice().sort((a, b) => a.Health - b.Health)[0].Health}.` : 'Add the other tenants you look after to compare them side by side. Each one is read with its own sign-in.', `<button class="btn primary" data-host='{"type":"addTenant","toast":"Opens the add tenant dialog"}'>${icon('plus', 15)} Add a tenant</button>`) +
    (P.length ? `<div class="cols c3 mt">${rows.map(r => `<section class="panel"><div class="ph"><h2>${esc(r.Tenant)}</h2>${r._cur ? '<span class="tag t-accent">Open now</span>' : ''}</div><div class="pb" style="display:grid;grid-template-columns:auto 1fr;gap:16px;align-items:center">${Chart.ring(r.Health, healthColour(r.Health || 0), 72, r.Tenant)}<div><div style="font-size:13px">${healthWord(r.Health || 0)} · <b>${num(r.High)}</b> high</div><div class="faint" style="font-size:12px;margin:2px 0 6px">Secure Score ${num(r['Secure Score'])}% · MFA ${num(r.MFA)}%</div>${Chart.spark((r._series || []).map(v => ({ v })), healthColour(r.Health || 0), 150, 28)}</div></div></section>`).join('')}</div>` + `<div class="sec-title"><h2>Compare</h2></div>` + Table.html(rows, { tools: false, fmt: { Health: v => `<b style="color:${healthColour(v)}">${v}</b>`, MFA: v => v + '%', 'Secure Score': v => v + '%', Compliance: v => v + '%', 'Monthly waste': v => money(v) } }) : '<div class="empty panel mt">Only this tenant so far</div>');
});

// ---------------------------------------------------------------------------------------------
// Permissions: what AEV was granted against what it asks for, and why it needs each one
// ---------------------------------------------------------------------------------------------
const SCOPE_WHY = {
  'User.Read.All': 'People, licences and sign-in activity', 'Directory.Read.All': 'Groups, roles, domains and organisation settings', 'Group.Read.All': 'Group owners and membership', 'Organization.Read.All': 'Subscriptions and tenant details',
  'AuditLog.Read.All': 'Last sign-in dates and guest invitations', 'Reports.Read.All': 'Usage, mailbox and OneDrive storage, MFA registration', 'Policy.Read.All': 'Conditional Access, authentication methods and consent settings',
  'RoleManagement.Read.Directory': 'Admin roles and PIM activations', 'IdentityRiskyUser.Read.All': 'Risky users from Entra ID Protection', 'SecurityEvents.Read.All': 'Secure Score', 'SecurityAlert.Read.All': 'Defender XDR alerts',
  'DeviceManagementManagedDevices.Read.All': 'Intune devices and compliance', 'DeviceManagementConfiguration.Read.All': 'Compliance policies and update rings', 'Application.Read.All': 'App registrations, secrets, SAML certificates and permissions',
  'ServiceHealth.Read.All': 'Microsoft 365 service health', 'ServiceMessage.Read.All': 'Message centre posts', 'SharePointTenantSettings.Read.All': 'Sharing settings', 'Sites.Read.All': 'Anyone and organisation-wide sharing links',
  'DeviceManagementServiceConfig.Read.All': 'Autopilot and Apple tokens', 'DeviceManagementApps.Read.All': 'App install status', 'ThreatHunting.Read.All': 'Defender for Endpoint device data', 'BitLockerKey.ReadBasic.All': 'Whether BitLocker keys are escrowed (never the keys)',
  'TeamworkDevice.Read.All': 'Teams Rooms health', 'InformationProtectionPolicy.Read': 'Sensitivity labels', 'ConsentRequest.Read.All': 'Pending admin consent requests'
};
route('permissions', () => {
  const s = Store.d.session || {}; const got = new Set((s.scopes || []).map(x => x.toLowerCase())); const req = s.required || [];
  const missing = req.filter(r => !got.has(r.toLowerCase()));
  return head('Permissions', missing.length ? `<b>${plural(missing.length, 'permission')}</b> ${missing.length === 1 ? 'was' : 'were'} not granted, so some pages will be empty. Everything AEV asks for is read-only.` : `Every permission AEV asks for was granted. All of them are read-only, and AEV never changes anything in the tenant.`, `<button class="btn" data-host='{"type":"setupScript","toast":"Opens the guide to using your own app registration"}'>${icon('code', 15)} Use your own app registration</button>`) +
    `<div class="mt">${kpiStrip([{ label: 'Signed in as', value: (s.account || '').split('@')[0], detail: s.account, state: 'info' }, { label: 'Sign-in type', value: s.authType || 'Delegated', detail: s.clientId ? 'Your own app registration' : 'The AEV public client', state: 'info' }, { label: 'Granted', value: `${req.length - missing.length} of ${req.length}`, detail: 'Microsoft Graph permissions', state: missing.length ? 'warn' : 'good' }, { label: 'Azure', value: s.azure ? 'Connected' : 'Not connected', detail: 'Reader on subscriptions', state: s.azure ? 'good' : 'na' }])}</div>
    <section class="panel mt">${req.map(r => `<div class="perm"><b>${esc(r)}</b>${got.has(r.toLowerCase()) ? statusDot('ok', 'Granted') : statusDot('missing', 'Not granted')}<div class="what">${esc(SCOPE_WHY[r] || 'Read-only access')}</div></div>`).join('')}</section>
    <div class="sec-title"><h2>Write permissions</h2><span class="sub">${Act.enabled() ? 'Asked for one at a time, the first time an action needs it' : 'Never requested while actions are off'}</span></div><section class="panel">${[...new Set(Object.values((Store.d.admin || {}).scopes || {}))].map(r => `<div class="perm"><b>${esc(r)}</b>${got.has(r.toLowerCase()) ? statusDot('ok', 'Granted') : statusDot('info', Act.enabled() ? 'Asked for when used' : 'Not requested')}<div class="what">${esc(Object.entries((Store.d.admin || {}).scopes || {}).filter(([k, v]) => v === r).map(([k]) => (ACTIONS[k] || {}).label || UNDO_LABEL[k] || k).filter((x, i, a) => a.indexOf(x) === i).join(', '))}</div></div>`).join('')}</section>`;
});

// ---------------------------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------------------------
route('settings', arg => {
  const S = Store.d.settings || {}; const N = S.notify || {}; const W = S.webhooks || {};
  const num2 = (k, v, label, help, unit) => `<div class="set-row"><div><b>${label}</b><span>${help}</span></div><div style="display:flex;gap:8px;align-items:center"><input class="field" type="number" min="1" data-set="${k}" value="${esc(v)}" style="width:100px"><span class="faint">${unit}</span></div></div>`;
  const txt = (k, v, label, help, ph) => `<div class="set-row"><div><b>${label}</b><span>${help}</span></div><input class="field" data-set="${k}" value="${esc(v || '')}" placeholder="${esc(ph || '')}"></div>`;
  const sw = (k, on, label, help) => `<div class="set-row"><div><b>${label}</b><span>${help}</span></div><button class="switch ${on ? 'on' : ''}" role="switch" aria-checked="${!!on}" data-notify="${k}" aria-label="${esc(label)}"></button></div>`;
  window.afterRender = main => {
    $('#thL', main).onclick = () => toggleTheme('light'); $('#thD', main).onclick = () => toggleTheme('dark');
    $$('.switch', main).forEach(b => b.onclick = () => { b.classList.toggle('on'); b.setAttribute('aria-checked', b.classList.contains('on')); });
    const as = $('#actSw', main); if (as) as.onclick = () => { const on = !Act.enabled(); Act.setEnabled(on); render(true); };
    if (arg === 'actions') { const t = $('#s-act', main); if (t) t.scrollIntoView({ block: 'start' }); }
    $('#setSave', main).onclick = () => {
      const v = { Notify: {}, Webhooks: {} };
      $$('[data-set]', main).forEach(i => { v[i.dataset.set] = i.type === 'number' ? +i.value : i.value; });
      $$('[data-notify]', main).forEach(b => { v.Notify[b.dataset.notify] = b.classList.contains('on'); });
      $$('[data-hook]', main).forEach(i => { if (i.value.trim()) v.Webhooks[i.dataset.hook] = i.value.trim(); });
      if (Host.inApp()) Host.send({ type: 'setSettings', values: v }); else toast('Settings saved. Thresholds apply at the next refresh.');
      Object.assign(S, { inactiveDays: v.InactiveDays, staleDeviceDays: v.StaleDeviceDays, credentialExpiryDays: v.CredentialExpiryDays, currency: v.Currency, breakGlass: v.BreakGlass, requiredTags: v.RequiredTags, ticketUrl: v.TicketUrl, brandCompany: v.BrandCompany, brandColour: v.BrandColour }); Object.assign(N, v.Notify);
    };
  };
  return head('Settings', 'Thresholds, alerts and branding. Saved on this PC for your Windows account.', `<button class="btn primary" id="setSave">${icon('check', 15)} Save</button>`) +
    `<div class="set-wrap"><nav class="set-nav"><a href="#s-th">Thresholds</a><a href="#s-id">Identity</a><a href="#s-al">Alerts</a><a href="#s-br">Reports</a><a href="#s-act">Actions</a><a href="#s-ap">App</a></nav><div>
    <div class="sec-title" id="s-th" style="margin-top:0"><h2>Thresholds</h2></div><section class="panel">${num2('InactiveDays', S.inactiveDays || 90, 'Inactive account', 'Members and guests who have not signed in for this long count as inactive', 'days')}${num2('StaleDeviceDays', S.staleDeviceDays || 30, 'Stale device', 'Devices that have not checked in with Intune for this long', 'days')}${num2('CredentialExpiryDays', S.credentialExpiryDays || 60, 'Expiry warning', 'Warn about secrets, certificates and tokens this far ahead', 'days')}${txt('Currency', S.currency, 'Currency symbol', 'Used for licence prices and waste', '£')}</section>
    <div class="sec-title" id="s-id"><h2>Identity</h2></div><section class="panel">${txt('BreakGlass', S.breakGlass, 'Break-glass accounts', 'Emergency accounts, comma separated, so AEV checks them separately and does not flag them as unused admins', 'breakglass-01@contoso.onmicrosoft.com')}${txt('RequiredTags', S.requiredTags, 'Required Azure tags', 'Resources missing any of these are listed on the Azure page', 'owner, costcentre')}</section>
    <div class="sec-title" id="s-al"><h2>Alerts</h2><span class="sub">Checked after every scheduled refresh</span></div><section class="panel">${sw('Enabled', N.Enabled, 'Send alerts', 'Turn every alert on or off')}${sw('ScoreDrop', N.ScoreDrop, 'Health score drops', `By ${N.ScoreDrop && N.ScoreDrop !== true ? N.ScoreDrop : 3} points or more`)}${sw('NewHigh', N.NewHigh, 'New high-priority issue', 'Something new goes high priority')}${sw('NewGlobalAdmin', N.NewGlobalAdmin, 'New Global Admin', 'Someone gains Global Administrator')}${sw('NewForwarding', N.NewForwarding, 'Mail forwarding outside', 'A new inbox rule forwards outside the company')}${sw('WasteRise', N.WasteRise, 'Licence waste rises', 'More money spent on unused licences')}${sw('Desktop', N.Desktop, 'Windows notifications', 'Show a notification on this PC as well')}
      <div class="set-row"><div><b>Teams</b><span>${W.teams ? 'A Teams webhook is set. Paste a new one to replace it.' : 'Paste an incoming webhook or Workflows URL'}</span></div><input class="field" data-hook="Teams" placeholder="${W.teams ? 'Set' : 'https://'}"></div><div class="set-row"><div><b>Slack</b><span>${W.slack ? 'A Slack webhook is set' : 'Paste an incoming webhook URL'}</span></div><input class="field" data-hook="Slack" placeholder="${W.slack ? 'Set' : 'https://hooks.slack.com/...'}"></div></section>
    <div class="sec-title" id="s-br"><h2>Reports</h2></div><section class="panel">${txt('BrandCompany', S.brandCompany, 'Company name on reports', 'Shown on the PDF and board one-pager', Store.d.tenant.name)}${txt('BrandColour', S.brandColour, 'Report colour', 'A hex colour for headings', '#0B5CD6')}${txt('TicketUrl', S.ticketUrl, 'Ticket link', 'Ticket numbers in the Fix list link here. Use {id} where the number goes', 'https://itsm.example/ticket/{id}')}</section>
    <div class="sec-title" id="s-act"><h2>Actions</h2><span class="sub">Off by default. AEV is read-only until you turn this on</span></div><section class="panel"><div class="set-row"><div><b>Let AEV make changes</b><span>Leavers, MFA resets, Temporary Access Passes, blocking, licences, devices, mailbox handover and Conditional Access templates. Each action shows what it will do, needs a reason and is logged with an undo. Write permissions are asked for one at a time, the first time each action is used.</span></div><button class="switch ${Act.enabled() ? 'on' : ''}" role="switch" aria-checked="${Act.enabled()}" id="actSw" aria-label="Let AEV make changes"></button></div>
      <div class="set-row"><div><b>Activity log</b><span>Kept on this PC under your Windows profile, one file per tenant.</span></div><div style="display:flex;justify-content:flex-end"><button class="btn" data-go="#/activity">${icon('pulse', 15)} Open Activity</button></div></div></section>
    <div class="sec-title" id="s-ap"><h2>App</h2></div><section class="panel"><div class="set-row"><div><b>Appearance</b><span>Light or dark</span></div><div style="display:flex;gap:8px;justify-content:flex-end"><button class="btn" id="thL" type="button">${icon('sun', 15)} Light</button><button class="btn" id="thD" type="button">${icon('theme', 15)} Dark</button></div></div><div class="set-row"><div><b>Classic interface</b><span>The AEV 1.x window, if you prefer it. Both share the same settings and Fix list.</span></div><button class="btn" data-host='{"type":"classic","toast":"Switching to the classic interface"}' style="justify-self:end">Switch</button></div><div class="set-row"><div><b>Log file</b><span>What AEV did and any errors, for troubleshooting</span></div><button class="btn" data-host='{"type":"openLog","toast":"Opens the log in Notepad"}' style="justify-self:end">Open the log</button></div></section>
    </div></div>`;
});
