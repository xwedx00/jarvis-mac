// The shapes the fibre takes. Each function gives six lists of [x, y, z, hold, size, dark], one per strand.
// hold: 1 the strands lie together, 0 each lies alone. size: 0 there is nothing. dark: 1 no light gets there.
// Places are given as they are seen on the screen, with a depth: z below 0 is nearer than the text, above 0 further away.
(() => {
const ease = f => { f = Math.min(1, Math.max(0, f)); return f * f * (3 - 2 * f); };
// a smooth line through a few places
function curve(places, step = 14) {
  const p = places.map(([x, y, z = 0]) => unproject(x, y, z)), out = [];
  for (let i = 0; i < p.length - 1; i++) {
    const a = p[Math.max(0, i - 1)], b = p[i], c = p[i + 1], d = p[Math.min(p.length - 1, i + 2)], n = Math.max(4, Math.round(Math.hypot(c[0] - b[0], c[1] - b[1], (c[2] - b[2]) * .6) / step));
    for (let k = 0; k < n + (i === p.length - 2 ? 1 : 0); k++) { const t = k / n; out.push([0, 1, 2].map(j => .5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t * t + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t * t * t))); }
  }
  return out;
}
// an open trefoil: the line comes from the left, crosses itself and goes on to the right
function tie(line, x, s, lift = 26, turn = 0) {
  let k = line.findIndex(p => project(...p)[0] >= x); if (k < 1) k = 1; const c = line[k], b = line[Math.max(0, k - 3)], e = line[Math.min(line.length - 1, k + 3)], l = Math.hypot(e[0] - b[0], e[1] - b[1]) || 1, ux = (e[0] - b[0]) / l, uy = (e[1] - b[1]) / l, out = [];
  for (let i = 0; i <= 170; i++) { const t = Math.PI + .3 + i / 170 * (Math.PI * 2 - .6), kx = s * (Math.sin(t) + 2 * Math.sin(2 * t)), ky = -s * 2.6 - s * (Math.cos(t) - 2 * Math.cos(2 * t)), z = -Math.sin(3 * t) * lift, q = kx * Math.cos(turn) + z * Math.sin(turn), w = z * Math.cos(turn) - kx * Math.sin(turn); out.push([c[0] + ux * q - uy * ky, c[1] + uy * q + ux * ky, c[2] + w]); }
  const from = line.slice(0, k).filter(p => (p[0] - c[0]) * ux + (p[1] - c[1]) * uy < -s * 1.4), to = line.slice(k).filter(p => (p[0] - c[0]) * ux + (p[1] - c[1]) * uy > s * 1.4); return [...from, ...out, ...to];
}
const with_ = (line, hold = 1, size = 1, dark = 0) => line.map(p => [...p, hold, size, dark]);
const all = line => Array.from({length: 6}, () => line);
const whole = (places, knots = [], dark = 0) => { let l = curve(places); for (const k of knots) l = tie(l, k.x, k.s, k.lift, k.turn); return all(with_(l, 1, 1, dark)); };
// the strands part at the end of the stem and each group goes its own way; `fallen` is a torn-off piece that lies apart and dark
function fan(stem, ways, fallen) {
  const rest = fallen && curve(fallen), open = [[-8, -26], [14, 12], [-20, 30], [6, -8], [-30, 4], [20, 40]];
  const base = curve(stem), n = ways.length;
  return Array.from({length: 6}, (_, p) => { const w = Math.min(n - 1, Math.floor(p * n / 6)), lone = Math.ceil(6 / n) <= 1, end = stem[stem.length - 1], g = ways[w], turn = Array.from({length: 40}, (_, i) => { const f = (i + 1) / 40; return unproject(end[0] + (g.to[0] - end[0]) * f, end[1] + (g.to[1] - end[1]) * ease(f * 1.12), end[2] + ((g.to[2] || 0) - end[2]) * f); }), part = g.places ? [...turn, ...curve([g.to, ...g.places]).slice(1)] : turn, m = part.length;
    const out = [...with_(base), ...part.map((q, i) => [...q, 1 - ease(i / Math.min(26, m)) * (lone ? 1 : .55), 1, (ways[w].dark || 0) * ease((i - 3) / 16)])]; if (!rest) return out;
    const e = out[out.length - 1], tail = rest.map((q, i) => { const f = 1 - ease(i / 20); return [q[0] + open[p][0] * f, q[1] + open[p][1] * f, q[2] + open[p][0] * f, 1 - f * .9, 1, .3 + .62 * ease(i / 14)]; }), s = tail[0]; return [...out, [e[0] + .5, e[1], e[2], 0, 0, 1], [s[0] - .5, s[1], s[2], 0, 0, 1], ...tail]; });
}
// four strands go on, two come down and hold a thing at its upper edge
function hang(places, drops) {
  const main = curve(places); return Array.from({length: 6}, (_, p) => { const d = drops[p - 4]; if (!d) return with_(main, .9); const w = unproject(d.x, d.y, 0); let k = main.findIndex(q => q[0] > w[0] - 120); if (k < 2) k = 2; const from = main.slice(0, k), s = from[from.length - 1], out = with_(from, .9); const n = 34;
    for (let i = 1; i <= n; i++) { const f = i / n, bx = 1 - (1 - f) ** 2.2, by = f ** 1.9; out.push([s[0] + (w[0] - s[0]) * bx, s[1] + (w[1] - s[1]) * by + 14 * Math.sin(f * 3.14) * (1 - f), s[2] * (1 - f), .9 * (1 - ease(f * 1.6)), 1, 0]); } return out; });
}
// where the line passes at a place across the screen: [x, y, scale]
const seen = (places, x) => project(...(curve(places).find(p => project(...p)[0] >= x) || [0, 0, 0]));
window.shapes = {whole, fan, hang, seen};
})();
