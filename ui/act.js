/* AEV 2.0 pages, part 6: doing, not just seeing. Opt-in actions, the leaver workflow, config history,
   sign-in errors explained, Exchange, the query builder and the activity log. */
'use strict';

// ---------------------------------------------------------------------------------------------
// Actions. Off unless turned on in Settings. Every action shows what it will do, needs a reason,
// asks for its write permission the first time, and lands in the activity log with an undo where
// Microsoft allows one.
// ---------------------------------------------------------------------------------------------
const ACTIONS = {
  block: { label: 'Block sign-in', what: 'Stops new sign-ins. Existing sessions carry on until they expire, so sign them out too.', undo: 'Unblock', scope: 'User.EnableDisableAccount.All', icon: 'lock' },
  revoke: { label: 'Sign out everywhere', what: 'Revokes refresh tokens and session cookies, so every app asks for a sign-in within the hour.', undo: null, scope: 'User.RevokeSessions.All', icon: 'refresh' },
  resetMfa: { label: 'Reset MFA', what: 'Removes the registered MFA methods (Authenticator, phone, FIDO2, OATH). The password stays. The user registers again at the next sign-in.', undo: null, scope: 'UserAuthenticationMethod.ReadWrite.All', icon: 'shield', danger: true },
  tap: { label: 'Temporary Access Pass', what: 'Issues a one-hour pass the user can sign in with to set up MFA or passwordless. AEV shows it once and never stores it.', undo: 'Delete the pass', scope: 'UserAuthenticationMethod.ReadWrite.All', icon: 'key' },
  removeLicences: { label: 'Remove licences', what: 'Removes directly assigned licences. Licences from groups go when the user leaves those groups.', undo: 'Restore them', scope: 'LicenseAssignment.ReadWrite.All', icon: 'licence' },
  removeGroups: { label: 'Remove from groups', what: 'Removes the user from cloud groups and Microsoft 365 groups. Synced, dynamic and distribution groups are left alone.', undo: 'Add them back', scope: 'GroupMember.ReadWrite.All', icon: 'groups' },
  retire: { label: 'Retire devices', what: 'Removes company data and management from the user\'s devices. Personal data stays.', undo: null, scope: 'DeviceManagementManagedDevices.PrivilegedOperations.All', icon: 'device' },
  wipe: { label: 'Wipe device', what: 'Resets the device to factory settings. Everything on it is lost.', undo: null, scope: 'DeviceManagementManagedDevices.PrivilegedOperations.All', icon: 'device', danger: true, typeName: true },
  sync: { label: 'Sync device', what: 'Asks the device to check in with Intune now.', undo: null, scope: 'DeviceManagementManagedDevices.PrivilegedOperations.All', icon: 'refresh' },
  convertShared: { label: 'Convert to shared mailbox', what: 'Keeps the mailbox and its mail without a licence (under 50 GB, no archive).', undo: 'Convert back', exo: true, icon: 'mail' },
  managerAccess: { label: 'Give manager mailbox access', what: 'Gives the manager full access. It appears in their Outlook automatically.', undo: 'Remove it', exo: true, icon: 'user' },
  autoReply: { label: 'Turn on auto-reply', what: 'Tells people who email this address who to contact instead.', undo: 'Turn it off', exo: true, icon: 'mail' },
  hideGal: { label: 'Hide from address list', what: 'Stops the person appearing in the address book.', undo: 'Show again', exo: true, icon: 'eye' },
  removeForwarding: { label: 'Remove forwarding', what: 'Clears mailbox forwarding. AEV remembers where it went so it can be restored.', undo: 'Restore it', exo: true, icon: 'mail' },
  oneDrive: { label: 'OneDrive handover', what: 'Builds a script that gives the manager access to the OneDrive and sets a retention reminder. Run it in PowerShell.', undo: null, icon: 'code' },
  removeSecret: { label: 'Remove expired app secret', what: 'Removes a client secret that has already expired from the app registration, so nothing can reuse it.', undo: null, scope: 'Application.ReadWrite.All', icon: 'key' },
  caTemplate: { label: 'Create Conditional Access policy', what: 'Creates the policy in report-only, with your break-glass accounts excluded. Turn it on after you have checked the report-only results.', undo: 'Delete it', scope: 'Policy.ReadWrite.ConditionalAccess', icon: 'shield' }
};
const UNDO_LABEL = { unblock: 'Unblock sign-in', tapDelete: 'Delete the pass', addLicences: 'Restore licences', addGroups: 'Restore group membership', convertUser: 'Convert back to user mailbox', removeManagerAccess: 'Remove manager access', autoReplyOff: 'Turn off auto-reply', showGal: 'Show in address list', restoreForwarding: 'Restore forwarding', caDelete: 'Delete the policy' };
const CA_TEMPLATES = { legacy: 'Block legacy authentication', adminMfa: 'Require MFA for admins', adminPhish: 'Phishing-resistant MFA for admins' };

