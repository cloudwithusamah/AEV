/* AEV 2.0 start-up: theme, title bar, keyboard, and loading the model from the host (or the demo file). */
'use strict';
(function () {
  let theme = 'light';
  try { theme = localStorage.getItem('aev2:theme') || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'); } catch (e) { }
  const q = new URLSearchParams(location.search);
  if (q.get('theme')) theme = q.get('theme');
  document.documentElement.dataset.theme = theme;
  hydrateIcons(document);

  function load(d) {
    Store.load(d); State.load();
    $('#tenantPill').style.visibility = '';
    $('#tenantName').textContent = d.tenant.name;
    $('#tenantSub').innerHTML = esc(d.tenant.domain) + (d.demo ? '<span class="demo-chip">DEMO</span>' : '');
    $('#tenantAv').textContent = initials(d.tenant.name);
    if (d.demo) seedDemoState();
    renderNav();
    if (!location.hash) location.hash = '#/today'; else render();
  }
  window.addEventListener('hashchange', render);

  // Before there is a model: the welcome screen and the progress screen
  function showWelcome(error) {
    $('#sidebar').innerHTML = '';
    $('#main').innerHTML = `<div class="welcome"><div class="w-card">
      <div class="logo big" aria-hidden="true">${$('.logo').innerHTML}</div>
      <h1>See your whole Microsoft estate in one window</h1>
      <p>Entra ID, Microsoft 365, Intune, Defender and Azure, read-only. AEV signs in as you and talks only to Microsoft: nothing leaves this PC.</p>
      ${error ? `<div class="gap" style="margin:0 0 16px">${esc(error)}</div>` : ''}
      <div class="w-actions"><button class="btn primary lg" id="wSignIn">${icon('user', 18)} Sign in with Microsoft</button><button class="btn lg" id="wDemo">${icon('play', 18)} Explore the demo tenant</button></div>
      <div class="w-foot"><a href="#" id="wPerms">What AEV can read</a> · <a href="#" id="wApp">Use my own app registration</a> · <a href="#" id="wClassic">Classic interface</a></div>
    </div></div>`;
    $('#wSignIn').onclick = () => Host.send({ type: 'signIn' });
    $('#wDemo').onclick = () => Host.send({ type: 'demo' });
    $('#wClassic').onclick = e => { e.preventDefault(); Host.send({ type: 'classic' }); };
    $('#wPerms').onclick = e => { e.preventDefault(); Host.send({ type: 'openUrl', url: 'https://github.com/cloudwithusamah/AEV/blob/main/docs/PERMISSIONS.md' }); };
    $('#wApp').onclick = e => { e.preventDefault(); Host.send({ type: 'openUrl', url: 'https://github.com/cloudwithusamah/AEV/blob/main/docs/PERMISSIONS.md#use-your-own-app-registration' }); };
  }
  function showProgress(text, pct) {
    let p = $('#progressView');
    if (!p) { $('#main').innerHTML = `<div class="welcome" id="progressView"><div class="w-card"><div class="logo big pulse" aria-hidden="true">${$('.logo').innerHTML}</div><h1>Reading your estate</h1><p id="pText"></p><div class="bar" style="height:8px;max-width:420px;margin:18px auto 0"><i id="pBar" style="width:0%;background:var(--brand)"></i></div><p class="faint" style="font-size:12.5px;margin-top:14px">AEV only reads. A large tenant takes a few minutes the first time.</p></div></div>`; p = $('#progressView'); }
    $('#pText').textContent = text || ''; $('#pBar').style.width = (pct || 0) + '%';
  }
  window.showWelcome = showWelcome; window.showProgress = showProgress;

  // Host messages: model, progress, theme
  if (Host.wv) {
    Host.wv.addEventListener('message', e => {
      const m = e.data || {};
      if (m.type === 'model') load(m.data);
      else if (m.type === 'welcome') showWelcome(m.error);
      else if (m.type === 'progress') showProgress(m.text, m.pct);
      else if (m.type === 'theme') toggleTheme(m.theme);
      else if (m.type === 'toast') toast(m.text);
    });
    Host.send({ type: 'ready', theme });
  } else {
    if (q.get('screen') === 'welcome') { showWelcome(); } else if (q.get('screen') === 'progress') { showProgress('Reading sample data: Conditional Access...', 46); } else
    fetch(q.get('data') || 'demo/aev-demo.json').then(r => r.json()).then(load).catch(err => { $('#main').innerHTML = `<div class="loading">Could not load the demo data: ${esc(err.message)}</div>`; });
  }
  fetch('toolbox/tools.json').then(r => r.json()).then(t => { TOOLS = t; if (currentRoute().name.startsWith('tool')) render(); }).catch(() => { });

  // Title bar and window buttons (the WPF window has no chrome of its own)
  $('#themeBtn').onclick = () => { toggleTheme(); const f = $('#toolFrame'); if (f) try { f.contentDocument.documentElement.dataset.theme = document.documentElement.dataset.theme; } catch (e) { } };
  $('#searchBox').onclick = () => Palette.open();
  $('#searchBox').onkeydown = e => { if (e.key === 'Enter') Palette.open(); };
  $('#scrim').onclick = () => Palette.close();
  $('#palInput').oninput = e => Palette.search(e.target.value);
  $('#palInput').onkeydown = e => Palette.key(e);
  $('#tenantPill').onclick = () => go('#/portfolio');
  $('#bellBtn').onclick = () => go('#/changes');
  $$('#winbtns button').forEach(b => b.onclick = () => Host.send({ type: 'window', action: b.dataset.win }));
  $('#titlebar').addEventListener('mousedown', e => { if (e.button === 0 && !e.target.closest('button,.search,.tenant-pill')) Host.send({ type: 'window', action: e.detail === 2 ? 'max' : 'drag' }); });
  document.addEventListener('keydown', e => {
    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); Palette.open(); }
    else if (e.key === 'F5') { e.preventDefault(); Host.send({ type: 'refresh' }); }
    else if (e.key === 'Escape') Palette.close();
    else if (e.altKey && e.key === 'ArrowLeft') history.back();
  });
})();
