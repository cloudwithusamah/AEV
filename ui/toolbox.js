/* AEV 2.0 Toolbox: azureblog.co.uk tools running offline, pre-filled from the tenant where it helps. */
'use strict';

let TOOLS = [];
const TOOL_GROUPS = [
  { label: 'Identity and access', slugs: ['who-can', 'roles', 'role-right-sizer', 'permissions', 'app-risk', 'saml', 'ca-story', 'ca-builder', 'naming'] },
  { label: 'Errors and troubleshooting', slugs: ['aadsts', 'error-explainer', 'intune-errors', 'event-ids', 'intune-conflicts', 'headers', 'autopilot-csv'] },
  { label: 'Queries, IDs and tokens', slugs: ['kql-builder', 'kql-explainer', 'graph-query', 'graph-powershell', 'jwt', 'guid', 'id-convert', 'timestamps'] },
  { label: 'Azure and licences', slugs: ['subnets', 'nsg-tester', 'resource-id', 'cost-what-if', 'licences'] }
];
const NETWORK_TOOLS = ['email-security', 'headers'];
function setVal(doc, sel, v) { const el = doc.querySelector(sel); if (!el) return false; el.value = v; el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true })); return true; }

// Adapters fill a tool's own inputs from the estate. They run inside the tool page (same origin).
const ADAPTERS = {
  'ca-matrix': {
    label: () => `${plural(((Store.d.caModel && Store.d.caModel.Policies) || []).length, 'Conditional Access policy', 'Conditional Access policies')} from ${Store.d.tenant.name}`,
    fill(doc) {
      const pols = ((Store.d.caModel && Store.d.caModel.Policies) || []).map(p => ({ displayName: p.Name, state: p.State, conditions: { users: { includeUsers: p.IncUsers, excludeUsers: p.ExcUsers, includeGroups: p.IncGroups, excludeGroups: p.ExcGroups, includeRoles: p.IncRoles, excludeRoles: p.ExcRoles }, applications: { includeApplications: p.Apps, excludeApplications: p.ExcApps }, platforms: p.Platforms && p.Platforms.length ? { includePlatforms: p.Platforms, excludePlatforms: p.ExcPlatforms } : null, locations: p.Locations && p.Locations.length ? { includeLocations: p.Locations } : null, clientAppTypes: p.ClientApps }, grantControls: { operator: p.Operator || 'OR', builtInControls: p.Grant, authenticationStrength: p.Strength ? { displayName: p.Strength } : null }, sessionControls: null }));
      const ok = setVal(doc, '#cam-in', JSON.stringify({ value: pols }, null, 2)); const ro = doc.querySelector('#cam-ro'); if (ro) ro.dispatchEvent(new Event('change')); return ok;
    }
  },
  'secret-expiry': {
    label: () => `${plural(Store.rows('AppCredentials').length, 'secret and certificate', 'secrets and certificates')} from ${Store.d.tenant.name}`,
    fill(doc) {
      const by = {};
      for (const c of Store.rows('AppCredentials')) { const a = by[c.App] = by[c.App] || { displayName: c.App, appId: c.AppId, passwordCredentials: [], keyCredentials: [] }; (c.Type === 'Certificate' ? a.keyCredentials : a.passwordCredentials).push({ displayName: c.Description || c.Type, endDateTime: (c.Expires || '').replace(' ', 'T') + ':00Z' }); }
      return setVal(doc, '#sx-in', JSON.stringify({ value: Object.values(by) }, null, 2));
    }
  },
  'dynamic-groups': {
    label: () => `${plural(Store.rows('Users').length, 'user')} from ${Store.d.tenant.name} to test against`,
    fill(doc) {
      const users = Store.rows('Users').map(u => ({ displayName: u.Name, userPrincipalName: u.UPN, userType: u.Type, accountEnabled: u.Enabled, department: u.Department, jobTitle: u.JobTitle, officeLocation: u.Office, country: u.Country, companyName: u.Company }));
      const g = Store.rows('Groups').find(x => x.Dynamic && x.Rule);
      setVal(doc, '#dyn-rule', g ? g.Rule : '(user.department -eq "Finance") -and (user.accountEnabled -eq true)');
      return setVal(doc, '#dyn-users', JSON.stringify(users));
    }
  },
  'email-security': { label: () => `your domain ${Store.d.tenant.domain}`, fill(doc) { return setVal(doc, '#em-in', Store.d.tenant.domain); } },
  'skus': {
    label: () => `${plural(Store.rows('Licences').length, 'subscription')} from ${Store.d.tenant.name}`,
    fill(doc) { return setVal(doc, '#sku-tenant', JSON.stringify(Store.rows('Licences').map(l => ({ SkuPartNumber: l.SkuPartNumber, ConsumedUnits: l.Assigned, Enabled: l.Purchased })))); }
  },
  'change': {
    label: arg => { const f = Store.findings.find(x => x.id === arg); return f ? `the finding "${f.finding}"` : Store.d.tenant.name; },
    fill(doc, arg) {
      const f = Store.findings.find(x => x.id === arg); if (!f) return setVal(doc, '#cr-owner', (Store.users.get(String(Store.d.collectedBy).toLowerCase()) || {}).name || '');
      const sys = { Devices: 'Microsoft Intune', Collaboration: 'Microsoft 365', Usage: 'Microsoft 365', Azure: 'Microsoft Azure', Servers: 'Azure Arc', Licences: 'Microsoft 365 licensing', Apps: 'Microsoft Entra ID' }[f.area] || 'Microsoft Entra ID';
      setVal(doc, '#cr-title', f.how ? f.how.replace(/\.$/, '') : f.finding);
      setVal(doc, '#cr-system', sys);
      setVal(doc, '#cr-owner', Tracker.action(f).Owner || (Store.users.get(String(Store.d.collectedBy).toLowerCase()) || {}).name || '');
      setVal(doc, '#cr-what', `${f.finding}. ${f.detail}`.slice(0, 600));
      setVal(doc, '#cr-why', f.why || '');
      setVal(doc, '#cr-steps', (f.how || '').split(/(?<=\.)\s+/).filter(Boolean).join('\n'));
      setVal(doc, '#cr-tests', 'Re-run AEV and confirm the finding has cleared\nCheck sign-in logs for unexpected failures for 24 hours');
      return true;
    }
  }
};