const Act = {
  reqs: new Map(), seq: 0,
  admin() { const d = Store.d; d.admin = d.admin || { actionsEnabled: false, exchange: false, log: [], scopes: {} }; return d.admin; },
  enabled() { return !!this.admin().actionsEnabled; },
  log() { return this.admin().log || []; },
  run(action, target, reason, params, undoOf) {
    const req = 'r' + (++this.seq);
    if (Host.inApp()) return new Promise(res => { this.reqs.set(req, res); Host.send({ type: 'action', req, action, target, reason, params: params || {}, undoOf: undoOf || null }); });
    // Outside the app (the screenshot preview) actions are simulated so the flow can be seen.
    return new Promise(res => setTimeout(() => {
      const def = ACTIONS[action] || {}; const msg = this.simulated(action, target, params);
      const e = { id: 'p' + Date.now() + req, when: new Date().toISOString(), by: 'you (preview)', action, label: def.label || UNDO_LABEL[action] || action, target: target.upn || target.name, reason, ok: true, result: msg.text, undo: msg.undo ? { action: msg.undo, params: params || {}, upn: target.upn } : null, undone: false };
      this.admin().log.unshift(e);
      if (undoOf) { const o = this.log().find(x => x.id === undoOf); if (o) o.undone = true; }
      res({ ok: true, result: msg.text, secret: action === 'tap' ? 'Hk7#pQ2v' : null, entry: e });
    }, 420 + Math.random() * 520));
  },
  simulated(a, t, p) {
    const m = {
      block: p && p.blocked ? ['Was already blocked'] : ['Sign-in blocked', 'unblock'], revoke: ['All sessions revoked'], resetMfa: ['3 methods removed'], tap: ['Pass issued, valid 60 minutes', 'tapDelete'],
      removeLicences: p && p.licences === 0 ? ['No licences to remove'] : [p && p.licences ? `${plural(p.licences, 'licence')} removed` : 'Licences removed', 'addLicences'], removeGroups: [`Removed from ${p && p.groups || 6} groups`, 'addGroups'], retire: p && p.devices === 0 ? ['No managed devices to retire'] : [p && p.devices ? `Retire sent to ${plural(p.devices, 'device')}` : 'Retire sent to devices'], wipe: ['Wipe sent'], sync: ['Sync requested'],
      convertShared: ['Mailbox is now shared', 'convertUser'], managerAccess: [`Full access given to ${p && p.manager || 'the manager'}`, 'removeManagerAccess'], autoReply: ['Auto-reply on', 'autoReplyOff'], hideGal: ['Hidden from the address list', 'showGal'],
      removeForwarding: [p && p.forwardsTo ? `Forwarding to ${p.forwardsTo} removed` : 'No forwarding was set', p && p.forwardsTo ? 'restoreForwarding' : null], oneDrive: ['Script ready to copy'], caTemplate: ['Policy created in report-only', 'caDelete']
    }[a] || ['Done'];
    return { text: m[0], undo: m[1] || null };
  },
  onResult(m) { if (m.log) this.admin().log = m.log; const r = this.reqs.get(m.req); if (r) { this.reqs.delete(m.req); r(m); } },
  onAdmin(m) { const a = this.admin(); if ('actionsEnabled' in m) a.actionsEnabled = m.actionsEnabled; if (m.log) a.log = m.log; },
  setEnabled(on) { this.admin().actionsEnabled = on; if (Host.inApp()) Host.send({ type: 'setActionsEnabled', enabled: on }); toast(on ? 'Actions turned on. Each one still asks first.' : 'Actions turned off. AEV is read-only again.'); },

  // A button that opens the action dialog, or explains how to turn actions on.
  btn(action, target, opt) {
    opt = opt || {}; const def = ACTIONS[action];
    return `<button class="btn ${opt.cls || 'sm'}" data-act="${action}" data-target='${esc(JSON.stringify(target))}' data-params='${esc(JSON.stringify(opt.params || {}))}'>${icon(opt.icon || def.icon, 14)} ${esc(opt.label || def.label)}</button>`;
  },
  userMenu(u) {
    return `<button class="btn primary" data-actmenu='${esc(JSON.stringify({ upn: u.upn, name: u.name }))}'>${icon('bolt', 15)} Actions</button>`;
  },
  off() {
    Dialog.open(`<h3>Actions are off</h3><p>AEV is read-only until you turn actions on. Then every action shows what it will do, asks for a reason, asks Microsoft for its write permission the first time you use it, and is logged with an undo where one exists.</p>
      <div class="btns"><button class="btn" id="ao-c">Not now</button><button class="btn primary" id="ao-s">Open Settings</button></div>`, d => { $('#ao-c', d).onclick = () => Dialog.close(); $('#ao-s', d).onclick = () => { Dialog.close(); go('#/settings/actions'); }; });
  },
  menu(t) {
    if (!this.enabled()) return this.off();
    const u = Store.users.get(String(t.upn).toLowerCase()) || {};
    const fw = Store.rows('ExoForwarding').find(r => String(r.Mailbox).toLowerCase() === String(t.upn).toLowerCase());
    const list = ['tap', 'resetMfa', 'revoke', 'block', 'removeForwarding'].map(a => `<li data-pick="${a}"><span class="ico">${icon(ACTIONS[a].icon, 15)}</span><div><div class="t1">${esc(ACTIONS[a].label)}</div><div class="t2">${esc(ACTIONS[a].what)}</div></div></li>`).join('');
    Dialog.open(`<h3>${esc(t.name || t.upn)}</h3><p class="faint">${esc(t.upn)}</p><ul class="rows act-list">${list}<li data-leaver><span class="ico">${icon('userx', 15)}</span><div><div class="t1">Start the leaver workflow</div><div class="t2">Block, sign out, hand over mail and OneDrive, tidy groups, devices and licences, in order.</div></div></li></ul>
      <div class="btns"><button class="btn" id="am-c">Close</button></div>`, d => {
      $('#am-c', d).onclick = () => Dialog.close();
      $$('[data-pick]', d).forEach(li => li.onclick = () => this.dialog(li.dataset.pick, t, li.dataset.pick === 'removeForwarding' && fw ? { forwardsTo: fw.ForwardsTo } : {}));
      $('[data-leaver]', d).onclick = () => { Dialog.close(); go('#/leaver/' + encodeURIComponent(t.upn)); };
      void u;
    });
  },
  dialog(action, target, params) {
    if (!this.enabled()) return this.off();
    const def = ACTIONS[action]; params = params || {};
    const name = target.name || target.upn;
    const extra = action === 'caTemplate' ? `<div class="row"><label class="lbl" for="ad-tp">Policy</label><select class="field" id="ad-tp">${Object.entries(CA_TEMPLATES).map(([k, v]) => `<option value="${k}"${params.template === k ? ' selected' : ''}>${esc(v)}</option>`).join('')}</select></div>` : '';
    Dialog.open(`<h3>${esc(def.label)}</h3><div class="act-target">${target.upn ? avatar(name, 26) : icon(def.icon, 18)}<div><b>${esc(name)}</b>${target.upn && target.name ? `<span>${esc(target.upn)}</span>` : ''}</div></div>
      <div class="act-what"><div>${icon('info', 15)}<span>${esc(def.what)}</span></div><div>${icon(def.undo ? 'refresh' : 'warn', 15)}<span>${def.undo ? `Can be undone from Activity: ${esc(def.undo.toLowerCase())}.` : 'This cannot be undone.'}</span></div>${def.scope ? `<div>${icon('key', 15)}<span>Needs <code>${esc(def.scope)}</code>. AEV asks for it the first time.</span></div>` : ''}${def.exo ? `<div>${icon('mail', 15)}<span>Runs in Exchange Online PowerShell.</span></div>` : ''}</div>
      ${extra}<div class="row"><label class="lbl" for="ad-r">Reason</label><textarea class="field" id="ad-r" placeholder="e.g. Ticket 48213, lost phone">${esc(params.reason || '')}</textarea></div>
      ${def.typeName ? `<div class="row"><label class="lbl" for="ad-n">Type <b>${esc(name)}</b> to confirm</label><input class="field" id="ad-n" autocomplete="off"></div>` : ''}
      <div class="act-out" id="ad-out" hidden></div>
      <div class="btns"><button class="btn" id="ad-c">Cancel</button><button class="btn ${def.danger ? 'danger' : 'primary'}" id="ad-ok">${esc(def.label)}</button></div>`, d => {
      $('#ad-c', d).onclick = () => Dialog.close();
      $('#ad-ok', d).onclick = async () => {
        const reason = $('#ad-r', d).value.trim(); if (!reason) { $('#ad-r', d).focus(); toast('Give a reason so the log makes sense later', true); return; }
        if (def.typeName && $('#ad-n', d).value.trim() !== name) { $('#ad-n', d).focus(); toast('Type the name exactly to confirm', true); return; }
        if ($('#ad-tp', d)) params.template = $('#ad-tp', d).value;
        const b = $('#ad-ok', d); b.disabled = true; b.innerHTML = `<span class="spin"></span> Working`;
        const r = await this.run(action, target, reason, params);
        const out = $('#ad-out', d); out.hidden = false; out.className = 'act-out ' + (r.ok ? 'ok' : 'bad');
        out.innerHTML = `${icon(r.ok ? 'check' : 'warn', 16)}<div><b>${esc(r.result)}</b>${r.secret ? `<div class="secret"><code>${esc(r.secret)}</code><button class="btn sm" data-copy="${esc(r.secret)}">${icon('copy', 13)} Copy</button></div><span class="faint">Shown once. Give it to the user by phone, not email.</span>` : ''}${action === 'oneDrive' ? `<pre class="code">${esc(oneDriveScript(target, params))}</pre>` : ''}</div>`;
        bindPage(out); b.remove(); $('#ad-c', d).textContent = 'Done';
        if (currentRoute().name === 'activity') render(true);
      };
    });
  },
  // Fix list: a Fix it button where an action can fix the finding directly.
  fixButton(f) {
    const t = (f.finding + ' ' + f.detail).toLowerCase();
    if (/legacy auth/.test(t) && /conditional access|policy|block/.test(t)) return this.btn('caTemplate', { name: 'Block legacy authentication (report-only)' }, { params: { template: 'legacy' }, label: 'Fix it: create the policy', icon: 'bolt', cls: 'sm primary' });
    if (/phishing-resistant/.test(t)) return this.btn('caTemplate', { name: 'Phishing-resistant MFA for admins (report-only)' }, { params: { template: 'adminPhish' }, label: 'Fix it: create the policy', icon: 'bolt', cls: 'sm primary' });
    if (/forward.*outside|external forwarding/.test(t)) return `<button class="btn sm primary" data-go="#/data/exchange">${icon('bolt', 14)} Fix it: review forwarding</button>`;
    if (/disabled.*licen|licen.*disabled/.test(t)) return `<button class="btn sm primary" data-go="#/query/disabled-licensed">${icon('bolt', 14)} Fix it: see who</button>`;
    if (/weakened security/.test(t)) return `<button class="btn sm primary" data-go="#/config">${icon('history', 14)} See the changes</button>`;
    return '';
  },
  last24() {
    const day = Date.now() - 864e5;
    const cfg = Store.rows('ConfigChanges').filter(c => new Date(c.When) > day);
    const acts = this.log().filter(a => new Date(a.when) > day);
    const items = [...cfg.map(c => ({ t: new Date(c.When), html: `<li data-go="#/config/${encodeURIComponent(c.Name)}"><span class="sd ${c.Risk === 'Weakens' ? 'bad' : c.Risk === 'Strengthens' ? 'good' : 'warn'}"></span><div><div class="t1">${esc(c.Name)}</div><div class="t2">${esc(c.Summary)} · ${esc(whoName(c.Who))}</div></div><span class="when">${esc(timeAgo(c.When))}</span></li>` })),
      ...acts.map(a => ({ t: new Date(a.when), html: `<li data-go="#/activity"><span class="sd ${a.ok ? 'Act' : 'bad'}"></span><div><div class="t1">${esc(a.label)}: ${esc(whoName(a.target) || a.target)}</div><div class="t2">${esc(a.reason)} · ${esc(whoName(a.by))}</div></div><span class="when">${esc(timeAgo(a.when))}</span></li>` }))].sort((a, b) => b.t - a.t).slice(0, 7);
    return `<section class="panel changes"><div class="ph"><h2>Last 24 hours</h2><span class="sub">Config changes and actions</span><a class="more" href="#/config">Config history</a></div>${items.length ? `<ul>${items.map(i => i.html).join('')}</ul>` : '<div class="empty">No config changes or actions in the last day</div>'}</section>`;
  }
};
function whoName(upn) { if (!upn) return ''; const u = Store.users.get(String(upn).toLowerCase()); return u && u.name ? u.name : String(upn).split('@')[0]; }
function timeAgo(iso) { const s = (Date.now() - new Date(iso)) / 1000; if (isNaN(s)) return ''; if (s < 3600) return Math.max(1, Math.round(s / 60)) + 'm ago'; if (s < 86400) return Math.round(s / 3600) + 'h ago'; return Math.round(s / 86400) + 'd ago'; }
function oneDriveScript(t, p) {
  const tn = (Store.d.tenant.domain || 'contoso.onmicrosoft.com').split('.')[0];
  return `# OneDrive handover for ${t.upn}\nConnect-SPOService -Url https://${tn}-admin.sharepoint.com\n$od = Get-SPOSite -IncludePersonalSite $true -Filter "Owner -eq '${t.upn}'"\nSet-SPOUser -Site $od.Url -LoginName '${p.manager || 'manager@' + (Store.d.tenant.domain || '')}' -IsSiteCollectionAdmin $true\n# OneDrive keeps the files for the retention period after the account is deleted (30 days by default).\n$od.Url`;
}
document.addEventListener('click', e => {
  const b = e.target.closest && e.target.closest('[data-act],[data-actmenu],[data-undo]'); if (!b) return;
  e.preventDefault(); e.stopPropagation();
  if (b.dataset.actmenu) return Act.menu(JSON.parse(b.dataset.actmenu));
  if (b.dataset.undo) return undoDialog(b.dataset.undo);
  Act.dialog(b.dataset.act, JSON.parse(b.dataset.target), JSON.parse(b.dataset.params || '{}'));
}, true);

