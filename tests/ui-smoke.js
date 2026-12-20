// UI smoke test for the 2.0 interface: serves ui/, opens every page on the demo data in light and dark,
// and fails on any script error or empty page. Run: node tests/ui-smoke.js (needs Playwright).
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const root = path.join(__dirname, '..', 'ui');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png' };
const server = http.createServer((req, res) => { const p = path.join(root, decodeURIComponent(req.url.split('?')[0])); if (!p.startsWith(root) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { res.writeHead(404); return res.end(); } res.writeHead(200, { 'Content-Type': types[path.extname(p)] || 'application/octet-stream' }); fs.createReadStream(p).pipe(res); }).listen(0);
const routes = ['today', 'fix', 'fix/sev/High', 'insights', 'insights/whatif', 'insights/gaps', 'insights/signins', 'insights/score', 'people', 'people/admins', 'people/mfa', 'people/guests', 'people/risk', 'people/signins', 'people/access', 'devices', 'devices/health', 'devices/defender', 'devices/apple', 'devices/apps', 'devices/autopilot', 'devices/rooms', 'apps', 'apps/permissions', 'apps/dormant', 'apps/registrations', 'apps/consent', 'groups', 'data', 'data/copilot', 'data/email', 'data/mail', 'data/storage', 'data/labels', 'data/exchange', 'licences', 'licences/renewals', 'licences/waste', 'azure', 'azure/cost', 'azure/exposure', 'azure/backup', 'azure/keyvault', 'azure/governance', 'azure/servers', 'azure/patching', 'tenant', 'tenant/messages', 'tenant/tenant', 'changes', 'frameworks', 'frameworks/cis', 'frameworks/scuba', 'frameworks/zt', 'frameworks/custom', 'reports', 'toolbox', 'tool/ca-matrix', 'tool/secret-expiry', 'tool/dynamic-groups', 'tool/change', 'portfolio', 'permissions', 'settings', 'user/alex.morgan@harbourline.example', 'device/HBL-LT-0001', 'app/Legacy Sync App', 'group/All Corporate', 'leaver', 'leaver/alex.morgan@harbourline.example', 'config', 'query', 'query/win-noncompliant', 'query/ca-blocked', 'activity', 'settings/actions'];
(async () => {
  const port = server.address().port; const b = await chromium.launch(); let fails = 0;
  for (const theme of ['light', 'dark']) {
    const p = await b.newPage({ viewport: { width: 1440, height: 900 } }); const errs = [];
    p.on('pageerror', e => errs.push(e.message));
    await p.goto(`http://localhost:${port}/index.html?theme=${theme}#/today`); await p.waitForTimeout(1200);
    for (const r of routes) {
      await p.evaluate(h => { location.hash = h; }, '#/' + r); await p.waitForTimeout(r.startsWith('tool/') ? 1500 : 250);
      const len = await p.evaluate(() => document.querySelector('.page') ? document.querySelector('.page').innerText.length : 0);
      if (len < 80) { console.log(`FAIL ${theme} ${r}: page is empty`); fails++; }
      const bad = await p.evaluate(() => { const t = document.querySelector('#main').innerText; const m = t.match(/.{0,40}(This page hit a problem|undefined|NaN|\[object Object\]).{0,40}/); return m ? m[0] : ''; });
      if (bad) { console.log(`FAIL ${theme} ${r}: ${bad.replace(/\n/g, ' ')}`); fails++; }
    }
    for (const e of errs) { console.log(`FAIL ${theme}: ${e}`); fails++; }
    await p.close();
  }
  await b.close(); server.close();
  console.log(fails ? `${fails} failure(s)` : `UI smoke test passed: ${routes.length} pages x 2 themes`); process.exit(fails ? 1 : 0);
})();
