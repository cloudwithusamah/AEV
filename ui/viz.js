/* AEV 2.0: the drawing kit. The estate drawn as a place, maps, networks, heatmaps, treemaps and small charts.
   Every mark carries data-peek, so every mark opens. Hand-drawn SVG, no libraries, nothing from the network. */
'use strict';

const AREA_COL = {
  identity: ['#8FB2F5', '#2F6BE0', '#2355BA'], security: ['#93A6C6', '#34507F', '#283F66'], devices: ['#83CDD3', '#0E8792', '#0B6C75'], apps: ['#C39BE2', '#8A3FC0', '#6F309D'],
  data: ['#8CC4E6', '#1478B4', '#0F6194'], licences: ['#F4E2BC', '#B97F12', '#96660C'], azure: ['#A9BEDF', '#5877A6', '#456189'], tenant: ['#93CFAD', '#23834F', '#1B6A3F']
};
const areaCol = id => (AREA_COL[id] || AREA_COL.security)[1];
const f1 = n => (+n).toFixed(1);

const Viz = {
  // ---- The estate: each area is a block of buildings. Height is how much is there, red roofs are high-priority issues.
  estate(areas, sel, W, H) {
    const u = 26, C = .866 * u, S = .5 * u, ox = 296, oy = 128; const P = (x, y, z) => f1(ox + (x - y) * C) + ',' + f1(oy + (x + y) * S - z * u);
    let g = '', pins = '';
    areas.forEach((a, i) => {
      const X = (i % 4) * 5, Y = Math.floor(i / 4) * 5, dim = sel && sel !== a.id, c = AREA_COL[a.id];
      const plate = [P(X, Y, 0), P(X + 4, Y, 0), P(X + 4, Y + 4, 0), P(X, Y + 4, 0)].join(' ');
      const spec = 'area|' + a.id; let b = '';
      if (a.live) b += `<polygon class="pl-l" points="${[P(X, Y + 4, 0), P(X + 4, Y + 4, 0), P(X + 4, Y + 4, -.25), P(X, Y + 4, -.25)].join(' ')}"/><polygon class="pl-r" points="${[P(X + 4, Y, 0), P(X + 4, Y + 4, 0), P(X + 4, Y + 4, -.25), P(X + 4, Y, -.25)].join(' ')}"/>`;
      b += `<polygon class="plate${a.live ? '' : ' ghost'}" points="${plate}"/>`;
      let roof = oy + (X + Y + 4) * S - 6;
      if (a.live) {
        const hs = a.heights; const tall = hs.map((h, k) => [h, k]).sort((p, q) => q[0] - p[0]).slice(0, Math.min(a.high, 9)).map(t => t[1]);
        const amber = hs.map((h, k) => [h, k]).sort((p, q) => q[0] - p[0]).slice(a.high, Math.min(a.high + Math.ceil(a.medium / 2), 9)).map(t => t[1]);
        hs.map((h, k) => ({ h, k, bx: k % 3, by: Math.floor(k / 3) })).sort((p, q) => (p.bx + p.by) - (q.bx + q.by)).forEach(t => {
          const x = X + .35 + t.bx * 1.17, y = Y + .35 + t.by * 1.17, w = .95, h = t.h; const r = tall.includes(t.k) ? 'var(--roof-bad)' : amber.includes(t.k) ? 'var(--roof-warn)' : c[0];
          b += `<polygon points="${[P(x, y + w, 0), P(x + w, y + w, 0), P(x + w, y + w, h), P(x, y + w, h)].join(' ')}" fill="${c[1]}"/><polygon points="${[P(x + w, y, 0), P(x + w, y + w, 0), P(x + w, y + w, h), P(x + w, y, h)].join(' ')}" fill="${c[2]}"/><polygon points="${[P(x, y, h), P(x + w, y, h), P(x + w, y + w, h), P(x, y + w, h)].join(' ')}" fill="${r}"/>${Viz.windows(P, x, y, w, h, i * 9 + t.k)}`;
          roof = Math.min(roof, oy + (x + y) * S - h * u);
        });
      }
      g += `<g class="blk${dim ? ' dim' : ''}" data-area="${a.id}" aria-hidden="true">${b}<polygon points="${plate}" fill="transparent"/></g>`;
      const left = ox + (X - Y) * C, top = a.live ? roof - 34 : oy + (X + Y + 4) * S - 14;
      pins += `<button class="pin${sel === a.id ? ' on' : ''}" data-area="${a.id}" style="left:${left.toFixed(0)}px;top:${top.toFixed(0)}px" title="${esc(a.label)}: ${a.live ? a.score + ' out of 100, ' + plural(a.high, 'high-priority issue') : 'not connected'}"><span>${esc(a.live ? a.short : 'Connect Azure')}</span>${a.live ? `<b style="color:${scoreInk(a.score)}">${a.score}</b>` : ''}</button>`;
      void spec;
    });
    return `<div class="estate" style="width:790px;height:500px"><svg width="790" height="500" viewBox="0 0 790 500" role="img" aria-label="Your estate drawn as eight blocks of buildings">${g}</svg>${pins}</div>`;
  },

  // ---- World map with arcs. items: {code,name,n,failed,peek}; home: country code everything connects to
  world(items, home) {
    const W = 1100, H = 500; const pr = (la, lo) => [(lo + 180) / 360 * W, (78 - la) / 134 * 520 - 8];
    const h = GEO[home] ? pr(GEO[home][0], GEO[home][1]) : null; let arcs = '', dots = '', names = ''; const mx = Math.max(1, ...items.map(i => i.n)); const boxes = [];
    items.filter(i => GEO[i.code]).sort((a, b) => b.n - a.n).forEach(i => {
      const [x, y] = pr(GEO[i.code][0], GEO[i.code][1]); const bad = i.failed >= i.n && i.n > 0; const r = bad ? 6 : 5 + Math.sqrt(i.n / mx) * 15; const col = bad ? 'var(--map-bad)' : 'var(--map-ok)';
      if (h && i.code !== home) { const d = Math.hypot(x - h[0], y - h[1]); if (d > 26) arcs += `<path d="M${f1(x)} ${f1(y)}Q${f1((x + h[0]) / 2)} ${f1(Math.min(y, h[1]) - Math.abs(x - h[0]) * .2 - 14)} ${f1(h[0])} ${f1(h[1])}" stroke="${col}" ${bad ? 'stroke-dasharray="5 5"' : ''}/>`; }
      dots += `<circle class="mk" cx="${f1(x)}" cy="${f1(y)}" r="${f1(r)}" fill="${col}" fill-opacity="${bad ? 1 : .55}" stroke="${bad ? 'none' : 'var(--map-edge)'}" data-peek="${esc(i.peek)}"><title>${esc(i.name)}: ${num(i.n)} sign-ins, ${num(i.failed)} failed</title></circle>`;
      const tw = i.name.length * 7 + String(num(i.n)).length * 8 + 10; const tries = [[r + 7, 5, 'start'], [-r - 7, 5, 'end'], [0, r + 18, 'middle'], [0, -r - 9, 'middle'], [r + 7, -r - 2, 'start'], [-r - 7, r + 14, 'end']];
      for (const [dx, dy, an] of tries) { const bx = x + dx - (an === 'end' ? tw : an === 'middle' ? tw / 2 : 0), by = y + dy - 13; if (bx < 4 || bx + tw > W - 4) continue; if (boxes.some(b => bx < b[0] + b[2] && bx + tw > b[0] && by < b[1] + 17 && by + 17 > b[1])) continue; boxes.push([bx, by, tw]); names += `<text x="${f1(x + dx)}" y="${f1(y + dy)}" text-anchor="${an}">${esc(i.name)} <tspan>${num(i.n)}</tspan></text>`; break; }
      boxes.push([x - r, y - r, r * 2]);
    });
    return `<svg class="world" viewBox="0 0 ${W} ${H}" role="img" aria-label="World map of sign-ins"><path class="land" d="${Viz.land()}"/><g class="arcs">${arcs}</g>${dots}<g class="names">${names}</g></svg>`;
  },
  _land: null, dotsData: null,
  land() {
    if (this._land) return this._land; const d = this.dotsData; if (!d) return ''; const seen = new Set(); let s = '';
    for (let i = 0; i < d.length; i += 2) { const x = Math.round((d[i + 1] / 10 + 180) / 360 * 1100 / 6.2), y = Math.round((78 - d[i] / 10) / 134 * 520 / 6.2); const k = x + ',' + y; if (seen.has(k) || y > 82 || y < 0) continue; seen.add(k); s += `M${f1(x * 6.2)} ${f1(y * 6.2 - 8)}h0`; }
    return this._land = s;
  },

  // ---- Reach map: a centre, an inner ring of things reached straight away, an outer ring reached through them
  reach(c, inner, outer, W, H) {
    W = W || 820; H = H || 700; const cx = W / 2, cy = H / 2, R1 = Math.min(W, H) * .2, R2 = Math.min(W * .34, H * .385); const pt = (r, a) => [cx + r * Math.cos(a) * 1.08, cy + r * Math.sin(a) * .96];
    const n = inner.length || 1; inner.forEach((d, i) => { d.a = -Math.PI / 2 + i / n * Math.PI * 2; });
    // the outer ring is shared out by how much each inner item leads to, so branches never cross
    const total = Math.max(1, outer.length + inner.length * .6); let at = -Math.PI / 2; const first = inner[0] ? (outer.filter(o => o.p === 0).length + .6) / total * Math.PI * 2 : 0; at -= first / 2;
    inner.forEach((d, i) => { const kids = outer.filter(o => o.p === i); const span = (kids.length + .6) / total * Math.PI * 2; d.a = at + span / 2; kids.forEach((k, j) => { k.a = at + (j + .8) / (kids.length + .6) * span; }); at += span; });
    let s = `<ellipse class="ring" cx="${cx}" cy="${cy}" rx="${f1(R1 * 1.08)}" ry="${f1(R1 * .96)}"/><ellipse class="ring" cx="${cx}" cy="${cy}" rx="${f1(R2 * 1.08)}" ry="${f1(R2 * .96)}"/>`;
    outer.forEach(o => { const d = inner[o.p]; const [x1, y1] = pt(R1, d.a), [x2, y2] = pt(R2, o.a), [mx, my] = pt(R1 + (R2 - R1) * .5, (o.a + d.a) / 2); s += `<path class="lk${d.hot ? ' hot' : ''}" d="M${f1(x1)} ${f1(y1)}Q${f1(mx)} ${f1(my)} ${f1(x2)} ${f1(y2)}"/>`; });
    inner.forEach(d => { const [x, y] = pt(R1, d.a); s += `<path class="lk in${d.hot ? ' hot' : ''}" d="M${cx} ${cy}L${f1(x)} ${f1(y)}"/>`; });
    outer.forEach(o => { const [x, y] = pt(R2, o.a); const co = Math.cos(o.a); const an = co > .25 ? 'start' : co < -.25 ? 'end' : 'middle'; const dx = an === 'start' ? 15 : an === 'end' ? -15 : 0, dy = an === 'middle' ? (y < cy ? -16 : 26) : 5; s += `<g class="nd" ${o.peek ? `data-peek="${esc(o.peek)}"` : ''}><circle cx="${f1(x)}" cy="${f1(y)}" r="8" fill="${o.c || 'var(--map-ok)'}"/><text x="${f1(x + dx)}" y="${f1(y + dy)}" text-anchor="${an}">${esc(clip(o.t, 26))}</text></g>`; });
    inner.forEach(d => { const [x, y] = pt(R1, d.a); s += `<g class="nd big" ${d.peek ? `data-peek="${esc(d.peek)}"` : ''}><circle cx="${f1(x)}" cy="${f1(y)}" r="23" fill="${d.hot ? 'var(--map-bad)' : d.c || 'var(--map-ok)'}"/><g transform="translate(${f1(x - 11)} ${f1(y - 11)}) scale(.92)" class="gl">${ICONS[d.ic] || ICONS.info}</g><text x="${f1(x)}" y="${f1(y + 40)}" text-anchor="middle">${esc(clip(d.t, 22))}</text></g>`; });
    s += `<g class="nd me" aria-label="${esc(c.t)}" ${c.peek ? `data-peek="${esc(c.peek)}"` : ''}><circle cx="${cx}" cy="${cy}" r="44" class="halo"/><circle cx="${cx}" cy="${cy}" r="34"/>${c.ic ? `<g transform="translate(${cx - 14} ${cy - 14}) scale(1.17)" class="gl">${ICONS[c.ic]}</g>` : `<text x="${cx}" y="${cy + 7}" text-anchor="middle">${esc(initials(c.t))}</text>`}</g>`;
    return `<svg class="reach" viewBox="0 0 ${W} ${H}" role="img" aria-label="What ${esc(c.t)} can reach">${s}</svg>`;
  },

  // ---- Force-laid network. nodes {id,t,c,r,ic,peek}, links [a,b]. Settles before drawing, so it doesn't wobble.
  network(nodes, links, W, H) {
    const ix = new Map(nodes.map((n, i) => [n.id, i])); const L = links.map(l => [ix.get(l[0]), ix.get(l[1])]).filter(l => l[0] !== undefined && l[1] !== undefined); const N = nodes.length;
    nodes.forEach((n, i) => { const a = i * 2.39996, r = Math.sqrt(i + .5) / Math.sqrt(N) * Math.min(W, H) * .42; n.x = W / 2 + Math.cos(a) * r * 1.4; n.y = H / 2 + Math.sin(a) * r; n.vx = n.vy = 0; n.w = n.r || 10; });
    const deg = nodes.map(() => 0); L.forEach(([a, b]) => { deg[a]++; deg[b]++; });
    const steps = N > 160 ? 140 : 260;
    for (let k = 0; k < steps; k++) {
      const al = 1 - k / steps;
      for (let i = 0; i < N; i++) for (let j = i + 1; j < N; j++) { const a = nodes[i], b = nodes[j]; let dx = a.x - b.x, dy = a.y - b.y; let d2 = dx * dx + dy * dy; if (d2 > 90000) continue; if (d2 < 1) { dx = (i % 2 ? 1 : -1); d2 = 1; } const f = (a.w + b.w + 24) * 34 / d2 * al; const d = Math.sqrt(d2); a.vx += dx / d * f; a.vy += dy / d * f; b.vx -= dx / d * f; b.vy -= dy / d * f; }
      L.forEach(([i, j]) => { const a = nodes[i], b = nodes[j]; const dx = b.x - a.x, dy = b.y - a.y, d = Math.sqrt(dx * dx + dy * dy) || 1; const want = 60 + a.w + b.w; const f = (d - want) * .045 * al / Math.sqrt(Math.min(deg[i], deg[j]) || 1); a.vx += dx / d * f; a.vy += dy / d * f; b.vx -= dx / d * f; b.vy -= dy / d * f; });
      nodes.forEach(n => { n.vx += (W / 2 - n.x) * .0035 * al; n.vy += (H / 2 - n.y) * .006 * al; n.x += Math.max(-14, Math.min(14, n.vx)); n.y += Math.max(-14, Math.min(14, n.vy)); n.vx *= .72; n.vy *= .72; n.x = Math.max(n.w + 40, Math.min(W - n.w - 40, n.x)); n.y = Math.max(n.w + 12, Math.min(H - n.w - 22, n.y)); });
    }
    // spread the settled map over the whole panel
    const x0 = Math.min(...nodes.map(n => n.x - n.w)), x1 = Math.max(...nodes.map(n => n.x + n.w)), y0 = Math.min(...nodes.map(n => n.y - n.w)), y1 = Math.max(...nodes.map(n => n.y + n.w)); const kx = Math.min(1.9, (W - 130) / Math.max(1, x1 - x0)), ky = Math.min(1.9, (H - 130) / Math.max(1, y1 - y0)); nodes.forEach(n => { n.x = W / 2 + (n.x - (x0 + x1) / 2) * kx; n.y = H / 2 + 8 + (n.y - (y0 + y1) / 2) * ky; });
    const placed = nodes.map(n => [n.x - n.w, n.y - n.w, n.w * 2, n.w * 2]); const lab = nodes.slice().sort((a, b) => b.w - a.w).map(n => { const tw = clip(n.t, 22).length * 6.6; const box = [n.x - tw / 2, n.y + n.w + 3, tw, 15]; if (placed.some(p => box[0] < p[0] + p[2] && box[0] + box[2] > p[0] && box[1] < p[1] + p[3] && box[1] + box[3] > p[1])) return ''; placed.push(box); return `<text x="${f1(n.x)}" y="${f1(n.y + n.w + 15)}" text-anchor="middle" data-n="${esc(n.id)}">${esc(clip(n.t, 22))}</text>`; }).join('');
    return `<svg class="net" viewBox="0 0 ${W} ${H}" role="img" aria-label="Map of ${N} connected items"><g class="net-in"><g class="ls">${L.map(([a, b]) => `<line x1="${f1(nodes[a].x)}" y1="${f1(nodes[a].y)}" x2="${f1(nodes[b].x)}" y2="${f1(nodes[b].y)}" data-a="${esc(nodes[a].id)}" data-b="${esc(nodes[b].id)}"/>`).join('')}</g>${nodes.map(n => `<g class="nn" data-n="${esc(n.id)}" data-peek="${esc(n.peek)}"><circle cx="${f1(n.x)}" cy="${f1(n.y)}" r="${n.w}" fill="${n.c}"/>${n.ic && n.w >= 13 ? `<g transform="translate(${f1(n.x - n.w * .55)} ${f1(n.y - n.w * .55)}) scale(${f1(n.w * 1.1 / 24 * 10) / 10})" class="gl w">${ICONS[n.ic]}</g>` : ''}<title>${esc(n.t)}</title></g>`).join('')}<g class="labs">${lab}</g></g></svg>`;
  },
  // Wheel to zoom, drag to move, hover to light up what connects
  panZoom(svg) {
    if (!svg) return; const g = $('.net-in', svg); let k = 1, x = 0, y = 0, drag = null; const ap = () => g.setAttribute('transform', `translate(${x} ${y}) scale(${k})`); const vb = svg.viewBox.baseVal;
    const pt = e => { const r = svg.getBoundingClientRect(); const s = Math.min(r.width / vb.width, r.height / vb.height); return [(e.clientX - r.left - (r.width - vb.width * s) / 2) / s, (e.clientY - r.top - (r.height - vb.height * s) / 2) / s]; };
    svg.addEventListener('wheel', e => { e.preventDefault(); const [px, py] = pt(e); const nk = Math.max(.6, Math.min(5, k * (e.deltaY < 0 ? 1.15 : .87))); x = px - (px - x) * nk / k; y = py - (py - y) * nk / k; k = nk; ap(); }, { passive: false });
    svg.addEventListener('pointerdown', e => { if (e.target.closest('[data-peek]')) return; drag = [...pt(e), x, y]; svg.setPointerCapture(e.pointerId); svg.classList.add('drag'); });
    svg.addEventListener('pointermove', e => { if (!drag) return; const p = pt(e); x = drag[2] + p[0] - drag[0]; y = drag[3] + p[1] - drag[1]; ap(); });
    svg.addEventListener('pointerup', () => { drag = null; svg.classList.remove('drag'); });
    const light = id => { svg.classList.toggle('lit', !!id); $$('line', svg).forEach(l => l.classList.toggle('on', !!id && (l.dataset.a === id || l.dataset.b === id))); const near = new Set([id]); $$('line.on', svg).forEach(l => { near.add(l.dataset.a); near.add(l.dataset.b); }); $$('[data-n]', svg).forEach(n => n.classList.toggle('on', !!id && near.has(n.dataset.n))); };
    svg.addEventListener('pointerover', e => { const n = e.target.closest('.nn'); if (n) light(n.dataset.n); }); svg.addEventListener('pointerout', e => { if (e.target.closest('.nn')) light(null); });
    svg._zoom = f => { const nk = f ? Math.max(.6, Math.min(5, k * f)) : 1; if (!f) { x = y = 0; } else { x = vb.width / 2 - (vb.width / 2 - x) * nk / k; y = vb.height / 2 - (vb.height / 2 - y) * nk / k; } k = nk; ap(); };
  },

  // ---- Heat: days by hours, or any grid. cell(r,c) => {v,peek,t}
  heat(rows, cols, cell, opt) {
    opt = opt || {}; const all = rows.map(r => cols.map(c => cell(r, c))); const mx = opt.max || Math.max(1, ...all.flat().map(c => c.v || 0));
    return `<div class="heat2" style="--n:${cols.length};--lw:${opt.lw || 44}px"><span></span>${cols.map((c, i) => `<span class="hc">${opt.every && i % opt.every ? '' : esc(opt.col ? opt.col(c) : c)}</span>`).join('')}${rows.map((r, i) => `<span class="hr" title="${esc(r)}">${esc(r)}</span>${all[i].map(c => `<button class="hx ${c.cls || ''}" style="${c.cls ? '' : `--v:${Math.round((c.v ? .1 : .03) * 100 + (c.v / mx) * 90)}%`}" data-peek="${esc(c.peek)}" title="${esc(c.t)}" aria-label="${esc(c.t)}">${c.l ? esc(c.l) : ''}</button>`).join('')}`).join('')}</div>`;
  },
  // ---- Every person as a dot
  dots(groups, opt) {
    const tot = groups.reduce((a, g) => a + g.items.length, 0); const per = Math.max(1, Math.ceil(tot / 700)); const n = Math.ceil(tot / per); const rows = n > 420 ? 10 : 7; const st = 13.6; const cols = Math.ceil(n / rows); let i = 0, s = '';
    groups.forEach(g => { const k = Math.max(g.items.length ? 1 : 0, Math.round(g.items.length / per)); for (let j = 0; j < k; j++, i++) { const it = g.items[Math.min(g.items.length - 1, j * per)]; s += `<circle class="mk" cx="${f1(7 + Math.floor(i / rows) * st)}" cy="${f1(7 + (i % rows) * st)}" r="4.8" fill="${g.c}" data-peek="${esc(per === 1 ? g.one(it) : g.peek)}"><title>${esc(per === 1 ? g.name(it) : g.t)}</title></circle>`; } });
    return `<svg class="dots" viewBox="0 0 ${Math.max(cols, 58) * st} ${rows * st}" preserveAspectRatio="xMinYMid meet" role="img" aria-label="${esc(groups.map(g => g.items.length + ' ' + g.t).join(', '))}">${s}</svg><div class="keys">${groups.map(g => `<button class="key" data-peek="${esc(g.peek)}"><i style="background:${g.c}"></i><b>${num(g.items.length)}</b> ${esc(g.t)}</button>`).join('')}${per > 1 ? `<span class="faint">Each dot is ${per} people</span>` : ''}</div>`;
  },
  // break a label into at most n lines of about w letters
  wrap(t, w, n) { const L = ['']; for (const x of String(t).split(' ')) { const c = L[L.length - 1]; if (!c) L[L.length - 1] = x; else if ((c + ' ' + x).length <= w || L.length === n) L[L.length - 1] = c + ' ' + x; else L.push(x); } return L.map(l => clip(l, w)); },
  // ---- Treemap (squarified enough): items {t,v,c,peek,sub}
  treemap(items, W, H) {
    const it = items.filter(i => i.v > 0).sort((a, b) => b.v - a.v); const tot = it.reduce((a, i) => a + i.v, 0); if (!tot) return '<div class="empty">Nothing to show</div>'; let x = 0, y = 0, w = W, h = H, rest = tot, i = 0, s = '';
    while (i < it.length) {
      const hor = w >= h; const side = hor ? h : w; let row = [], sum = 0, best = Infinity;
      while (i + row.length < it.length) { const nx = it[i + row.length]; const ns = sum + nx.v; const thick = ns / rest * (hor ? w : h); const worst = Math.max(...row.concat(nx).map(q => { const len = q.v / ns * side; return Math.max(len / thick, thick / len); })); if (worst > best && row.length) break; best = worst; row.push(nx); sum = ns; }
      const thick = sum / rest * (hor ? w : h); let o = 0;
      row.forEach(q => { const len = q.v / sum * side; const bx = hor ? x : x + o, by = hor ? y + o : y, bw = hor ? thick : len, bh = hor ? len : thick; o += len; const cw = Math.floor((bw - 18) / 6.8); const tl = bw > 64 && bh > 26 ? this.wrap(q.t, cw, Math.min(3, Math.max(1, Math.floor((bh - (q.sub ? 30 : 12)) / 16)))) : []; s += `<g class="tm" data-peek="${esc(q.peek)}"><rect x="${f1(bx + 1.5)}" y="${f1(by + 1.5)}" width="${f1(Math.max(0, bw - 3))}" height="${f1(Math.max(0, bh - 3))}" rx="6" fill="${q.c}"/>${tl.map((t, k) => `<text x="${f1(bx + 11)}" y="${f1(by + 21 + k * 16)}">${esc(t)}</text>`).join('')}${bw > 64 && bh > 30 + tl.length * 16 && q.sub ? `<text class="s" x="${f1(bx + 11)}" y="${f1(by + 22 + tl.length * 16)}">${esc(clip(q.sub, cw))}</text>` : ''}<title>${esc(q.t)}: ${esc(q.sub || num(q.v))}</title></g>`; });
      if (hor) { x += thick; w -= thick; } else { y += thick; h -= thick; } rest -= sum; i += row.length;
    }
    return `<svg class="treemap" viewBox="0 0 ${W} ${H}" role="img" aria-label="Treemap of ${it.length} items">${s}</svg>`;
  },
  // ---- Impact and effort. items {x 0-1, y 0-1, t, c, peek}
  scatter(items, opt) {
    const W = opt.w || 760, H = opt.h || 400, L = 14, B = 30, T = 8; const X = v => L + 16 + v * (W - L - 40), Y = v => T + 16 + (1 - v) * (H - B - T - 34); const boxes = []; let s = '';
    items.forEach(i => { let x = X(i.x), y = Y(i.y), n = 0; while (boxes.some(b => b.k === 'c' && Math.hypot(b.x - x, b.y - y) < 17) && n < 60) { n++; x = X(i.x) + Math.cos(n * 2.4) * n * 2.2; y = Y(i.y) + Math.sin(n * 2.4) * n * 1.8; } x = Math.max(L + 12, Math.min(W - 12, x)); y = Math.max(T + 12, Math.min(H - B - 12, y)); boxes.push({ k: 'c', x, y }); i.px = x; i.py = y; });
    items.forEach(i => { const t = clip(i.t, opt.clip || 34), tw = t.length * 6.3; let lab = ''; for (const an of ['start', 'end']) { const bx = an === 'start' ? i.px + 13 : i.px - 13 - tw; if (bx < L + 4 || bx + tw > W - 2) continue; const b = { x: bx, y: i.py - 8, w: tw, h: 16 }; if (boxes.some(o => o.k === 't' ? b.x < o.x + o.w && b.x + b.w > o.x && b.y < o.y + o.h && b.y + b.h > o.y : o.x + 9 > b.x && o.x - 9 < b.x + b.w && o.y + 9 > b.y && o.y - 9 < b.y + b.h)) continue; boxes.push(Object.assign({ k: 't' }, b)); lab = `<text x="${f1(an === 'start' ? bx : i.px - 13)}" y="${f1(i.py + 4)}" text-anchor="${an}">${esc(t)}</text>`; break; } s += `<g class="nd" data-peek="${esc(i.peek)}"><circle cx="${f1(i.px)}" cy="${f1(i.py)}" r="8" fill="${i.c}"/>${lab}<title>${esc(i.t)}</title></g>`; });
    return `<svg class="scat" viewBox="0 0 ${W} ${H}" role="img" aria-label="${esc(opt.label)}"><rect class="zone" x="${L}" y="${T}" width="${f1((W - L) * .44)}" height="${f1((H - B - T) * .5)}" rx="10"/><text class="zt" x="${L + 12}" y="${T + 20}">${esc(opt.zone)}</text><path class="ax" d="M${L} ${T}V${H - B}H${W}"/><text class="al" x="${L}" y="${H - 9}">${esc(opt.x[0])}</text><text class="al" x="${W}" y="${H - 9}" text-anchor="end">${esc(opt.x[1])}</text>${s}</svg>`;
  },
  donut(parts, mid, size) {
    const t = parts.reduce((a, p) => a + p.v, 0) || 1; const r = 42, c = 2 * Math.PI * r; let o = 0; size = size || 150;
    return `<svg class="donut" width="${size}" height="${size}" viewBox="0 0 110 110" role="img" aria-label="${esc(parts.map(p => p.t + ' ' + p.v).join(', '))}"><g transform="rotate(-90 55 55)">${parts.filter(p => p.v > 0).map(p => { const l = p.v / t * c; const e = `<circle class="mk" cx="55" cy="55" r="${r}" fill="none" stroke="${p.c}" stroke-width="15" stroke-dasharray="${f1(Math.max(.5, l - 1.6))} ${f1(c - l + 1.6)}" stroke-dashoffset="${f1(-o)}" ${p.peek ? `data-peek="${esc(p.peek)}"` : ''}><title>${esc(p.t)}: ${num(p.v)}</title></circle>`; o += l; return e; }).join('')}</g><text class="dv" x="55" y="${mid.d ? 56 : 61}" text-anchor="middle">${esc(mid.v)}</text>${mid.d ? `<text class="dd" x="55" y="71" text-anchor="middle">${esc(mid.d)}</text>` : ''}</svg>`;
  },
  // ---- Radar: axes {t,v 0-100,peek}
  radar(axes, size) {
    size = size || 340; const c = size / 2, R = size * .33, n = axes.length; const p = (i, v) => { const a = -Math.PI / 2 + i / n * Math.PI * 2; return [c + Math.cos(a) * R * v / 100, c + Math.sin(a) * R * v / 100]; };
    return `<svg class="radar" viewBox="0 0 ${size} ${size}" role="img" aria-label="Score by area">${[25, 50, 75, 100].map(v => `<polygon class="g" points="${axes.map((_, i) => p(i, v).map(f1).join(',')).join(' ')}"/>`).join('')}${axes.map((_, i) => `<line class="g" x1="${c}" y1="${c}" x2="${f1(p(i, 100)[0])}" y2="${f1(p(i, 100)[1])}"/>`).join('')}<polygon class="v" points="${axes.map((a, i) => p(i, a.v).map(f1).join(',')).join(' ')}"/>${axes.map((a, i) => { const [x, y] = p(i, a.v), [lx, ly] = p(i, 122); const an = Math.abs(lx - c) < 14 ? 'middle' : lx > c ? 'start' : 'end'; return `<g class="nd" data-peek="${esc(a.peek)}"><circle cx="${f1(x)}" cy="${f1(y)}" r="5" fill="${a.c}"/><text x="${f1(lx)}" y="${f1(ly + 2)}" text-anchor="${an}">${esc(a.t)}</text><text class="b" x="${f1(lx)}" y="${f1(ly + 18)}" text-anchor="${an}">${Math.round(a.v)}</text></g>`; }).join('')}</svg>`;
  },
  histogram(vals, mark) {
    const mn = vals[0], mx = vals[vals.length - 1]; if (mn === mx) return ''; const n = Math.min(24, Math.max(6, Math.ceil(Math.sqrt(vals.length)))); const b = Array(n).fill(0); const at = v => Math.min(n - 1, Math.floor((v - mn) / (mx - mn) * n)); vals.forEach(v => b[at(v)]++); const m = Math.max(...b), W = 400, H = 90, w = W / n;
    return `<svg class="histo" viewBox="0 0 ${W} ${H + 18}" role="img" aria-label="How the values are spread">${b.map((v, i) => `<rect x="${f1(i * w + 1)}" y="${f1(H - v / m * (H - 6))}" width="${f1(w - 2)}" height="${f1(v / m * (H - 6))}" rx="2" class="${i === at(mark) ? 'on' : ''}"/>`).join('')}<text x="0" y="${H + 14}">${num(mn)}</text><text x="${W}" y="${H + 14}" text-anchor="end">${num(mx)}</text></svg>`;
  },
  // ---- Time on a line. items {when Date, t, d, cls, peek}
  timeline(items, opt) {
    const xs = items.filter(i => i.when && !isNaN(i.when)).sort((a, b) => b.when - a.when); if (!xs.length) return `<div class="empty">${esc((opt && opt.empty) || 'Nothing recorded')}</div>`; let day = '';
    return `<ol class="tl">${xs.slice(0, (opt && opt.max) || 60).map(i => { const k = i.when.toDateString(); const h = k !== day ? `<li class="tl-day">${esc(dayName(i.when))}</li>` : ''; day = k; return `${h}<li class="tl-i ${i.cls || ''}" ${i.peek ? `data-peek="${esc(i.peek)}"` : ''}><i></i><time>${i.dayOnly ? '' : esc(i.when.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }))}</time><span><span class="l1">${esc(i.t)}</span>${i.d ? `<span class="l2">${esc(i.d)}</span>` : ''}</span></li>`; }).join('')}</ol>`;
  }
};
const clip = (s, n) => { s = String(s == null ? '' : s); return s.length > n ? s.slice(0, Math.max(1, n - 1)).trimEnd() + '…' : s; };
const scoreInk = s => s >= 80 ? 'var(--green)' : s >= 50 ? 'var(--amber)' : 'var(--red)';
function dayName(d) { const n = new Date(); const diff = Math.round((new Date(n.toDateString()) - new Date(d.toDateString())) / 864e5); return diff === 0 ? 'Today' : diff === 1 ? 'Yesterday' : diff === -1 ? 'Tomorrow' : d.toLocaleDateString('en-GB', { weekday: diff < 7 && diff > 0 ? 'long' : undefined, day: 'numeric', month: 'long', year: d.getFullYear() === n.getFullYear() ? undefined : 'numeric' }); }

