/* AEV 2.0: a short look around, offered once. */
'use strict';
const Tour = {
  on: false, i: 0,
  steps: [
    { go: '#/today', at: '.plan-box', t: 'Your estate, as a place', d: 'Each block is an area. A red roof means something there needs you. Click one to look inside.' },
    { go: '#/today', at: '.today-side', t: 'What needs you now', d: 'The score and the most important issues. Click anything to open it.' },
    { go: '#/today', at: '.searchbox-x, #searchBox', t: 'Search, or just ask', d: 'Press Ctrl K and type something like "guests not seen for 90 days".' },
    { go: '#/help', at: '.page .panel, .page .search', t: 'Someone on the phone?', d: 'Type their name. AEV checks their account, MFA, devices and policies, and tells you the likely cause and what to say.' },
    { go: '#/map', at: '.page .panel', t: 'How it all connects', d: 'See what one person or app can reach, and the routes an attacker could take.' },
    { go: '#/fix/plan', at: '.page .panel', t: 'Turn it into a plan', d: 'Drag issues into weeks and watch where the score ends up.' },
    { go: '#/reports', at: '.page .cols', t: 'Share it', d: 'Word, PDF, or a snapshot with every name hidden. AEV only reads, so nothing here can change your tenant.' }
  ],
  seen() { try { return !!localStorage.getItem('aev2:tour'); } catch (e) { return true; } },
  mark() { try { localStorage.setItem('aev2:tour', '1'); } catch (e) { } },
  offer() { if (this.seen() || navigator.webdriver) return; setTimeout(() => { if (this.on || currentRoute().name !== 'today') return; const e = document.createElement('div'); e.className = 'tour-offer'; e.innerHTML = '<b>First time in AEV 2.0?</b><span>Take a one-minute look around.</span><button class="btn primary sm" data-y>Show me</button><button class="btn sm" data-n>No thanks</button>'; document.body.appendChild(e); $('[data-y]', e).onclick = () => { e.remove(); this.start(); }; $('[data-n]', e).onclick = () => { e.remove(); this.mark(); }; }, 1600); },
  start() { this.mark(); this.on = true; this.i = 0; Peek.close(); this.show(); },
  stop() { this.on = false; const b = $('#tourBox'); if (b) b.remove(); },
  show() {
    const s = this.steps[this.i]; if (!s) return this.stop(); if (location.hash !== s.go) location.hash = s.go;
    setTimeout(() => {
      if (!this.on) return; let b = $('#tourBox'); if (!b) { b = document.createElement('div'); b.id = 'tourBox'; document.body.appendChild(b); }
      const el = $(s.at); if (el) el.scrollIntoView({ block: 'nearest' }); const r = el ? el.getBoundingClientRect() : { left: innerWidth / 2 - 160, top: innerHeight / 2 - 80, width: 320, height: 160 }; const L = Math.max(6, r.left - 6), T1 = Math.max(6, r.top - 6), W = Math.min(innerWidth - L - 6, r.width + 12), H = Math.min(innerHeight - T1 - 6, r.height + 12);
      let x = L + W + 16, y = T1 + 10; if (x + 330 > innerWidth) { x = L - 346; if (x < 10) { x = Math.min(innerWidth - 346, Math.max(16, L + W / 2 - 165)); y = T1 + H + 14; if (y + 190 > innerHeight) y = innerHeight - 210; } }
      b.innerHTML = `<div class="tb-hole" style="left:${L}px;top:${T1}px;width:${W}px;height:${H}px"></div><div class="tb-card" role="dialog" aria-label="Tour" style="left:${x}px;top:${Math.max(56, Math.min(y, innerHeight - 210))}px"><h3>${esc(s.t)}</h3><p>${esc(s.d)}</p><div><span>${this.i + 1} of ${this.steps.length}</span><button class="btn sm" data-q>Close</button><button class="btn primary sm" data-nx>${this.i === this.steps.length - 1 ? 'Done' : 'Next'}</button></div></div>`;
      $('[data-q]', b).onclick = () => this.stop(); $('[data-nx]', b).onclick = () => { this.i++; if (this.i >= this.steps.length) { this.stop(); go('#/today'); } else this.show(); }; $('[data-nx]', b).focus();
    }, 420);
  }
};
