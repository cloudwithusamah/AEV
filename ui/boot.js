/* AEV 2.0 start-up: theme, title bar, keyboard, and loading the model from the host (or the demo file). */
'use strict';
(function () {
  let theme = 'light';
  try { theme = localStorage.getItem('aev2:theme') || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'); } catch (e) { }
  const q = new URLSearchParams(location.search);
  if (q.get('theme')) theme = q.get('theme');
  if (!THEMES.includes(theme)) theme = 'light';
  document.documentElement.dataset.look = theme; document.documentElement.dataset.theme = theme === 'light' ? 'light' : 'dark';
  try { setAccent(localStorage.getItem('aev2:accent') || 'Blue'); if (localStorage.getItem('aev2:folded')) $('#app').classList.add('folded'); } catch (e) { }
  hydrateIcons(document);

  function load(d) {
    const first = !Store.d;
    $('#app').classList.remove('bare');
    State.init(first ? d.state : null); Peek.close(true); Store.load(d); Plan.load();
    if (d.demo && !d.snapshot) { seedDemoTracker(); Tracker.persist(); }
    $('#tenantPill').style.visibility = '';
    $('#tenantName').textContent = d.tenant.name;
    $('#tenantSub').innerHTML = esc(d.tenant.domain) + (d.demo ? '<span class="demo-tag">Demo</span>' : '');
    $('#tenantAv').textContent = initials(d.tenant.name);
    const bell = attentionItems().length; const b = $('#bellBadge'); b.hidden = !bell; b.textContent = bell > 9 ? '9+' : String(bell);
    Progress.steps = [];
    renderNav();
    if (!location.hash || location.hash === '#/') location.hash = '#/today'; else render(!first);
    if (!first) { const hadAzure = window._hadAzure; if (window._refreshing) toast('Refreshed'); else if (!hadAzure && Store.azure()) toast('Azure subscriptions and Arc servers added'); }
    window._refreshing = false; window._hadAzure = Store.azure(); if (first && !d.snapshot) Tour.offer();
  }
  window.addEventListener('hashchange', () => { closeFloating(); render(); });

  // Before there is a model: the welcome screen
  function showWelcome(error) {
    $('#sidebar').innerHTML = ''; $('#app').classList.add('bare');
    $('#main').innerHTML = `<div class="welcome"><div class="w-card">
      <div class="logo big" aria-hidden="true">${$('.logo').innerHTML}</div>
      <h1>Your whole Microsoft estate, in one window</h1>
      <p>Entra ID, Microsoft 365, Intune, Defender and Azure, read-only. AEV signs in as you and talks only to Microsoft. Nothing is uploaded anywhere.</p>
      ${error ? `<div class="callout amber" style="margin:0 0 18px;text-align:left">${icon('alert', 16)}<div>${esc(error)}</div></div>` : ''}
      <div class="w-actions"><button class="btn primary lg" id="wSignIn">${icon('user', 18)} Sign in with Microsoft</button><button class="btn lg" id="wDemo">${icon('play', 18)} Explore the demo tenant</button></div>
      <div class="w-points"><div>${icon('home', 20)}<b>Know where you stand</b>A health score, an estate map and what changed since yesterday.</div><div>${icon('fix', 20)}<b>Fix what matters</b>Every issue with why, how, a script, an owner and a due date.</div><div>${icon('tools', 20)}<b>Tools built in</b>35 azureblog.co.uk tools, already filled in with your tenant.</div></div>
      <div class="w-foot"><a href="#" id="wPerms">What AEV can read</a> <a href="#" id="wApp">Use your own app registration</a> <a href="#" id="wClassic">Classic interface</a></div>
    </div></div>`;
    hydrateIcons($('#main'));
    $('#wSignIn').onclick = () => Host.send({ type: 'signIn' });
    $('#wDemo').onclick = () => { if (Host.inApp()) Host.send({ type: 'demo' }); else fetch('demo/aev-demo.json').then(r => r.json()).then(load); };
    $('#wClassic').onclick = e => { e.preventDefault(); Host.send({ type: 'classic' }); };
    $('#wPerms').onclick = e => { e.preventDefault(); Host.send({ type: 'openUrl', url: 'https://github.com/cloudwithusamah/AEV/blob/main/docs/PERMISSIONS.md' }); };
    $('#wApp').onclick = e => { e.preventDefault(); Host.send({ type: 'openUrl', url: 'https://github.com/cloudwithusamah/AEV/blob/main/docs/PERMISSIONS.md#use-your-own-app-registration' }); };
  }

  // Progress: a full screen on the first read, a quiet line in the sidebar on a refresh
  const Progress = {
    steps: [],
    show(text, pct) {
      text = String(text || '').replace(/\.\.\.$/, '');
      if (text && this.steps[this.steps.length - 1] !== text) this.steps.push(text);
      if (Store.d) { const l = $('#liveState'); if (l) { l.classList.add('busy'); l.querySelector('span').textContent = `Refreshing: ${text.toLowerCase()} (${Math.round(pct || 0)}%)`; } return; }
      let p = $('#progressView');
      if (!p) { $('#sidebar').innerHTML = ''; $('#app').classList.add('bare'); $('#main').innerHTML = `<div class="welcome" id="progressView"><div class="w-card"><div class="logo big" aria-hidden="true">${$('.logo').innerHTML}</div><h1>Reading your estate</h1><p id="pText"></p><div class="progress-track"><i id="pBar" style="width:0%"></i></div><div class="steps" id="pSteps"></div><p class="faint" style="font-size:12.5px;margin-top:20px">AEV only reads. A large tenant takes a few minutes the first time, then refreshes are quicker.</p></div></div>`; }
      $('#pText').textContent = text; $('#pBar').style.width = (pct || 0) + '%';
      const recent = this.steps.slice(-12);
      $('#pSteps').innerHTML = recent.map((s, i) => `<div class="${i === recent.length - 1 ? 'now' : 'done'}">${i === recent.length - 1 ? icon('refresh', 14) : icon('check', 14)}${esc(s.replace(/^Reading /, ''))}</div>`).join('');
    }
  };
  // Asked for by the automatic Windows test: open every page, then the first few things on it
  async function selfTest() {
    const failed = []; let passed = 0; let at = ''; const onErr = e => failed.push(`${at}: ${e.message}`); window.addEventListener('error', onErr);
    const pages = NAV.flatMap(g => g.items.map(i => i.id)).concat(['fix/wins', 'fix/plan', 'map/paths', 'reach', 'compare', 'leaver', 'starters', 'groups', 'access/coverage', 'access/impact', 'people/admins', 'devices/health', 'apps/expiring', 'licences/planner', 'azure/cost', 'azure/servers', 'config', 'deadlines/windows', 'deadlines/calendar', 'fix/tidy', 'help/stolen', 'people/emergency', 'access/flow', 'devices/fleet', 'frameworks/questions', 'ask/guests not seen for 90 days']);
    for (const p of pages) { at = p; location.hash = '#/' + p; await new Promise(r => setTimeout(r, 350)); const t = $('.page') ? $('.page').innerText : ''; if (t.length < 60 || /hit a problem|undefined|NaN/.test(t)) failed.push(`${p}: ${t.length < 60 ? 'empty page' : 'bad text'}`); else passed++; for (const e of $$('#main [data-peek]').slice(0, 3)) { try { if (Peek.resolve(e.dataset.peek)) passed++; else failed.push(`${p}: something opens nothing`); } catch (x) { failed.push(`${p}: ${x.message}`); } } }
    try { if (docx('Test', asBuilt()).length > 5000) passed++; else failed.push('As-built document is empty'); if (pageHtml('Test', boardPack()).length > 2000) passed++; else failed.push('Board pack is empty'); const s = await snapshotFile(true); const hid = JSON.stringify(anonymise(Store.d)).toLowerCase(); if (s.length > 100000 && !hid.includes(Store.d.tenant.domain.toLowerCase())) passed++; else failed.push('The snapshot is wrong or shows the tenant name'); } catch (x) { failed.push('Documents: ' + x.message); }
    window.removeEventListener('error', onErr); at = ''; location.hash = '#/today'; await new Promise(r => setTimeout(r, 700)); return { passed, failed };
  }
  window.selfTest = selfTest; window.showWelcome = showWelcome; window.Progress = Progress;

  if (Host.wv) {
    Host.wv.addEventListener('message', e => {
      const m = e.data || {};
      if (m.type === 'model') load(m.data);
      else if (m.type === 'welcome') showWelcome(m.error);
      else if (m.type === 'progress') Progress.show(m.text, m.pct);
      else if (m.type === 'theme') toggleTheme(m.theme);
      else if (m.type === 'toast') toast(m.text);
      else if (m.type === 'lookup') Lookup.onResult(m);
      else if (m.type === 'error') toast(m.text, true);
      else if (m.type === 'update') { const e2 = document.createElement('div'); e2.className = 'tour-offer'; e2.innerHTML = `<b>AEV ${esc(m.version)} is out</b><button class="btn primary sm" data-y>Update now</button><button class="btn sm" data-n>Later</button>`; document.body.appendChild(e2); $('[data-y]', e2).onclick = () => { e2.remove(); Host.send({ type: 'update' }); }; $('[data-n]', e2).onclick = () => e2.remove(); }
      else if (m.type === 'selfTest') selfTest().then(r => Host.send(Object.assign({ type: 'selfTest' }, r)));
    });
    Host.send({ type: 'ready', theme: document.documentElement.dataset.theme, look: theme });
  } else if (window.AEV_SNAPSHOT) { document.documentElement.classList.add('snapshot'); load(window.AEV_SNAPSHOT); }
  else if (q.get('screen') === 'welcome') { showWelcome(); }
  else if (q.get('screen') === 'progress') {
    ['Signing in', 'Reading users', 'Reading guests', 'Reading licences', 'Reading MFA registration', 'Reading Conditional Access', 'Reading admin roles', 'Reading Intune devices', 'Reading Defender for Endpoint', 'Reading app registrations', 'Reading sharing links'].forEach((s, i) => Progress.show(s, i * 5.2));
  } else {
    fetch(q.get('data') || 'demo/aev-demo.json').then(r => r.json()).then(load).catch(err => { $('#main').innerHTML = `<div class="empty">Could not load the demo data: ${esc(err.message)}</div>`; });
  }
  if (window.AEV_LAND) Viz.dotsData = window.AEV_LAND; else fetch('data/land-dots.json').then(r => r.json()).then(x => { Viz.dotsData = x; if (Store.d && /^(today|access|boards)$/.test(currentRoute().name)) render(true); }).catch(() => { });
  if (!window.AEV_SNAPSHOT) fetch('toolbox/tools.json').then(r => r.json()).then(t => { TOOLS = t; if (Store.d && currentRoute().name.startsWith('tool')) render(); }).catch(() => { });

  // Title bar and window buttons (the WPF window has no chrome of its own)
  $('#themeBtn').onclick = () => toggleTheme();
  $('#searchBox').onclick = () => Store.d && Palette.open();
  $('#searchBox').onkeydown = e => { if (e.key === 'Enter' && Store.d) Palette.open(); };
  $('#scrim').onclick = () => closeFloating();
  $('#palInput').oninput = e => Palette.search(e.target.value);
  $('#palInput').onkeydown = e => Palette.key(e);
  $('#tenantPill').onclick = () => go('#/portfolio');
  $('#bellBtn').onclick = e => { e.stopPropagation(); if (Store.d) Notif.toggle(); };
  $('#refreshBtn').onclick = () => { window._refreshing = true; Host.act({ type: 'refresh' }, 'Refreshing the estate'); };
  $('#btnPrivacy').onclick = () => Store.d && Privacy.toggle();
  $('#settingsBtn').onclick = () => Store.d && go('#/settings');
  document.addEventListener('click', e => { if (!e.target.closest('#notif,#bellBtn')) $('#notif').classList.remove('on'); });
  $$('#winbtns button').forEach(b => b.onclick = () => Host.send({ type: 'window', action: b.dataset.win }));
  $('#titlebar').addEventListener('mousedown', e => { if (e.button === 0 && !e.target.closest('button,.search,.tenant')) Host.send({ type: 'window', action: e.detail === 2 ? 'max' : 'drag' }); });
  document.addEventListener('keydown', e => {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); if (Store.d) Palette.open(); }
    else if (e.key === 'F5') { e.preventDefault(); window._refreshing = true; Host.act({ type: 'refresh' }, 'Refreshing the estate'); }
    else if (e.key === 'Escape' && $('#colmenu')) $('#colmenu').remove();
    else if (e.key === 'Escape') { if ($('#palette').classList.contains('on') || $('#dialog').classList.contains('on') || $('#notif').classList.contains('on')) closeFloating(); else if (Tour.on) Tour.stop(); else if (Peek.isOpen()) Peek.close(); else if (Brief.on) Brief.stop(); else if (!Focus.close()) Present.stop(); }
    else if (e.key === 'F11') { e.preventDefault(); if (Store.d) Present.on ? Present.stop() : Present.start('executive'); }
    else if (e.altKey && e.key === 'ArrowLeft') history.back();
  });
})();