// ---------------------------------------------------------------------------------------------
// Leaver workflow
// ---------------------------------------------------------------------------------------------
const LEAVER_STEPS = [
  { a: 'block', why: 'Nobody can sign in as them from now on.' },
  { a: 'revoke', why: 'Ends the sessions they already have on phones and laptops.' },
  { a: 'convertShared', why: 'Keeps their mail without paying for a licence.' },
  { a: 'managerAccess', why: 'Their manager can read and reply to what comes in.' },
  { a: 'autoReply', why: 'People who email them know who to contact.' },
  { a: 'hideGal', why: 'They stop appearing in the address book.' },
  { a: 'removeForwarding', why: 'Mail stops leaving the business.' },
  { a: 'oneDrive', why: 'Their manager gets their files before the retention period ends.' },
  { a: 'removeGroups', why: 'Takes away access to Teams, sites and apps given through groups.' },
  { a: 'retire', why: 'Takes company data off their phones and laptops.' },
  { a: 'removeLicences', why: 'Frees the licences for someone else.' },
  { a: 'resetMfa', why: 'Optional. Stops an old phone being used if the account is ever re-enabled.', optional: true }
];
const Leaver = { state: {} };
route('leaver', upn => {
  if (!upn) return leaverPicker();
  const u = Store.users.get(String(upn).toLowerCase());
  if (!u) return head('Not found', `Nobody called ${esc(upn)} was in the last refresh.`, '', '<a href="#/leaver">Leavers</a>');
  const x = u.user || {}; const st = Leaver.state[u.upn] = Leaver.state[u.upn] || { on: Object.fromEntries(LEAVER_STEPS.map(s => [s.a, !s.optional])), done: {}, manager: x.Manager || '', message: `${u.name.split(' ')[0]} has left ${Store.d.tenant.name}. For anything you need, please contact ${x.Manager || 'their manager'}.`, reason: '' };
  const defaultMsg = () => `${u.name.split(' ')[0]} has left ${Store.d.tenant.name}. For anything you need, please contact ${st.manager ? whoName(st.manager) + ' (' + st.manager + ')' : 'their manager'}.`;
  const fw = Store.rows('ExoForwarding').find(r => String(r.Mailbox).toLowerCase() === u.upn.toLowerCase());
  const lic = String(x.LicenceNames || '').split(';').map(s => s.trim()).filter(Boolean);
  const grpN = 3 + (parseInt(hash(u.upn), 36) % 9);
  const detail = {
    block: x.Enabled === false ? 'Already blocked' : 'Account is enabled now', revoke: `Last sign-in ${relDays(x.DaysSinceSignIn)}`,
    convertShared: u.mailbox ? `Mailbox ${u.mailbox.StorageGB !== undefined ? u.mailbox.StorageGB + ' GB' : ''}`.trim() : 'User mailbox', managerAccess: st.manager ? `To ${st.manager}` : 'Pick the manager below',
    autoReply: 'Message below', hideGal: 'Shown in the address list now', removeForwarding: fw ? `Forwards to ${fw.ForwardsTo}` : 'No forwarding set',
    oneDrive: u.onedrive ? `${u.onedrive.StorageGB !== undefined ? u.onedrive.StorageGB + ' GB in OneDrive' : 'Has a OneDrive'}` : 'Script to copy', removeGroups: `About ${grpN} cloud groups`,
    retire: u.devices.length ? u.devices.map(d => d.Device).join(', ') : 'No managed devices', removeLicences: lic.length ? lic.join(', ') : 'No licences', resetMfa: u.mfa && u.mfa.Methods ? u.mfa.Methods : 'Registered methods'
  };
  const doneN = Object.keys(st.done).filter(k => st.done[k] && st.done[k].ok).length;
  const steps = LEAVER_STEPS.map((s, i) => {
    const d = st.done[s.a]; const def = ACTIONS[s.a];
    const stt = d ? (d.running ? '<span class="spin"></span>' : d.ok ? icon('check', 16) : icon('warn', 16)) : `<span class="num">${i + 1}</span>`;
    return `<li class="lv-step ${d ? (d.running ? 'run' : d.ok ? 'ok' : 'bad') : ''} ${st.on[s.a] ? '' : 'skip'}" data-step="${s.a}"><span class="lv-st">${stt}</span><div class="lv-main"><div class="t1">${esc(def.label)}${def.undo ? '<span class="tag t-grey">undo</span>' : ''}${def.exo ? '<span class="tag t-slate">Exchange</span>' : ''}${s.optional ? '<span class="tag t-amber">optional</span>' : ''}</div><div class="t2">${esc(d && !d.running ? d.result : s.why)}</div></div><div class="lv-detail">${esc(detail[s.a] || '')}</div><button class="switch ${st.on[s.a] ? 'on' : ''}" role="switch" aria-checked="${!!st.on[s.a]}" aria-label="Include ${esc(def.label)}" data-lvsw="${s.a}"${d ? ' disabled' : ''}></button></li>`;
  }).join('');
  const total = LEAVER_STEPS.filter(s => st.on[s.a]).length;
  window.afterRender = main => {
    $$('[data-lvsw]', main).forEach(b => b.onclick = () => { st.on[b.dataset.lvsw] = !st.on[b.dataset.lvsw]; render(true); });
    const mg = $('#lv-m', main); if (mg) mg.onchange = () => { st.manager = mg.value.trim(); if (!st.msgEdited) st.message = defaultMsg(); render(true); };
    const ms = $('#lv-msg', main); if (ms) ms.onchange = () => { st.message = ms.value; st.msgEdited = true; };
    const rs = $('#lv-r', main); if (rs) rs.oninput = () => { st.reason = rs.value; };
    const go2 = $('#lv-go', main); if (go2) go2.onclick = () => runLeaver(u, st);
    const cp = $('#lv-copy', main); if (cp) cp.onclick = () => { const txt = `Leaver: ${u.name} (${u.upn})\nReason: ${st.reason}\n` + LEAVER_STEPS.filter(s => st.done[s.a]).map(s => `- ${ACTIONS[s.a].label}: ${st.done[s.a].result}`).join('\n'); try { navigator.clipboard.writeText(txt); } catch (e) { } toast('Summary copied for the ticket'); };
  };
  const finished = doneN && LEAVER_STEPS.every(s => !st.on[s.a] || (st.done[s.a] && !st.done[s.a].running));
  const users = [...Store.users.values()].filter(v => v.user && v.user.Type === 'Member' && v.upn !== u.upn).slice(0, 400);
  return `<div class="crumbs"><a href="#/leaver">Leavers</a>${icon('chev', 12)}<span>${esc(u.name)}</span></div>
    <div class="ent"><div class="av" style="background:${colourFor(u.name)};border-radius:50%">${esc(initials(u.name))}</div><div><h1>${esc(u.name)} is leaving</h1><div class="sub">${esc(x.JobTitle || '')}${x.JobTitle ? ' · ' : ''}${esc(u.upn)}</div></div>
    <div class="actions"><button class="btn" data-go="#/user/${encodeURIComponent(u.upn)}">${icon('user', 15)} Open their page</button>${finished ? `<button class="btn" id="lv-copy">${icon('copy', 15)} Copy summary</button>` : ''}</div></div>
    ${Act.enabled() ? '' : `<div class="gapnote mt">${icon('lock', 15)} Actions are off, so this is a checklist. <a href="#/settings/actions">Turn actions on</a> to run it from here.</div>`}
    <div class="cols c-wide mt lv-cols"><section class="panel"><div class="ph"><h2>Steps</h2><span class="sub">${doneN ? `${doneN} of ${total} done` : `${total} steps, in this order`}</span></div><ol class="lv-steps">${steps}</ol></section>
    <section class="panel"><div class="ph"><h2>Handover</h2></div><div class="pb lv-form">
      <div class="row"><label class="lbl" for="lv-m">Manager</label><input class="field" id="lv-m" list="lvUsers" value="${esc(st.manager)}" placeholder="Who takes over their mail and files"><datalist id="lvUsers">${users.map(v => `<option value="${esc(v.upn)}">${esc(v.name)}</option>`).join('')}</datalist></div>
      <div class="row"><label class="lbl" for="lv-msg">Auto-reply</label><textarea class="field" id="lv-msg">${esc(st.message)}</textarea></div>
      <div class="row"><label class="lbl" for="lv-r">Reason</label><input class="field" id="lv-r" value="${esc(st.reason)}" placeholder="e.g. Leaver, ticket HR-2291"></div>
      <button class="btn primary wide" id="lv-go"${doneN && finished ? ' disabled' : ''}>${icon('bolt', 15)} ${finished ? 'Finished' : `Run ${total} steps`}</button>
      <p class="faint" style="margin:10px 0 0;font-size:12px">Each step is logged in Activity with its undo. If one fails the rest carry on and you can retry it.</p></div></section></div>`;
});
async function runLeaver(u, st) {
  if (!Act.enabled()) return Act.off();
  if (!st.reason.trim()) { const r = $('#lv-r'); if (r) r.focus(); toast('Give a reason so the log makes sense later', true); return; }
  if (st.on.managerAccess && !st.manager) { const m = $('#lv-m'); if (m) m.focus(); toast('Pick the manager first', true); return; }
  for (const s of LEAVER_STEPS) {
    if (!st.on[s.a] || (st.done[s.a] && st.done[s.a].ok)) continue;
    st.done[s.a] = { running: true }; if (currentRoute().name === 'leaver') render(true);
    const fw = Store.rows('ExoForwarding').find(r => String(r.Mailbox).toLowerCase() === u.upn.toLowerCase());
    const x = u.user || {};
    const r = await Act.run(s.a, { upn: u.upn, name: u.name }, st.reason, { manager: st.manager, message: st.message, forwardsTo: fw ? fw.ForwardsTo : null, blocked: x.Enabled === false, licences: +x.Licences || 0, devices: u.devices.length, groups: 3 + (parseInt(hash(u.upn), 36) % 9) });
    st.done[s.a] = { ok: r.ok, result: r.result };
    if (currentRoute().name === 'leaver') render(true);
  }
  toast(`${u.name}: leaver steps done`);
}
function leaverPicker() {
  const users = [...Store.users.values()].filter(v => v.user && v.user.Type === 'Member');
  const likely = users.filter(v => v.user.Enabled === false && (v.user.Licences > 0)).concat(users.filter(v => v.user.Enabled !== false && v.user.DaysSinceSignIn > 60)).slice(0, 8);
  const seen = new Set(); const recent = Act.log().filter(a => (a.action === 'block' || a.action === 'convertShared') && !seen.has(a.target) && seen.add(a.target)).slice(0, 5);
  window.afterRender = main => { const i = $('#lv-pick', main); if (i) { i.onchange = () => { const v = i.value.trim(); if (Store.users.has(v.toLowerCase())) go('#/leaver/' + encodeURIComponent(v)); }; i.focus(); } };
  return head('Leavers', 'Everything that has to happen when someone leaves, in the right order, from one page. Pick the person to start.') +
    `<section class="panel"><div class="pb"><label class="filter big">${icon('search', 17)}<input id="lv-pick" list="lvAll" placeholder="Name or email of the person leaving"></label><datalist id="lvAll">${users.map(v => `<option value="${esc(v.upn)}">${esc(v.name)}</option>`).join('')}</datalist></div></section>
    <div class="cols c2 mt"><section class="panel"><div class="ph"><h2>Might be leavers</h2><span class="sub">Blocked but still licensed, or not signed in for 60 days</span></div><div class="pb"><ul class="rows">${likely.map(v => `<li class="link" data-go="#/leaver/${encodeURIComponent(v.upn)}">${avatar(v.name, 26)}<div style="min-width:0"><div class="t1">${esc(v.name)}</div><div class="t2">${v.user.Enabled === false ? `Blocked, still holds ${plural(v.user.Licences, 'licence')}` : `Last sign-in ${esc(relDays(v.user.DaysSinceSignIn))}`}</div></div><span class="go">Start</span></li>`).join('') || '<div class="empty">Nobody stands out</div>'}</ul></div></section>
    <section class="panel"><div class="ph"><h2>Recently processed</h2><a class="more" href="#/activity">Activity</a></div><div class="pb"><ul class="rows">${recent.map(a => `<li>${avatar(whoName(a.target), 26)}<div style="min-width:0"><div class="t1">${esc(whoName(a.target))}</div><div class="t2">${esc(a.label)} · ${esc(timeAgo(a.when))} by ${esc(whoName(a.by))}</div></div></li>`).join('') || '<div class="empty">No leavers processed yet</div>'}</ul></div></section></div>`;
}