// Rough centre of each country, for the map and for working out how far apart two sign-ins were
const GEO = { AE: [24.4, 54.4], AF: [34, 66], AL: [41, 20], AM: [40.2, 45], AO: [-12, 17], AR: [-34.6, -64], AT: [47.6, 14], AU: [-27, 134], AZ: [40.4, 48], BA: [44, 18], BD: [24, 90], BE: [50.8, 4.5], BG: [42.7, 25], BH: [26, 50.5], BN: [4.5, 114.7], BO: [-17, -65], BR: [-12, -52], BW: [-22, 24], BY: [53.7, 28], CA: [56, -106], CD: [-3, 23], CH: [46.8, 8.2], CI: [7.5, -5.5], CL: [-33, -71], CM: [6, 12.5], CN: [34, 104], CO: [4, -73], CR: [10, -84], CU: [22, -79], CY: [35, 33], CZ: [49.8, 15.5], DE: [51, 10], DK: [56, 10], DO: [19, -70.7], DZ: [28, 3], EC: [-1.5, -78], EE: [58.7, 25.5], EG: [27, 30], ES: [40, -4], ET: [9, 39], FI: [62, 26], FR: [46.6, 2.4], GB: [53.5, -1.8], GE: [42, 43.5], GG: [49.5, -2.6], GH: [8, -1.2], GI: [36.1, -5.35], GR: [39, 22], GT: [15.5, -90], HK: [22.3, 114.2], HN: [15, -86.5], HR: [45.3, 16], HU: [47, 19.5], ID: [-3, 117], IE: [53.2, -8], IL: [31.5, 35], IM: [54.2, -4.5], IN: [22, 79], IQ: [33, 44], IR: [32, 53], IS: [65, -18], IT: [42.8, 12.8], JE: [49.2, -2.1], JM: [18.1, -77.3], JO: [31, 36], JP: [36, 138], KE: [0.5, 38], KH: [12.5, 105], KR: [36.5, 128], KW: [29.3, 47.7], KY: [19.3, -81.3], KZ: [48, 67], LB: [33.9, 35.8], LK: [7.5, 80.7], LT: [55.3, 24], LU: [49.8, 6.1], LV: [57, 25], LY: [27, 17], MA: [32, -6], MD: [47, 28.5], ME: [42.7, 19.3], MK: [41.6, 21.7], MM: [21, 96], MN: [46, 105], MO: [22.2, 113.5], MT: [35.9, 14.4], MU: [-20.3, 57.6], MX: [23, -102], MY: [4, 102], MZ: [-18, 35], NA: [-22, 17], NG: [9, 8], NI: [13, -85], NL: [52.2, 5.3], NO: [61, 9], NP: [28, 84], NZ: [-41, 174], OM: [21, 57], PA: [8.5, -80], PE: [-10, -76], PH: [13, 122], PK: [30, 70], PL: [52, 19.5], PR: [18.2, -66.5], PS: [32, 35.2], PT: [39.5, -8], PY: [-23, -58], QA: [25.3, 51.2], RO: [46, 25], RS: [44, 21], RU: [58, 60], RW: [-2, 30], SA: [24, 45], SE: [62, 15], SG: [1.35, 103.8], SI: [46.1, 14.8], SK: [48.7, 19.5], SN: [14.5, -14.5], SV: [13.7, -89], SY: [35, 38], TH: [15, 101], TN: [34, 9], TR: [39, 35], TT: [10.5, -61.3], TW: [23.7, 121], TZ: [-6, 35], UA: [49, 32], UG: [1.3, 32.3], US: [39.5, -98], UY: [-33, -56], UZ: [41, 64], VE: [7, -66], VN: [16, 107], YE: [15.5, 47.5], ZA: [-29, 25], ZM: [-14, 28], ZW: [-19, 29.5] };
const countryName = c => { try { return new Intl.DisplayNames(['en-GB'], { type: 'region' }).of(c) || c; } catch (e) { return c || 'Unknown'; } };
function km(a, b) { const A = GEO[a], B = GEO[b]; if (!A || !B) return null; const r = Math.PI / 180; const h = Math.sin((B[0] - A[0]) * r / 2) ** 2 + Math.cos(A[0] * r) * Math.cos(B[0] * r) * Math.sin((B[1] - A[1]) * r / 2) ** 2; return 12742 * Math.asin(Math.sqrt(h)); }
