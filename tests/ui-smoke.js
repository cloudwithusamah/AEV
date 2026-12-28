// UI test for the 2.0 interface. Serves ui/, opens every page on the demo data in every theme, then opens
// everything on each page that says it opens, and fails on script errors, empty pages, bad text or dead links.
// Run: node tests/ui-smoke.js [data.json] (needs Playwright). QUICK=1 checks pages only.
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const root = path.join(__dirname, '..', 'ui'); const dataFile = process.argv[2];
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png' };
const server = http.createServer((req, res) => { const u = decodeURIComponent(req.url.split('?')[0]); const p = dataFile && u === '/test-data.json' ? path.resolve(dataFile) : path.join(root, u); if ((!p.startsWith(root) && p !== path.resolve(dataFile || '.')) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { res.writeHead(404); return res.end(); } res.writeHead(200, { 'Content-Type': types[path.extname(p)] || 'application/octet-stream' }); fs.createReadStream(p).pipe(res); }).listen(0);
const U = 'alex.morgan@harbourline.example';
const routes = ['today', 'fix', 'fix/sev/High', 'fix/wins', 'fix/plan', 'fix/tidy', 'help', `help/${U}`, 'help/tom.hughes@harbourline.example', 'help/stolen', `help/stolen/${U}`, 'help/nobody', 'map', 'map/paths', 'reach', `reach/user/${U}`, 'reach/app/Legacy Sync App', 'boards', 'boards/security', 'boards/cost', 'boards/devices', 'people', 'people/admins', 'people/mfa', 'people/guests', 'people/risk', 'people/signins', 'people/access', 'people/emergency', 'groups', 'compare', 'leaver', `leaver/${U}`, 'starters', 'access', 'access/unusual', 'access/flow', 'access/coverage', 'access/impact', 'access/whatif', 'access/score', 'devices', 'devices/fleet', 'devices/health', 'devices/defender', 'devices/apple', 'devices/apps', 'devices/autopilot', 'devices/rooms', 'apps', 'apps/expiring', 'apps/permissions', 'apps/dormant', 'apps/registrations', 'apps/consent', 'data', 'data/copilot', 'data/email', 'data/mail', 'data/storage', 'data/labels', 'data/exchange', 'licences', 'licences/renewals', 'licences/waste', 'licences/planner', 'azure', 'azure/cost', 'azure/exposure', 'azure/backup', 'azure/keyvault', 'azure/governance', 'azure/servers', 'azure/patching', 'tenant', 'tenant/messages', 'tenant/tenant', 'deadlines', 'deadlines/calendar', 'deadlines/microsoft', 'deadlines/windows', 'history', 'history/0', 'config', 'changes', 'frameworks', 'frameworks/cis', 'frameworks/scuba', 'frameworks/zt', 'frameworks/questions', 'frameworks/custom', 'reports', 'ask', 'ask/guests not seen for 90 days', 'ask/purple monkeys', 'toolbox', 'tool/ca-matrix', 'tool/secret-expiry', 'tool/dynamic-groups', 'tool/change', 'portfolio', 'permissions', 'settings', `user/${U}`, 'device/HBL-LT-0001', 'app/Legacy Sync App', 'group/All Corporate', 'user/nobody', 'insights/whatif', 'activity'];
const BAD = /.{0,60}(This page hit a problem|This panel hit a problem|undefined|\bNaN\b|\[object |\(s\)|\(ies\)|Invalid Date).{0,40}/;
(async () => {
  const port = server.address().port; const b = await chromium.launch(); let fails = 0, opened = 0; const seen = new Set(); const say = m => { console.log('FAIL ' + m); fails++; };
  for (const theme of process.env.QUICK ? ['light'] : ['light', 'dark', 'black', 'contrast']) {
    const p = await b.newPage({ viewport: { width: 1440, height: 900 } }); let where = ''; p.on('pageerror', e => say(`${theme} ${where}: ${e.message} ${(e.stack || '').split('\n')[1] || ''}`)); p.on('console', m => { if (m.type() === 'error' && !/404/.test(m.text())) say(`${theme} ${where}: ${m.text().slice(0, 300)}`); });
    await p.goto(`http://localhost:${port}/index.html?theme=${theme}${dataFile ? '&data=test-data.json' : ''}#/today`); await p.waitForFunction(() => typeof Store !== 'undefined' && Store.d, null, { timeout: 60000 }); await p.waitForTimeout(500);
    for (const r of routes) {
      where = r; await p.evaluate(h => { location.hash = h; }, '#/' + r); await p.waitForTimeout(r.startsWith('tool/') ? 1200 : 160);
      const st = await p.evaluate(() => { const g = document.querySelector('.page'); return { len: g ? g.innerText.length : 0, t: document.querySelector('#main').innerText, w: document.querySelector('#main').scrollWidth - document.querySelector('#main').clientWidth }; });
      if (st.len < 60) say(`${theme} ${r}: page is empty`); const m = st.t.match(BAD); if (m && !(m[1] === '(s)' && r.startsWith('tool'))) say(`${theme} ${r}: ${m[0].replace(/\n/g, ' ')}`); if (st.w > 2) say(`${theme} ${r}: page is ${st.w}px too wide`);
      if (theme !== 'light' || process.env.QUICK) continue;
      const res = await p.evaluate(({ BADs, known }) => {
        const bad = new RegExp(BADs), out = [], k = new Set(known); let n = 0;
        const go = [...document.querySelectorAll('#main [data-go], #main a[href^="#/"]')].map(e => e.dataset.go || e.getAttribute('href')); for (const g of new Set(go)) { const nm = g.replace(/^#\//, '').split('/')[0]; if (!Routes[nm] && !MOVED[nm]) out.push('dead link ' + g); }
        for (const e of document.querySelectorAll('#main [data-peek]')) { const s = e.dataset.peek; if (!s) { out.push('empty data-peek on ' + e.outerHTML.slice(0, 90)); continue; } const stable = !/^@/.test(s); if (stable && k.has(s)) continue; k.add(s); if (n > 220) break; n++; let v; try { v = Peek.resolve(s); } catch (x) { out.push(`${s.slice(0, 60)} threw ${x.message}`); continue; } if (!v) { out.push(`${s.slice(0, 80)} opens nothing, on ${e.outerHTML.slice(0, 100)}`); continue; } const d = document.createElement('div'); d.innerHTML = [esc(v.title), v.sub, v.tags, v.body].join(' '); const t = d.textContent; const m = t.match(bad); if (m) out.push(`${s.slice(0, 60)}: ${m[0]}`); if (t.trim().length < 12) out.push(`${s.slice(0, 60)} is nearly empty`); }
        return { out, n, k: [...k].filter(s => !/^@/.test(s)) };
      }, { BADs: BAD.source, known: [...seen] });
      res.k.forEach(x => seen.add(x)); opened += res.n; [...new Set(res.out)].slice(0, 8).forEach(o => say(`${r}: ${o}`));
    }
    await p.close();
  }
  await b.close(); server.close(); console.log(fails ? `${fails} failure(s)` : `UI test passed: ${routes.length} pages${process.env.QUICK ? '' : ' x 4 themes'}, ${opened} things opened`); process.exit(fails ? 1 : 0);
})();