// ---------------------------------------------------------------------------------------------
// Config history (TenantTrail, folded in): what changed in the policies that matter, and who did it
// ---------------------------------------------------------------------------------------------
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
      <div class="cf-foot">${esc(c.Area)} · ${/^Not in/.test(c.Who) ? 'Not found in the audit log for this window' : `Changed by ${esc(c.Who)}`}${c.Area === 'Conditional Access' ? ` · <a href="#/insights/whatif">Test it in What if</a>` : ''}</div></div></article>`;
  };
  return head('Config history', 'Every change to Conditional Access, named locations, authentication, tenant settings, compliance and device configuration, with who made it. AEV saves a copy of these policies at each refresh and compares.', refreshBtn()) +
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
  return `<section class="panel mt"><div class="ph"><h2>Recent sign-ins</h2><span class="sub">Errors explained</span><a class="more" href="#/people/signins">All sign-in errors</a></div><div class="pb"><ul class="rows si-rows">${rows.map(r => `<li><span class="ico ${r.Result === 'Failed' ? 'bad' : 'ok'}">${icon(r.Result === 'Failed' ? 'warn' : 'check', 15)}</span><div style="min-width:0"><div class="t1">${esc(r.App)} <span class="faint">· ${esc(r.Client)} · ${esc(r.Country)}</span></div><div class="t2">${r.Result === 'Failed' ? `${codeTag(r.Code)} ${esc(r.Meaning)}` : 'Signed in'}</div></div><span class="when">${esc(timeAgo(r.When))}</span></li>`).join('')}</ul></div></section>`;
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
    `<div class="mt">${section('ExoForwarding', { cols: ['Mailbox', 'ForwardsTo', 'External', 'KeepsCopy', 'Act'], rows: fw.map(f => Object.assign({}, f, { Act: '' })), labels: { ForwardsTo: 'Forwards to', KeepsCopy: 'Keeps a copy', Act: ' ' }, fmt: { External: v => v ? '<span class="tag t-red">Outside</span>' : '<span class="tag t-grey">Internal</span>', Act: (v, r) => Act.btn('removeForwarding', { upn: r.Mailbox, name: whoName(r.Mailbox) }, { params: { forwardsTo: r.ForwardsTo }, label: 'Remove' }) } })}</div>` +
    `<div class="cols c2 mt"><div>${section('ExoTransportRules', { fmt: { Bypass: v => v ? '<span class="tag t-amber">Bypasses spam</span>' : '' } })}</div><div>${section('ExoDelegations', { link: r => '#/user/' + encodeURIComponent(r.Delegate) })}</div></div>` +
    `<div class="cols c2 mt"><div>${section('ExoConnectors')}</div><div>${section('ExoDkim', { fmt: { Enabled: v => v ? '<span class="tag t-green">On</span>' : '<span class="tag t-red">Off</span>' } })}</div></div>`;
}

// ---------------------------------------------------------------------------------------------
// Query: ask a question of the estate, save it as a view, pin it to Today
// ---------------------------------------------------------------------------------------------
const Q_SOURCES = { people: { label: 'People', key: 'Users', link: r => '#/user/' + encodeURIComponent(r.UPN) }, devices: { label: 'Devices', key: 'Devices', link: r => '#/device/' + encodeURIComponent(r.Device) }, apps: { label: 'App credentials', key: 'Credentials' }, signins: { label: 'Sign-ins', key: 'SignInLog', link: r => '#/user/' + encodeURIComponent(r.UPN) }, guests: { label: 'Guests', key: 'Guests' }, admins: { label: 'Admin roles', key: 'PrivilegedRoles' } };
const Q_PRESETS = [
  { id: 'disabled-licensed', name: 'Blocked but still licensed', src: 'people', conds: [['Enabled', 'is', 'false'], ['Licences', '>', '0']] },
  { id: 'stale-90', name: 'Members not seen for 90 days', src: 'people', conds: [['Type', 'is', 'Member'], ['DaysSinceSignIn', '>', '90']] },
  { id: 'win-noncompliant', name: 'Windows devices not compliant', src: 'devices', conds: [['OS', 'is', 'Windows'], ['Compliance', 'is not', 'Compliant']] },
  { id: 'unencrypted', name: 'Devices not encrypted', src: 'devices', conds: [['Encrypted', 'is', 'false']] },
  { id: 'ca-blocked', name: 'Sign-ins blocked by Conditional Access', src: 'signins', conds: [['Code', 'is', '53003']] },
  { id: 'mfa-denied', name: 'MFA denied or failed', src: 'signins', conds: [['Code', 'is', '500121']] }
];
const Query = {
  views() { try { return JSON.parse(localStorage.getItem('aev2:views') || '[]'); } catch (e) { return []; } },
  saveViews(v) { try { localStorage.setItem('aev2:views', JSON.stringify(v)); } catch (e) { } },
  cur: null,
  test(r, [f, op, val]) {
    const v = r[f]; const s = String(v === null || v === undefined ? '' : v).toLowerCase(); const w = String(val || '').toLowerCase();
    if (op === 'is') return s === w; if (op === 'is not') return s !== w; if (op === 'contains') return s.includes(w); if (op === 'does not contain') return !s.includes(w);
    if (op === '>') return +v > +val; if (op === '<') return +v < +val; if (op === 'is empty') return s === ''; if (op === 'is set') return s !== '';
    return true;
  }
};
route('query', arg => {
  const preset = Q_PRESETS.find(p => p.id === arg) || Query.views().find(v => v.id === arg);
  if (preset && (!Query.cur || Query.cur.id !== preset.id)) Query.cur = JSON.parse(JSON.stringify(preset));
  if (!Query.cur) Query.cur = JSON.parse(JSON.stringify(Q_PRESETS[0]));
  const q = Query.cur; const src = Q_SOURCES[q.src]; const all = Store.rows(src.key);
  const fields = Object.keys(all[0] || {}).filter(k => !k.startsWith('_') && typeof (all[0] || {})[k] !== 'object');
  const rows = all.filter(r => q.conds.every(c => Query.test(r, c)));
  const ops = ['is', 'is not', 'contains', 'does not contain', '>', '<', 'is empty', 'is set'];
  const views = Query.views();
  window.afterRender = main => {
    $('#q-src', main).onchange = e => { q.src = e.target.value; q.conds = []; q.id = null; render(true); };
    $$('[data-qc]', main).forEach(el => el.onchange = () => { const [i, j] = el.dataset.qc.split(':').map(Number); q.conds[i][j] = el.value; q.id = null; render(true); });
    $$('[data-qx]', main).forEach(b => b.onclick = () => { q.conds.splice(+b.dataset.qx, 1); render(true); });
    $('#q-add', main).onclick = () => { q.conds.push([fields[0], 'is', '']); render(true); };
    $('#q-save', main).onclick = () => Dialog.open(`<h3>Save this view</h3><p>It shows in Your views, and pinned views appear on Today with their count.</p><div class="row"><label class="lbl" for="qv-n">Name</label><input class="field" id="qv-n" value="${esc(q.name || '')}"></div><div class="btns"><button class="btn" id="qv-c">Cancel</button><button class="btn primary" id="qv-ok">Save and pin</button></div>`, d => {
      $('#qv-c', d).onclick = () => Dialog.close();
      $('#qv-ok', d).onclick = () => { const name = $('#qv-n', d).value.trim(); if (!name) return; const v = Query.views().filter(x => x.name !== name); const id = 'v' + hash(name + Date.now()); v.push({ id, name, src: q.src, conds: q.conds, pinned: true }); Query.saveViews(v); q.id = id; q.name = name; Dialog.close(); toast('Saved and pinned to Today'); render(true); };
    });
    $$('[data-qpin]', main).forEach(b => b.onclick = () => { const v = Query.views(); const x = v.find(y => y.id === b.dataset.qpin); if (x) x.pinned = !x.pinned; Query.saveViews(v); render(true); });
  };
  return head('Query', 'Ask a question of everything AEV read. Save it as a view and pin it to Today.', `<button class="btn primary" id="q-save">${icon('check', 15)} Save view</button>`) +
    `<div class="q-wrap"><aside class="panel q-side"><div class="ph"><h2>Start from</h2></div><ul class="q-list">${Q_PRESETS.map(p => `<li class="${q.id === p.id ? 'on' : ''}" data-go="#/query/${p.id}">${esc(p.name)}</li>`).join('')}</ul>${views.length ? `<div class="ph"><h2>Your views</h2></div><ul class="q-list">${views.map(v => `<li class="${q.id === v.id ? 'on' : ''}" data-go="#/query/${v.id}">${esc(v.name)}<button class="pin ${v.pinned ? 'on' : ''}" data-qpin="${v.id}" title="Pin to Today">${icon('check', 12)}</button></li>`).join('')}</ul>` : ''}</aside>
    <div><section class="panel q-build"><div class="pb"><div class="q-row"><span class="q-w">Show</span><select class="field" id="q-src">${Object.entries(Q_SOURCES).map(([k, s]) => `<option value="${k}"${k === q.src ? ' selected' : ''}>${esc(s.label)}</option>`).join('')}</select><span class="q-w">where</span></div>
      ${q.conds.map((c, i) => `<div class="q-row"><span class="q-w">${i ? 'and' : ''}</span><select class="field" data-qc="${i}:0">${fields.map(f => `<option${f === c[0] ? ' selected' : ''}>${esc(f)}</option>`).join('')}</select><select class="field" data-qc="${i}:1">${ops.map(o => `<option${o === c[1] ? ' selected' : ''}>${o}</option>`).join('')}</select>${/empty|set/.test(c[1]) ? '<span></span>' : `<input class="field" data-qc="${i}:2" value="${esc(c[2])}">`}<button class="btn sm ghost" data-qx="${i}" aria-label="Remove this condition">${icon('x', 13)}</button></div>`).join('')}
      <button class="btn sm" id="q-add">Add a condition</button><span class="q-count"><b>${num(rows.length)}</b> of ${num(all.length)} match</span></div></section>
    <div class="mt">${Table.html(rows, { name: 'q-' + q.src, link: src.link, cols: fields.slice(0, 9) })}</div></div></div>`;
});
function pinnedViews() {
  const v = Query.views().filter(x => x.pinned); if (!v.length) return '';
  return `<div class="cols c3 mt">${v.slice(0, 3).map(x => { const s = Q_SOURCES[x.src]; const c = Store.rows(s.key).filter(r => x.conds.every(k => Query.test(r, k))).length; return `<section class="panel pin-view link" data-go="#/query/${x.id}"><div class="pb"><div class="faint">${esc(s.label)}</div><div class="pv-n">${num(c)}</div><div class="t1">${esc(x.name)}</div></div></section>`; }).join('')}</div>`;
}

// ---------------------------------------------------------------------------------------------
// Activity: AEV's own log of what it changed, with undo
// ---------------------------------------------------------------------------------------------
route('activity', () => {
  const log = Act.log();
  const today = log.filter(a => new Date(a.when) > Date.now() - 864e5).length;
  return head('Activity', 'Everything AEV has changed in this tenant, who did it and why. Kept on this PC. Undo where Microsoft allows it.', `<button class="btn" data-go="#/settings/actions">${icon('settings', 15)} Action settings</button>`) +
    `<div class="mt">${kpiStrip([{ label: 'Actions', value: num(log.length), detail: 'logged on this PC', state: 'info' }, { label: 'Last 24 hours', value: num(today), detail: 'actions taken', state: 'info' }, { label: 'Can be undone', value: num(log.filter(a => a.undo && !a.undone && a.ok).length), detail: 'from this page', state: 'info' }, { label: 'Failed', value: num(log.filter(a => !a.ok).length), detail: 'check the message', state: log.some(a => !a.ok) ? 'warn' : 'good' }])}</div>` +
    (log.length ? `<section class="panel mt"><ul class="act-log">${log.map(a => `<li class="${a.ok ? '' : 'bad'} ${a.undone ? 'undone' : ''}"><span class="ico">${icon((ACTIONS[a.action] || {}).icon || 'bolt', 15)}</span><div style="min-width:0"><div class="t1">${esc(a.label)} <span class="faint">·</span> <a href="#/user/${encodeURIComponent(a.target)}">${esc(whoName(a.target) || a.target)}</a>${a.undone ? ' <span class="tag t-grey">undone</span>' : ''}${a.ok ? '' : ' <span class="tag t-red">failed</span>'}</div><div class="t2">${esc(a.result)} · “${esc(a.reason)}”</div></div><span class="who">${avatar(whoName(a.by), 20)}${esc(whoName(a.by))}</span><span class="when">${esc(timeAgo(a.when))}</span>${a.undo && !a.undone && a.ok ? `<button class="btn sm" data-undo="${esc(a.id)}">${icon('refresh', 13)} ${esc(UNDO_LABEL[a.undo.action] || 'Undo')}</button>` : '<span></span>'}</li>`).join('')}</ul></section>` : `<div class="empty mt">Nothing yet. Actions you take show here with an undo.</div>`);
});
function undoDialog(id) {
  const a = Act.log().find(x => x.id === id); if (!a || !a.undo) return;
  if (!Act.enabled()) return Act.off();
  Dialog.open(`<h3>${esc(UNDO_LABEL[a.undo.action] || 'Undo')}</h3><p>Undo <b>${esc(a.label.toLowerCase())}</b> for ${esc(a.target)}, done ${esc(timeAgo(a.when))} by ${esc(whoName(a.by))}.</p><div class="row"><label class="lbl" for="un-r">Reason</label><textarea class="field" id="un-r" placeholder="e.g. Done by mistake"></textarea></div>
    <div class="btns"><button class="btn" id="un-c">Cancel</button><button class="btn primary" id="un-ok">${esc(UNDO_LABEL[a.undo.action] || 'Undo')}</button></div>`, d => {
    $('#un-c', d).onclick = () => Dialog.close();
    $('#un-ok', d).onclick = async () => { const r = $('#un-r', d).value.trim(); if (!r) { toast('Give a reason', true); return; } const b = $('#un-ok', d); b.disabled = true; b.innerHTML = '<span class="spin"></span> Working'; const res = await Act.run(a.undo.action, { upn: a.undo.upn || a.target, name: whoName(a.target) }, r, a.undo.params || {}, a.id); Dialog.close(); toast(res.ok ? res.result : 'Undo failed: ' + res.result, !res.ok); render(true); };
  });
}