route('toolbox', () => {
  if (!TOOLS.length) return head('Toolbox', 'Loading the tools...', '');
  const ctx = TOOLS.filter(t => ADAPTERS[t.slug]), rest = TOOLS.filter(t => !ADAPTERS[t.slug]);
  const card = t => `<a class="tool" href="#/tool/${t.slug}"><span class="ti" style="background:${t.colour}">${icon(t.icon, 19)}</span><span><b>${esc(t.name)}</b><span class="d">${esc(t.desc)}</span>${ADAPTERS[t.slug] ? `<span class="ctx">${icon('check', 12)} Opens with your tenant's data</span>` : ''}${NETWORK_TOOLS.includes(t.slug) ? `<span class="ctx net">${icon('globe', 12)} Looks things up online, asks first</span>` : ''}</span></a>`;
  const grouped = new Set(TOOL_GROUPS.flatMap(g => g.slugs));
  const other = rest.filter(t => !grouped.has(t.slug));
  return head('Toolbox', `<b>${TOOLS.length} tools</b> from azureblog.co.uk that run inside AEV with no internet needed. ${ctx.length} open already filled in with ${esc(Store.d.tenant.name)}'s data.`, `<button class="btn" data-host='{"type":"openUrl","url":"https://azureblog.co.uk/tools/","toast":"Opens azureblog.co.uk/tools in your browser"}'>${icon('ext', 15)} More on azureblog.co.uk</button>`) +
    `<div class="sec-title" style="margin-top:4px"><h2>Works with your tenant</h2><span class="sub">Filled in from this refresh, nothing to paste</span></div><div class="tools">${ctx.map(card).join('')}</div>` +
    TOOL_GROUPS.map(g => { const ts = rest.filter(t => g.slugs.includes(t.slug)); return ts.length ? `<div class="sec-title"><h2>${esc(g.label)}</h2></div><div class="tools">${ts.map(card).join('')}</div>` : ''; }).join('') +
    (other.length ? `<div class="sec-title"><h2>Everything else</h2></div><div class="tools">${other.map(card).join('')}</div>` : '');
});
route('tool', arg => {
  const [slug, extra] = String(arg).split('/');
  const t = TOOLS.find(x => x.slug === slug); if (!t) return head('Toolbox', TOOLS.length ? 'That tool is not in this version of AEV.' : 'Loading the tools...', '', '<a href="#/toolbox">Toolbox</a>');
  const ad = ADAPTERS[slug];
  window.afterRender = main => {
    const f = $('#toolFrame', main); if (!f) return;
    f.addEventListener('load', () => {
      try { const doc = f.contentDocument; doc.documentElement.dataset.theme = document.documentElement.dataset.theme; if (ad) { const ok = ad.fill(doc, extra); const bar = $('#ctxBar', main); if (bar && !ok) bar.style.display = 'none'; } } catch (e) { console.warn(e); }
    });
  };
  return `<div class="crumbs"><a href="#/toolbox">Toolbox</a>${icon('chev', 12)}<span>${esc(t.name)}</span></div>
    <div class="head" style="margin-bottom:12px"><div style="display:flex;gap:14px;align-items:center"><span style="background:${t.colour};width:44px;height:44px;border-radius:11px;display:grid;place-items:center;color:#fff">${icon(t.icon, 22)}</span><div><h1 style="font-size:24px">${esc(t.name)}</h1><div class="answer" style="margin-top:2px">${esc(t.desc)}</div></div></div><div class="actions"><button class="btn" data-host='${esc(JSON.stringify({ type: 'openUrl', url: 'https://azureblog.co.uk/tools/' + slug + '/', toast: 'Opens this tool on azureblog.co.uk' }))}'>${icon('ext', 15)} Open on azureblog.co.uk</button></div></div>` +
    (ad ? `<div class="ctxbar" id="ctxBar">${icon('check', 16)} Filled in with ${esc(ad.label(extra))}. Nothing has left this PC.</div>` : NETWORK_TOOLS.includes(slug) ? `<div class="ctxbar net">${icon('globe', 16)} This tool looks things up on the internet. AEV asks before it sends anything.</div>` : '') +
    `<iframe class="tool-frame" id="toolFrame" src="toolbox/${slug}/index.html" title="${esc(t.name)}"></iframe>`;
});
