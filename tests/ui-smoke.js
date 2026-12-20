// UI smoke test for the 2.0 interface: serves ui/, opens every page on the demo data in light and dark,
// and fails on any script error or empty page. Run: node tests/ui-smoke.js (needs Playwright).
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const root = path.join(__dirname, '..', 'ui');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.woff2': 'font/woff2', '.svg': 'image/svg+xml', '.png': 'image/png' };
const server = http.createServer((req, res) => { const p = path.join(root, decodeURIComponent(req.url.split('?')[0])); if (!p.startsWith(root) || !fs.existsSync(p) || fs.statSync(p).isDirectory()) { res.writeHead(404); return res.end(); } res.writeHead(200, { 'Content-Type': types[path.extname(p)] || 'application/octet-stream' }); fs.createReadStream(p).pipe(res); }).listen(0);
const routes = ['today', 'dashboards', 'fix', 'insights', 'people', 'people/admins', 'people/mfa', 'people/guests', 'people/risk', 'people/unused', 'devices', 'devices/updates', 'devices/defender', 'devices/apple', 'apps', 'apps/credentials', 'apps/permissions', 'apps/dormant', 'groups', 'groups/teams', 'data', 'data/oversharing', 'data/email', 'data/forwarding', 'data/storage', 'data/labels', 'licences', 'licences/renewals', 'licences/waste', 'azure', 'tenant', 'changes', 'changes/3', 'frameworks', 'frameworks/ce', 'frameworks/scuba', 'frameworks/cis', 'frameworks/zt', 'reports', 'toolbox', 'tool/ca-matrix', 'tool/secret-expiry', 'tool/dynamic-groups', 'portfolio', 'permissions', 'user/alex.morgan@harbourline.example', 'device/HBL-LT-0001', 'app/Legacy Sync App', 'group/SG-Finance'];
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
    }
    for (const e of errs) { console.log(`FAIL ${theme}: ${e}`); fails++; }
    await p.close();
  }
  await b.close(); server.close();
  console.log(fails ? `${fails} failure(s)` : `UI smoke test passed: ${routes.length} pages x 2 themes`); process.exit(fails ? 1 : 0);
})();
