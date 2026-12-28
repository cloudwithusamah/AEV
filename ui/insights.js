/* AEV 2.0: works out what Conditional Access would do for a person and a sign-in. */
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
    else if ((p.SignInRisk || []).length || (p.UserRisk || []).length) { applies = 'Depends'; why = 'Only when Microsoft sees risk'; depends = true; }
    else if ((p.Locations || []).length && has(p.Locations, 'All') && (p.ExcLocations || []).length) { applies = 'Depends'; why = 'Not from some places'; depends = true; }
    else if ((p.Locations || []).length && !has(p.Locations, 'All')) { applies = 'Depends'; why = 'Depends on sign-in location'; depends = true; }
    const grantTxt = (p.Grant || []).map(g => CA_WORDS[g] || g).concat(p.Strength ? ['strength: ' + p.Strength] : []).join(` ${String(p.Operator || 'OR').toLowerCase()} `);
    if (applies === 'Yes' && p.State === 'enabled') { if (has(p.Grant, 'block')) blocked = true; else { (p.Grant || []).forEach(g => g && grants.push(CA_WORDS[g] || g)); if (p.Strength) grants.push(`the ${p.Strength} authentication strength`); } }
    rows.push({ Policy: p.Name, State: p.State === 'enabled' ? 'On' : p.State === 'enabledForReportingButNotEnforced' ? 'Report-only' : p.State, Applies: applies, Reason: why, Requires: grantTxt, _o: applies === 'Yes' ? 0 : applies === 'Depends' ? 1 : 2 });
  }
  rows.sort((a, b) => a._o - b._o || a.Policy.localeCompare(b.Policy));
  const uniq = [...new Set(grants)];
  let summary = blocked ? 'Blocked. At least one policy that is on blocks this sign-in.' : uniq.length ? `Allowed once the user has ${uniq.join(', ')}.` : 'Allowed with no Conditional Access requirement at all. If this sign-in should be protected, that is a gap.';
  if (depends) summary += ' Some policies depend on where the sign-in comes from or whether Microsoft sees risk, which AEV can\'t know in advance.';
  return { summary, blocked, gap: !blocked && !uniq.length, rows: rows.map(r => { delete r._o; return r; }) };
}
function caUser(upn) { return ((Store.d.caModel && Store.d.caModel.Users) || []).find(u => String(u.Upn).toLowerCase() === String(upn).toLowerCase()); }

const WhatIf = { upn: '', app: 'Office 365', plat: 'Windows', client: 'Mobile apps and desktop clients' };
function runWhatIf(main) {
  WhatIf.upn = $('#wiU', main).value.trim(); WhatIf.app = $('#wiA', main).value; WhatIf.plat = $('#wiP', main).value; WhatIf.client = $('#wiC', main).value;
  const u = caUser(WhatIf.upn); const out = $('#wiOut', main);
  if (!u) { out.innerHTML = `<div class="empty">Pick someone from the list. Start typing a name or UPN.</div>`; return; }
  const r = caEval(u, WhatIf.app, WhatIf.plat, WhatIf.client);
  out.innerHTML = `<h3 class="in">${esc(u.Name)}</h3>` + caResult(r);
  bindPage(out);
}
