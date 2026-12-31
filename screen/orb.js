// The instrument in the middle. Every mark is a reading:
//   the ball      the one model. Hot while it works, points locked into a crystal while it is parked
//   inner ring    the running turn: what the engine still knew (ice) and what it had to read (hot)
//   outer ring    the Mac's memory, one tick per half gigabyte: system, model, tools, free
//   a beam        whose turn it is
// It must not take the graphics chip from the model: 30 pictures a second while somebody speaks, 12 while the model
// works, 4 when nothing happens, none when the window is hidden.
const TAU = Math.PI * 2, N = 760;
const pts = Array.from({length: N}, (_, i) => { const y = 1 - 2 * (i + .5) / N, r = Math.sqrt(1 - y * y), a = i * 2.399963; return [Math.cos(a) * r, y, Math.sin(a) * r, Math.sin(i * 12.9898) * .5 + .5]; });
// Corners of an icosahedron: where the points go when time stands still.
const g = 1.618034, ico = [[-1,g,0],[1,g,0],[-1,-g,0],[1,-g,0],[0,-1,g],[0,1,g],[0,-1,-g],[0,1,-g],[g,0,-1],[g,0,1],[-g,0,-1],[-g,0,1]].map(v => v.map(x => x / Math.hypot(1, g)));
const edges = []; ico.forEach((a, i) => ico.forEach((b, j) => { if (i < j && Math.hypot(a[0]-b[0], a[1]-b[1], a[2]-b[2]) < 1.1) edges.push([a, b]); }));
const ice = pts.map((_, i) => { const [a, b] = edges[i % edges.length], t = ((i * 7) % 29) / 28; return a.map((x, k) => x + (b[k] - x) * t); });
const mix = (a, b, t) => a + (b - a) * t, ease = (o, k, to, s) => { o[k] += (to - o[k]) * s; };
const rgb = (c, a) => `rgba(${c[0]|0},${c[1]|0},${c[2]|0},${a})`, blend = (a, b, t) => a.map((x, i) => mix(x, b[i], t));
const COLD = [143, 220, 255], STEEL = [70, 92, 116], HOT = [255, 179, 71], WHITE = [255, 244, 220], EMBER = [255, 90, 31];

