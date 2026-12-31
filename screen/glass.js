// The fibre: six strands of five glass fibres each, in real depth, with light running through them.
//
// Your light is amber and enters at the near end, on the left. The model's light comes from the far end, on the right.
// Every word is one pulse. Nothing is drawn while nothing changes, and never more than 30 frames a second.
//
// Cost: the light is worked out per corner, not per pixel, the glow is a wide ribbon that is added on top (no blur over the
// screen, no second picture), and the canvas has at most 1.5 pixels per point.
(() => {
const N = 512, PLIES = 6, EACH = 5, PULSES = 16, DEPTH = 900, FLOAT = 6; // points per strand; numbers per point: x y z hold size dark
const still = matchMedia('(prefers-reduced-motion: reduce)');

const COMMON = `#version 300 es
precision highp float; precision highp sampler2D;
layout(location=0) in vec2 at;     // point along the strand, side
layout(location=1) in vec4 fibre;  // strand, angle, distance from the middle, radius
layout(location=2) in vec2 own;    // two random numbers
uniform sampler2D path; uniform vec4 view; uniform vec4 shake; uniform float slip;
uniform vec4 pulse[${PULSES}]; uniform vec2 kind[${PULSES}]; uniform vec4 flood;
const int N = ${N}; const float TAU = 6.2831853;
vec4 A(int i, int p){ return texelFetch(path, ivec2(clamp(i, 0, N - 1), p), 0); }
vec4 B(int i, int p){ return texelFetch(path, ivec2(clamp(i, 0, N - 1), p + ${PLIES}), 0); }
vec3 where(int i, int p, bool middle){
  vec4 a = A(i, p); float len = B(i, p).x; vec2 t = A(i + 1, p).xy - A(i - 1, p).xy; t /= max(length(t), .0001);
  vec3 n = vec3(-t.y, t.x, 0.), k = vec3(0., 0., 1.); float turn = len + slip;
  float a1 = float(p) * TAU / ${PLIES}. + turn / 190. + .5 * sin(len * .004 + float(p)), a2 = fibre.y + turn / 130. * (own.y > .5 ? 1. : -.7), wander = 1. + .75 * sin(len * .0052 * (.5 + own.y) + own.x * 40.);
  vec3 o = vec3(0.); if (!middle) o = (n * cos(a1) + k * sin(a1)) * a.w * 14. + (n * cos(a2) + k * sin(a2)) * fibre.z * wander * mix(.8, 1.25, a.w);
  float u = float(i) / float(N), e = sin(3.14159 * clamp(u * 1.1, 0., 1.)) * shake.x, s = shake.y, w; // a voice shakes it: yours like a plucked string, mine as waves that run towards you
  if (shake.z > .5) w = sin(u * 9.4) * sin(s * 13.) + .55 * sin(u * 22.) * sin(s * 21. + 1.) + .3 * sin(u * 47.) * sin(s * 34.); else w = sin(u * 15. + s * 7.) + .5 * sin(u * 31. + s * 11. + 2.);
  if (!middle) w += .8 * sin(u * (18. + 14. * own.y) + own.x * 30. + s * 17.) * (own.y - .35);
  return a.xyz + o + n * e * w;
}
vec3 flat_(vec3 p){ float s = ${DEPTH}. / max(60., ${DEPTH}. + p.z); vec2 c = view.xy * .5; return vec3(c + (p.xy - c) * s, s); }
// what shines here: x yours, y the model's
vec2 lights(float len, float full, int p, float seed, float wide){
  vec2 l = vec2(0.); for (int i = 0; i < ${PULSES}; i++) { vec4 q = pulse[i]; if (q.z <= 0. || (q.w >= 0. && int(q.w + .5) != p)) continue;
    float x = (len - q.x) * kind[i].x, r = q.y * wide, e = x > 0. ? exp(-x * x / (r * r)) : exp(x / (r * 3.2)); float mine = seed < 0. ? .5 : smoothstep(.42, .5, fract(sin(seed * 91.7 + kind[i].y * 37.3) * 437.5)) + .06;
    if (kind[i].x > 0.) l.x += e * q.z * mine; else l.y += e * q.z * mine; }
  float f = seed < 0. ? .5 : .12 + 1.1 * pow(fract(seed * 13.7), 2.2); return l + vec2(flood.x * exp(-len / flood.z), flood.y * exp(-(full - len) / flood.w)) * f; }
`;
const VS = COMMON + `
uniform float glow; out vec2 q; out vec4 s; out vec2 lit; out vec3 e; out vec2 nn;
void main(){
  int i = int(at.x), p = int(fibre.x); bool mid = glow > .5; vec4 b = B(i, p); float full = B(N - 1, p).x;
  vec3 m = flat_(where(i, p, mid)), a = flat_(where(i - (mid ? 7 : 1), p, mid)), c = flat_(where(i + (mid ? 7 : 1), p, mid)); vec2 t = c.xy - a.xy; t /= max(length(t), .0001); nn = vec2(-t.y, t.x);
  float bend = 0.; if (mid) { vec3 g = flat_(where(i - 16, p, mid)), h = flat_(where(i + 16, p, mid)); if (B(i - 16, p).y > .5 && B(i + 16, p).y > .5) bend = length(normalize(h.xy - m.xy + 1e-4) - normalize(m.xy - g.xy + 1e-4)) / max(1., length(h.xy - g.xy) * .5); } // a wide glow must not fold over itself in a bend
  float blur = abs(1. - m.z) * 5.5, r = mid ? min(74. * m.z, .62 / max(bend, .001)) * b.y : fibre.w * m.z * b.y, R = b.y < .02 ? 0. : mid ? r : r + blur * .8 + .7 / view.z;
  q = vec2(at.y, R); s = vec4(b.x, own.x, r / max(.01, r + blur * .55), blur / R); e = vec3(b.z, b.y, m.z);
  float end = mid ? min(1., min(float(i), float(N - 1 - i)) / 10.) * B(i + 6, p).y * B(i - 6, p).y : 1.; lit = end * lights(b.x, full, p, mid ? -1. : own.x + fibre.x * .13, mid ? 1.5 : 1.) * (1. - b.z);
  vec2 x = (m.xy + nn * at.y * R) / view.xy * 2. - 1.; float z = (${DEPTH}. / m.z - ${DEPTH}. + 700.) / 5000.; gl_Position = vec4(x.x, -x.y, clamp(z, 0., 1.) * 2. - 1., 1.);
}`;
const FS = `#version 300 es
precision highp float; in vec2 q; in vec4 s; in vec2 lit; in vec3 e; in vec2 nn; out vec4 o;
uniform float glow; uniform vec3 you; uniform vec3 tint; uniform vec3 haze; uniform vec3 room; uniform vec4 view;
float dust(vec2 p){ return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453) - .5; }
void main(){
  float v = q.x, a = abs(v);
  if (glow > .5) { float w = exp(-v * v * 5.) - .0067, c = exp(-v * v * 60.); vec3 l = (mix(you, you * vec3(1., .72, .42), .6) * lit.x + haze * lit.y) * w * .30 + (you * lit.x + tint * lit.y) * c * .13; o = vec4(l + dust(gl_FragCoord.xy) / 255., 0.); return; }
  float soft = clamp(max(s.w * 1.5, 1.4 / (q.y * view.z)), 0., 1.), cover = 1. - smoothstep(1. - soft, 1., a); if (cover < .02) discard;
  // a glass rod: dark in the middle, one hard line where the lamp of the room stands, a soft one opposite, bright rims; the colours part a little
  float up = sqrt(max(0., 1. - v * v)), d = dot(nn, normalize(vec2(.25, 1.))); vec3 u = vec3(v) + vec3(-.055, 0., .06) ;
  float run = .5 + .5 * sin(s.x * .011 + s.y * 60.), run2 = .5 + .5 * sin(s.x * .023 + s.y * 23. + 2.);
  vec3 k1 = (u + .46 * d) / .13, k2 = (u - .5 * d) / .24; vec3 line = exp(-k1 * k1) * (.12 + .88 * run * run), back = exp(-k2 * k2) * (.2 + .8 * run2) * .3, rim = pow(abs(u) * vec3(.985, 1., 1.), vec3(6.)) * .34;
  float dark = mix(1., .3, e.x); vec3 c = vec3(.006, .010, .016) * up + room * (line + back + rim) * dark;
  // light inside: a white core in a coloured body, and the rims carry it out
  float body = .24 + .5 * up + 1.1 * pow(a, 5.), core = exp(-v * v / .11); c += you * lit.x * body * .85 + haze * lit.y * body * .8 + (mix(you, vec3(1.), .55) * lit.x + mix(tint, vec3(1.), .5) * lit.y) * core * 1.25;
  c *= mix(1., .16, smoothstep(.62, .12, e.z)); c = 1.12 * (1. - exp(-c * 1.15)); float al = cover * s.z; o = vec4(c * al, al * .94); gl_FragDepth = al < .35 ? 1. : gl_FragCoord.z;
}`;
// the room: almost black, two far lights in it, and noise so that the dark has no steps
const BV = `#version 300 es
void main(){ vec2 p = vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4. - 1.; gl_Position = vec4(p, 1., 1.); }`;
const BF = `#version 300 es
precision highp float; out vec4 o; uniform vec4 view; uniform vec3 deep; uniform vec4 lampA; uniform vec3 colA; uniform vec4 lampB; uniform vec3 colB;
float dust(vec2 p){ return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453) - .5; }
void main(){ vec2 p = vec2(gl_FragCoord.x, view.w - gl_FragCoord.y) / view.z / view.xy; vec2 a = (p - lampA.xy) / lampA.zw, b = (p - lampB.xy) / lampB.zw; float x = 1. / (1. + dot(a, a) * 3.), y = 1. / (1. + dot(b, b) * 3.);
  o = vec4(deep + colA * x * x + colB * y * y + (dust(gl_FragCoord.xy) + dust(gl_FragCoord.yx + 7.)) * .9 / 255., 1.); }`;
// points of light: dust near the fibre, the cut faces at its ends, sparks
const PV = `#version 300 es
layout(location=0) in vec4 a; layout(location=1) in vec4 c; uniform vec4 view; out vec4 k; void main(){ k = c; gl_Position = vec4(a.x / view.x * 2. - 1., 1. - a.y / view.y * 2., 0., 1.); gl_PointSize = max(1., a.z * view.z); }`;
const PF = `#version 300 es
precision highp float; in vec4 k; out vec4 o; void main(){ float d = length(gl_PointCoord - .5) * 2.; if (k.a < .5) { o = vec4(k.rgb * smoothstep(1., .62, d), 0.); return; }
  // the polished end of a strand, seen from the front: seven cores close together in one halo
  if (k.a < 1.5) { vec2 p = (gl_PointCoord - .5) * 2.; float f = 0.; for (int i = 0; i < 7; i++) { float a = float(i) * 1.0472 + .3; vec2 c = i < 6 ? vec2(cos(a), sin(a)) * .235 : vec2(0.); f += smoothstep(.125, .075, length(p - c)); } o = vec4(k.rgb * exp(-d * d * 6.) * (1. - d) * .55 + mix(k.rgb, vec3(1.), .45) * f, 0.); return; }
  o = vec4(k.rgb * exp(-d * d * 5.) * (1. - d * d), 0.); }`;

const mix = (a, b, f) => a + (b - a) * f, rnd = (s => () => (s = (s * 16807) % 2147483647) / 2147483647)(4711);
class Glass {
  constructor(canvas) {
    Object.assign(this, {c: canvas, cur: null, goal: null, level: 0, want: 0, who: 'user', pulses: [], sparks: [], pins: [], ends: [], t: 0, slip: 0, pace: 1, frames: 0, still: false, off: false, onlight: null});
    this.now = null; this.look = null; this.motes = Array.from({length: 260}, () => [rnd(), rnd(), (rnd() * 1500 - 420), rnd()]);
    let gl = null; try { gl = canvas.getContext('webgl2', {alpha: false, antialias: false, depth: true, powerPreference: 'low-power', preserveDrawingBuffer: false}); } catch {}
    this.gl = gl; this.data = new Float32Array(N * PLIES * 8); if (!gl) { this.second(); return; } this.setup();
    canvas.addEventListener('webglcontextlost', e => { e.preventDefault(); this.lost = true; }); canvas.addEventListener('webglcontextrestored', () => { this.lost = false; this.setup(); this.size(); this.dirty = true; this.go(); });
  }
  setup() {
    const gl = this.gl, sh = (t, s) => { const x = gl.createShader(t); gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(x)); return x; };
    const prog = (v, f) => { const p = gl.createProgram(); gl.attachShader(p, sh(gl.VERTEX_SHADER, v)); gl.attachShader(p, sh(gl.FRAGMENT_SHADER, f)); gl.linkProgram(p); const u = {}; for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i++) { const n = gl.getActiveUniform(p, i).name.replace('[0]', ''); u[n] = gl.getUniformLocation(p, n); } return {p, u}; };
    this.main = prog(VS, FS); this.back = prog(BV, BF); this.dots = prog(PV, PF);
    const buf = d => { const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, d, typeof d === 'number' ? gl.DYNAMIC_DRAW : gl.STATIC_DRAW); return b; };
    const at = new Float32Array(N * 4); for (let i = 0; i < N; i++) at.set([i, -1, i, 1], i * 4);
    const fib = []; for (let p = 0; p < PLIES; p++) for (let i = 0; i < EACH; i++) fib.push(p, i * 2.4 + p * 1.7, i ? 5.2 + rnd() * 3.4 : .6, i ? 1.5 + rnd() * 1.7 : 3.3, rnd(), rnd()); for (let p = 0; p < PLIES; p++) fib.push(p, 0, 0, 1, .5, .5);
    this.vao = gl.createVertexArray(); gl.bindVertexArray(this.vao); buf(at); gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0); this.fibs = buf(new Float32Array(fib)); this.aim(0);
    this.dotVao = gl.createVertexArray(); gl.bindVertexArray(this.dotVao); this.dotBuf = buf(400 * 32); for (const i of [0, 1]) { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, 4, gl.FLOAT, false, 32, i * 16); }
    this.noVao = gl.createVertexArray(); gl.bindVertexArray(null);
    this.tex = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, this.tex); for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.NEAREST], [gl.TEXTURE_MAG_FILTER, gl.NEAREST], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA32F, N, PLIES * 2, 0, gl.RGBA, gl.FLOAT, null); this.dirty = true;
  }
  aim(first) { const gl = this.gl; gl.bindBuffer(gl.ARRAY_BUFFER, this.fibs); [[1, 4, 0], [2, 2, 16]].forEach(([i, n, o]) => { gl.enableVertexAttribArray(i); gl.vertexAttribPointer(i, n, gl.FLOAT, false, 24, first * 24 + o); gl.vertexAttribDivisor(i, 1); }); }
  size() { const r = this.r = Math.min(1.5, devicePixelRatio || 1); this.W = innerWidth; this.H = innerHeight; this.c.width = Math.round(this.W * r); this.c.height = Math.round(this.H * r); if (this.flat || this.plain) this.second(); if (this.two) { this.two.width = this.c.width; this.two.height = this.c.height; this.two.hidden = !(this.flat || this.plain); this.c.hidden = !this.two.hidden; if (!this.two.hidden) this.c.width = this.c.height = 1; } this.dirty = true; }
  // The same fibre as a drawing, for a Mac without WebGL and for the setting "plain": thin lines of glass, lit where light is.
  // It stands still, apart from a voice.
  second() { if (this.two) return; if (!this.gl) this.flat = true; const t = this.two = document.createElement('canvas'); t.id = 'drawing'; t.setAttribute('aria-hidden', 'true'); this.c.after(t); this.pen = t.getContext('2d'); }
  drawing() {
    const g = this.pen, L = this.now, {W, H, r} = this, css = (c, a) => `rgba(${c.map(v => Math.round(255 * Math.min(1, v)))},${a})`, lv = this.level, mineLv = this.who === 'user' ? 0 : lv, userLv = this.who === 'user' ? lv : 0; g.setTransform(r, 0, 0, r, 0, 0); g.globalCompositeOperation = 'source-over'; g.fillStyle = css(L.deep, 1); g.fillRect(0, 0, W, H);
    g.globalCompositeOperation = 'lighter'; g.lineJoin = 'round'; g.lineCap = 'butt'; const step = 2, M = Math.floor(N / step);
    for (let p = 0; p < PLIES; p++) {
      const a = this.cur[p], full = this.len[p], mid = [], lit = []; for (let j = 0; j <= M; j++) { const i = Math.min(N - 1, j * step), k = i * FLOAT, len = this.data[((p + PLIES) * N + i) * 4], u = i / N, w = lv ? Math.sin(3.14 * Math.min(1, u * 1.1)) * lv * (userLv ? 96 * (Math.sin(u * 9.4) * Math.sin(this.t * 13) + .5 * Math.sin(u * 22) * Math.sin(this.t * 21 + 1)) : 55 * Math.sin(u * 15 + this.t * 7)) : 0; const q = project(a[k], a[k + 1] + w, a[k + 2]); mid.push([q[0], q[1], q[2], a[k + 3], a[k + 4], len]);
        let y = L.near[0] * (1 + userLv * 2.4) * Math.exp(-len / L.near[1]), m = L.far[0] * (1 + mineLv * 2.2) * Math.exp(-(full - len) / L.far[1]); for (const s of this.pins) if (s.ply < 0 || s.ply === p) m += s.s * Math.exp(-(((len - s.x) / s.w / 1.6) ** 2)); const d = 1 - a[k + 5]; lit.push([Math.min(1, y * d), Math.min(1, m * d)]); }
      // each fibre in pieces of one brightness, a piece begins where the last one ended
      for (let f = -1; f < EACH; f++) {
        const glow = f < 0, line = mid.map((q, j) => { const a = mid[Math.max(0, j - 1)], b = mid[Math.min(M, j + 1)], tx = b[0] - a[0], ty = b[1] - a[1], l = Math.hypot(tx, ty) || 1, off = glow ? 0 : (Math.cos(p * 1.047 + q[5] / 190) * q[3] * 14 + Math.cos(f * 2.4 + p * 1.7 + q[5] / 150) * (f ? 6 + f : 1) * (1 + .6 * Math.sin(q[5] * .005 + f * 9 + p))) * q[2]; return [q[0] - ty / l * off, q[1] + tx / l * off]; });
        for (let j = 1; j <= M;) {
          if (mid[j][4] < .2 || mid[j - 1][4] < .2) { j++; continue; } const [ly, lm] = lit[j], v = Math.max(ly, lm), mine = ly > lm, band = Math.round(v * 24), near = Math.round(mid[j][2] * 6), from = j; while (j <= M && mid[j][4] >= .2 && (lit[j][0] > lit[j][1]) === mine && Math.round(Math.max(...lit[j]) * 24) === band && Math.round(mid[j][2] * 6) === near) j++; if (j === from) j++;
          const s = mid[from][2], c = L.you.map((y, i) => (y * ly + L.tint[i] * lm) / (ly + lm + .001)), shine = (.10 + .10 * ((f * 7 + p * 3) % 5) / 4); if (glow) { if (v < .03) continue; g.strokeStyle = css(c, .024 * v); } else g.strokeStyle = css(c.map((w, i) => w * v * (.42 + .15 * f) + L.room[i] * shine), 1);
          for (const w of glow ? [64, 38, 20] : [f ? 1 + (f + p) % 3 * .5 : 2.4]) { g.lineWidth = Math.max(.7, w * s); g.beginPath(); g.moveTo(...line[from - 1]); for (let k = from; k < j; k++) g.lineTo(...line[k]); g.stroke(); }
        }
      }
    }
    for (const e of this.ends) { const c = e.you ? L.you : L.tint; g.fillStyle = css(c, Math.min(1, .5 + (e.light ?? 1) * .4)); g.beginPath(); g.arc(e.x, e.y, 6.5, 0, 7); g.fill(); g.fillStyle = css(c, .16); g.beginPath(); g.arc(e.x, e.y, 15, 0, 7); g.fill(); }
    this.onlight?.([...this.spot(0, L.near[0] > L.far[0] ? 200 : full0(this) - 200), Math.max(L.near[0], L.far[0]), L.near[0] > L.far[0] ? L.you : L.haze]);
  }
  // no light travels: then a thought is shown by a light that stays in the knot
  get resting() { return this.plain || this.flat || still.matches; }
  get calm() { return this.still || this.plain || this.flat || still.matches; }

  // six lists of [x, y, z, hold, size, dark]; afterwards all have the same number of points, so any shape flows into any other
  shape(paths, now) {
    const next = paths.map(even), jump = now || this.calm || !this.cur; if (jump) { this.cur = next.map(a => a.slice()); this.vel = next.map(() => new Float32Array(N * FLOAT)); }
    this.goal = next; this.moving = !jump; this.dirty = true; this.go();
  }
  paint(look, now) { this.look = look; if (now || this.calm || !this.now) this.now = structuredClone(look); else this.shifting = true; this.go(); }
  hear(who, v) { this.who = who; this.want = v; this.heardAt = performance.now(); this.go(); }
  // one word: a pulse that leaves the far end, or yours that leaves the near one
  pulse(ply = -1, s = 1, mine = false) { if (this.calm) return; const p = {ply, s, mine, seed: Math.random(), w: 26 + 18 * s, x: null}; if (this.pulses.length >= PULSES) { const near = this.pulses[this.pulses.length - 1]; near.s = Math.min(1.6, near.s + .12); return; } this.pulses.push(p); this.go(); }
  spark(x, y) { if (this.calm) return; for (let i = 0; i < 46; i++) { const a = Math.random() * 6.28, v = 60 + Math.random() ** 2 * 620; this.sparks.push({x, y, vx: Math.cos(a) * v + 90, vy: Math.sin(a) * v - 120, t: .35 + Math.random() * .75, a: 1}); } this.go(); }
  go() { if (this.on || this.off || this.lost) return; this.on = true; this.last = 0; requestAnimationFrame(t => this.tick(t)); }
  tick(t) {
    if (this.off || this.lost || document.hidden) { this.on = false; return; }
    if (!this.last) this.last = t - 34; const dt = Math.min(.05, (t - this.last) / 1000); if (dt < .0315) return requestAnimationFrame(t => this.tick(t)); this.last = t;
    if (this.still) { this.on = false; return this.draw(); }
    if (this.moving) this.flow(dt);
    if (this.shifting) { let far = 0; const f = 1 - Math.exp(-dt * 7), go = (a, b) => { for (const k in b) if (typeof b[k] === 'object') go(a[k], b[k]); else { const d = b[k] - a[k]; far = Math.max(far, Math.abs(d) / (Math.abs(b[k]) + .05)); a[k] += d * f; } }; go(this.now, this.look); if (far < .01) { this.shifting = false; this.now = structuredClone(this.look); } }
    if (t - (this.heardAt || 0) > 260) this.want = 0; this.level += (this.want - this.level) * .34; if (this.level < .004 && !this.want) this.level = 0;
    this.t += dt; const full = this.len?.[0] || 2000;
    for (const p of this.pulses) { if (p.x === null) p.x = p.mine ? -60 : (this.len?.[Math.max(0, p.ply)] || full) + 60; p.x += (p.mine ? 1 : -1) * dt * 1250 * this.pace; } this.pulses = this.pulses.filter(p => p.x > -260 && p.x < full + 900);
    for (const s of this.sparks) { s.vy += 900 * dt; s.x += s.vx * dt; s.y += s.vy * dt; s.a -= dt / s.t; } this.sparks = this.sparks.filter(s => s.a > 0);
    if (this.pulses.length) this.slip += dt * 12 * this.pace;
    this.draw(); if (this.moving || this.shifting || this.level || this.want || this.pulses.length || this.sparks.length) requestAnimationFrame(t => this.tick(t)); else this.on = false;
  }
  flow(dt) {
    let far = 0; for (let p = 0; p < PLIES; p++) { const a = this.cur[p], g = this.goal[p], v = this.vel[p]; for (let i = 0; i < a.length; i++) { const e = g[i] - a[i]; v[i] += (e * 70 - v[i] * 14.5) * dt; a[i] += v[i] * dt; const m = Math.abs(e) + Math.abs(v[i]) * .05; if (m > far) far = m; } }
    if (far < .3) { this.moving = false; this.cur = this.goal.map(a => a.slice()); } this.dirty = true;
  }
  upload() {
    const d = this.data, gl = this.gl; this.len = []; for (let p = 0; p < PLIES; p++) { const a = this.cur[p]; let len = 0; for (let i = 0; i < N; i++) { const k = i * FLOAT, o = (p * N + i) * 4, m = ((p + PLIES) * N + i) * 4; if (i) len += Math.hypot(a[k] - a[k - FLOAT], a[k + 1] - a[k + 1 - FLOAT], a[k + 2] - a[k + 2 - FLOAT]); d[o] = a[k]; d[o + 1] = a[k + 1]; d[o + 2] = a[k + 2]; d[o + 3] = a[k + 3]; d[m] = len; d[m + 1] = a[k + 4]; d[m + 2] = a[k + 5]; } this.len.push(len); }
    this.dirty = false; if (!gl) return; gl.bindTexture(gl.TEXTURE_2D, this.tex); gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, N, PLIES * 2, gl.RGBA, gl.FLOAT, d);
  }
  // how far along a strand the place lies that is seen nearest to x, y
  along([x, y], ply) { let best = 1e9, at = 0; const a = this.cur[ply]; for (let i = 0; i < N; i++) { const k = i * FLOAT; if (a[k + 4] < .5) continue; const [sx, sy] = project(a[k], a[k + 1], a[k + 2]), d = (sx - x) ** 2 + (sy - y) ** 2; if (d < best) { best = d; at = i; } } return this.data[((ply + PLIES) * N + at) * 4]; }
  // where a place on a strand lies on the screen: [x, y, scale]
  spot(p, len) { const a = this.cur[p], f = Math.max(0, Math.min(1, len / this.len[p])), k = Math.round(f * (N - 1)) * FLOAT; return project(a[k], a[k + 1], a[k + 2]); }
  draw() {
    if (!this.cur || !this.now || this.off || this.lost) return; this.frames++; const {gl, W, H, now: L} = this; if (this.dirty) this.upload(); if (this.pins.length && (this.moving || this.pins.some(q => q.x === undefined))) this.pins = this.pins.flatMap(q => q.x !== undefined ? [{...q, x: this.along(q.near, Math.max(0, q.ply))}] : q.each ? Array.from({length: PLIES}, (_, i) => ({...q, x: this.along(q.near, i), ply: i})) : [{...q, x: this.along(q.near, 0), ply: -1}]); if (this.flat || this.plain) return this.drawing(); const lv = this.level;
    gl.viewport(0, 0, this.c.width, this.c.height); gl.disable(gl.DEPTH_TEST); gl.disable(gl.BLEND); const view = u => gl.uniform4f(u.view, W, H, this.r, this.c.height);
    gl.useProgram(this.back.p); gl.bindVertexArray(this.noVao); let u = this.back.u; view(u); gl.uniform3fv(u.deep, L.deep); gl.uniform4fv(u.lampA, L.a.at); gl.uniform4fv(u.lampB, L.b.at); const k = 1 + lv * .9; gl.uniform3f(u.colA, L.a.c[0] * k, L.a.c[1] * k, L.a.c[2] * k); gl.uniform3fv(u.colB, L.b.c); gl.drawArrays(gl.TRIANGLES, 0, 3);
    gl.useProgram(this.main.p); gl.bindVertexArray(this.vao); u = this.main.u; view(u); gl.bindTexture(gl.TEXTURE_2D, this.tex); gl.uniform1i(u.path, 0); gl.uniform4f(u.shake, this.calm && !this.still ? 0 : lv * (this.who === 'user' ? 96 : 60), this.t, this.who === 'user' ? 1 : 0, 0); gl.uniform1f(u.slip, this.slip);
    const user = this.who === 'user' ? lv : 0, mine = this.who === 'user' ? 0 : lv; gl.uniform4f(u.flood, L.near[0] * (1 + user * 2.4), L.far[0] * (1 + mine * 2.2), L.near[1], L.far[1]);
    const a = new Float32Array(PULSES * 4), b = new Float32Array(PULSES * 2); [...this.pins, ...this.pulses].slice(0, PULSES).forEach((p, i) => { a.set([p.x ?? -9999, p.w, p.x === null ? 0 : p.s, p.ply ?? -1], i * 4); b.set([p.mine ? 1 : -1, p.seed], i * 2); }); gl.uniform4fv(u.pulse, a); gl.uniform2fv(u.kind, b);
    gl.uniform3fv(u.you, L.you); gl.uniform3fv(u.tint, L.tint); gl.uniform3fv(u.haze, L.haze); gl.uniform3fv(u.room, L.room);
    gl.enable(gl.BLEND); gl.enable(gl.DEPTH_TEST); gl.depthMask(true); gl.clearDepth(1); gl.clear(gl.DEPTH_BUFFER_BIT); gl.depthFunc(gl.LEQUAL); gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA); gl.uniform1f(u.glow, 0); this.aim(0); gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, N * 2, PLIES * EACH);
    gl.disable(gl.DEPTH_TEST); gl.blendFunc(gl.ONE, gl.ONE); gl.uniform1f(u.glow, 1); this.aim(PLIES * EACH); gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, N * 2, PLIES);
    this.points(L, user, mine);
  }
  points(L, user, mine) {
    const {gl, W, H} = this, out = [], push = (x, y, s, c, f, disc = 2) => out.push(x, y, s, 0, c[0] * f, c[1] * f, c[2] * f, disc);
    // the lights that dust can catch
    const lamps = [...this.pins, ...this.pulses].filter(p => p.x !== null).map(p => { const ply = Math.max(0, p.ply); return [...this.spot(ply, p.x), p.s * (p.x < 0 || p.x > this.len[ply] ? 0 : 1), p.mine ? L.you : L.haze]; });
    const n = this.spot(0, 90), f = this.spot(0, this.len[0] - 90); lamps.push([...n, L.near[0] * (1 + user * 2), L.you], [...f, L.far[0] * (1 + mine * 2), L.haze]); for (let i = 1; i < 6; i++) { const s = this.spot(0, this.len[0] * i / 6), d = this.len[0] / 6; lamps.push([...s, L.near[0] * (1 + user * 2) * Math.exp(-d * i / L.near[1]) + L.far[0] * (1 + mine * 2) * Math.exp(-d * (6 - i) / L.far[1]), L.near[0] > L.far[0] ? L.you : L.haze]); }
    for (const m of this.motes) { const [x, y, s] = project(m[0] * W * 1.5 - W * .25, m[1] * H * 1.5 - H * .25, m[2]); let r = 0, g = 0, b = 0; for (const [lx, ly, ls, li, c] of lamps) { const d = (x - lx) ** 2 + (y - ly) ** 2, k = li * Math.exp(-d / 34000) * .95; if (k > .004) { r += c[0] * k; g += c[1] * k; b += c[2] * k; } } if (r + g + b < .012) continue; const blur = Math.abs(1 - s) * 16, z = 1.6 + m[3] * 1.6 + blur, q = Math.min(1, 7 / (z * z)) + .035; out.push(x, y, z, 0, r * q, g * q, b * q, 0); }
    // the cut faces: a fibre that ends towards you is a small bright disc
    for (const e of this.ends) { const c = e.you ? L.you : L.tint; push(e.x, e.y, 62 * (e.size || 1), c, e.light ?? 1, 1); }
    for (const s of this.sparks) push(s.x, s.y, 5 + 9 * s.a, [1, .55 + .4 * s.a, .2 + .7 * s.a], Math.min(1, s.a * 1.6));
    if (out.length) { const d = new Float32Array(out.slice(0, 400 * 8)); gl.useProgram(this.dots.p); gl.bindVertexArray(this.dotVao); gl.uniform4f(this.dots.u.view, W, H, this.r, this.c.height); gl.bindBuffer(gl.ARRAY_BUFFER, this.dotBuf); gl.bufferSubData(gl.ARRAY_BUFFER, 0, d); gl.drawArrays(gl.POINTS, 0, d.length / 8); }
    if (this.onlight) { let best = null; for (const l of lamps) if (l[3] > (best?.[3] ?? .15)) best = l; this.onlight(best); }
  }
}
const full0 = g => g.len[0];
const project = (x, y, z) => { const s = DEPTH / Math.max(60, DEPTH + z), cx = innerWidth / 2, cy = innerHeight / 2; return [cx + (x - cx) * s, cy + (y - cy) * s, s]; };
// the place in the room that is seen at x, y on the screen when it lies at depth z
const unproject = (x, y, z) => { const s = DEPTH / (DEPTH + z), cx = innerWidth / 2, cy = innerHeight / 2; return [cx + (x - cx) / s, cy + (y - cy) / s, z]; };
// about the same distance between all points, closer where it bends, then a little smoothing so that corners become bends
function even(pts) {
  const L = [0]; for (let i = 1; i < pts.length; i++) { let bend = 0; if (i > 1) { const a = Math.atan2(pts[i][1] - pts[i - 1][1], pts[i][0] - pts[i - 1][0]) - Math.atan2(pts[i - 1][1] - pts[i - 2][1], pts[i - 1][0] - pts[i - 2][0]); bend = Math.abs(Math.atan2(Math.sin(a), Math.cos(a))); } L.push(L[i - 1] + Math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1], (pts[i][2] - pts[i - 1][2]) * .6) + Math.min(.5, bend) * 70); }
  const T = L[L.length - 1], o = new Float32Array(N * FLOAT); let j = 0;
  for (let i = 0; i < N; i++) { const d = T * i / (N - 1); while (j < pts.length - 2 && L[j + 1] < d) j++; const s = L[j + 1] - L[j], f = s ? Math.min(1, (d - L[j]) / s) : 0; for (let k = 0; k < FLOAT; k++) o[i * FLOAT + k] = mix(pts[j][k], pts[j + 1][k], f); if (!pts[j][4] || !pts[j + 1][4]) o[i * FLOAT + 4] = 0; }
  for (let n = 0; n < 14; n++) { const c = o.slice(); for (let i = 1; i < N - 1; i++) { const k = i * FLOAT; if (c[k + 4] > .1 && c[k + 4 - FLOAT] > .1 && c[k + 4 + FLOAT] > .1) for (const m of [0, 1, 2, 3]) o[k + m] = (c[k + m - FLOAT] + 2 * c[k + m] + c[k + m + FLOAT]) / 4; } }
  return o;
}
window.Glass = Glass; window.project = project; window.unproject = unproject;
})();