export class Orb {
  constructor(canvas, place) {
    this.c = canvas; this.x = canvas.getContext('2d'); this.place = place;
    this.s = {heat: 0, ice: 1, level: 0, spin: 0, read: 0, reused: 0, write: 0};
    this.to = {heat: 0, ice: 0, level: 0, who: 'jarvis'};
    this.agents = []; this.mem = null; this.mode = 'idle'; this.turn = null; this.last = 0; this.t0 = performance.now();
    this.still = matchMedia('(prefers-reduced-motion:reduce)').matches;
    new ResizeObserver(() => { this.size(); this.draw(performance.now()); }).observe(canvas);
    this.size(); this.tick();
  }
  size() {
    const d = Math.min(devicePixelRatio || 1, 2), r = this.c.getBoundingClientRect();
    this.w = r.width; this.h = r.height; this.c.width = r.width * d; this.c.height = r.height * d; this.x.setTransform(d, 0, 0, d, 0, 0);
    const low = innerWidth <= 1080 ? 150 : 214, room = r.height - low; // the words below need their place
    this.cx = r.width / 2; this.cy = room / 2 + 14; this.R = Math.max(44, Math.min(r.width * .118, (room - 50) / 4.6, 132));
    this.c.parentNode.style.setProperty('--cy', this.cy + 'px');
  }
  // angle of agent i: they stand left and right of the ball, where their names have room
  angle(i, n) { const side = i % 2 ? Math.PI : 0, k = Math.floor(i / 2), m = Math.ceil((n - (i % 2)) / 2), a = m < 2 ? 0 : (k / (m - 1) - .5) * 1.5; return side ? Math.PI - a : a; }
  fps() { return document.hidden ? 0 : this.to.level > .02 || this.s.level > .03 ? 30 : this.mode === 'reading' || this.mode === 'writing' ? 12 : Math.abs(this.s.ice - this.to.ice) > .01 || Math.abs(this.s.heat - this.to.heat) > .02 ? 24 : 4; }
  tick() {
    const f = this.fps();
    if (f) { const n = performance.now(); this.draw(n); }
    setTimeout(() => f && !document.hidden ? requestAnimationFrame(() => this.tick()) : this.tick(), f ? 1000 / f - 4 : 500);
  }
  draw(now) {
    const {x, s, cx, cy, R} = this, dt = Math.min(.25, (now - this.last) / 1000); this.last = now;
    const k = this.still ? 1 : 1 - Math.exp(-dt * 3.2);
    ease(s, 'heat', this.to.heat, k); ease(s, 'ice', this.to.ice, k * .7); ease(s, 'level', this.to.level, 1 - Math.exp(-dt * 16));
    s.spin += dt * (this.still ? 0 : (.12 + s.heat * .5) * (1 - s.ice));
    x.clearRect(0, 0, this.w, this.h);
    this.memory(cx, cy, R * 2.02); this.turnRing(cx, cy, R * 1.52, dt); this.beams(now);
    const t = (now - this.t0) / 1000, user = this.to.who === 'user', ca = Math.cos(s.spin), sa = Math.sin(s.spin), tilt = .36, ct = Math.cos(tilt), st = Math.sin(tilt);
    const base = blend(blend(STEEL, COLD, Math.max(s.ice, user ? s.level * 2 : 0, .5)), HOT, s.heat);
    if (s.ice > .3) { x.lineWidth = 1; x.strokeStyle = rgb(COLD, (s.ice - .3) * .7); x.beginPath(); for (const [a, b] of edges) { const p = this.turnPoint(a, ca, sa, ct, st), q = this.turnPoint(b, ca, sa, ct, st); x.moveTo(cx + p[0] * R, cy + p[1] * R); x.lineTo(cx + q[0] * R, cy + q[1] * R); } x.stroke(); }
    // The core glows with the work and the voice. A crystal does not.
    const lit = (s.heat * .5 + s.level * .7 + .06) * (1 - s.ice);
    if (lit > .02) { const g = x.createRadialGradient(cx, cy, 0, cx, cy, R * 1.15), c = blend(user ? COLD : HOT, WHITE, .3); g.addColorStop(0, rgb(c, Math.min(.85, lit))); g.addColorStop(.35, rgb(blend(c, user ? COLD : EMBER, .5), Math.min(.4, lit * .45))); g.addColorStop(1, rgb(c, 0)); x.fillStyle = g; x.beginPath(); x.arc(cx, cy, R * 1.15, 0, TAU); x.fill(); }
    for (let i = 0; i < N; i++) {
      const p = pts[i], q = ice[i], wave = Math.sin(p[0] * 3.1 + t * 1.7) + Math.sin(p[1] * 4.3 - t * 2.1) + Math.sin(p[2] * 3.7 + t * 1.3);
      const r = (1 + wave * (.018 + s.heat * .03) + s.level * (.55 * p[3] + .16 * wave) * (user ? -.55 : 1)) * (1 - s.ice) + s.ice;
      const v = this.turnPoint([mix(p[0], q[0], s.ice) * r, mix(p[1], q[1], s.ice) * r, mix(p[2], q[2], s.ice) * r], ca, sa, ct, st);
      const z = (v[2] + 1) / 2, hot = s.heat * p[3];
      x.fillStyle = rgb(hot > .75 ? WHITE : hot > .5 ? blend(base, EMBER, .35) : base, .16 + z * .84);
      const d = .8 + z * 1.5 + s.level * p[3] * 1.6;
      x.fillRect(cx + v[0] * R - d / 2, cy + v[1] * R - d / 2, d, d);
    }
  }
  turnPoint(p, ca, sa, ct, st) { const x = p[0] * ca - p[2] * sa, z = p[0] * sa + p[2] * ca; return [x, p[1] * ct - z * st, p[1] * st + z * ct]; }
  arc(r, a, b, w, c) { const x = this.x; if (b <= a) return; x.lineWidth = w; x.strokeStyle = c; x.beginPath(); x.arc(this.cx, this.cy, r, a, b); x.stroke(); }
  memory(cx, cy, r) {
    const m = this.mem, x = this.x; if (!m) return;
    const A = -Math.PI / 2, at = v => A + v / m.total * TAU, sys = Math.max(0, m.total - m.available - m.engine - m.tools), gap = .012;
    const parts = [['macOS', sys, STEEL], ['Qwen 4', m.engine, m.engine ? HOT : STEEL], ['Tools', m.tools, WHITE], ['Free', m.available, null]];
    let v = 0;
    for (const [name, size, c] of parts) {
      if (size > m.total * .004) { if (c) this.arc(r, at(v) + gap, at(v + size) - gap, 9, rgb(c, name === 'macOS' ? .8 : .95)); else this.arc(r, at(v) + gap, at(v + size) - gap, 1.5, rgb(m.level === 'red' ? [255, 61, 110] : COLD, .8)); }
      v += size;
    }
    x.strokeStyle = rgb(STEEL, .9); x.lineWidth = 1; x.beginPath();
    for (let q = 0; q < m.total; q += 512) { const a = at(q), l = q % 1024 ? 4 : 8; x.moveTo(cx + Math.cos(a) * (r + 9), cy + Math.sin(a) * (r + 9)); x.lineTo(cx + Math.cos(a) * (r + 9 + l), cy + Math.sin(a) * (r + 9 + l)); }
    x.stroke();
  }
  turnRing(cx, cy, r, dt) {
    const t = this.turn; this.arc(r, 0, TAU, 1, rgb(STEEL, .5)); if (!t) return;
    const all = Math.max(1, t.read + t.reused + t.wrote), A = -Math.PI / 2, a = A + t.reused / all * TAU, b = a + t.read / all * TAU;
    this.arc(r, A, a, 3, rgb(COLD, .75)); this.arc(r, a, b, 3, rgb(HOT, .95)); this.arc(r, b, A + TAU, 3, rgb(WHITE, .95));
  }
  beams(now) {
    const {x, cx, cy, R} = this, n = this.agents.length;
    this.agents.forEach((a, i) => {
      const w = this.angle(i, n), r0 = R * 1.62, r1 = R * 2.02 + 34, r2 = R * 2.02 + 44, c = Math.cos(w), s = Math.sin(w), hot = a.state === 'thinking' || a.state === 'writing', y = cy + s * R * 2.35 * 1.05, px = cx + Math.sign(c) * r2;
      x.lineWidth = hot ? 2 : 1; x.strokeStyle = hot ? rgb(HOT, .95) : a.state === 'frozen' ? rgb(COLD, .55) : rgb(STEEL, .8);
      x.setLineDash(hot ? [10, 7] : a.state === 'frozen' ? [2, 5] : []); x.lineDashOffset = hot && !this.still ? -now / 28 : 0;
      x.beginPath(); if (hot) x.moveTo(cx + c * r0, cy + s * r0); else x.moveTo(cx + c * r1, cy + s * r1); x.lineTo(px, y); x.stroke(); x.setLineDash([]);
      this.place(a.id, px, y, c < 0, this.w / 2 - r2 - 18);
    });
  }
}
