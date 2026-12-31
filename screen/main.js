import {Orb} from './orb.js';
import {Panes} from './panes.js';
const $ = s => document.querySelector(s), el = (t, c, x) => { const e = document.createElement(t); if (c) e.className = c; if (x !== undefined) e.textContent = x; return e; };
const q = new URLSearchParams(location.search), token = q.get('t') || '', native = window.webkit?.messageHandlers?.jarvis;
const S = {agents: new Map(), asks: new Map(), engine: {state: 'starting'}, settings: {}, to: 'main', seq: 0, spoken: '', heard: '', voice: {}, voices: [], talk: []};
const panes = new Panes($('#panes'), $('#shelf'), id => S.agents.get(id)?.name || id, () => document.body.classList.toggle('quiet', !panes.any()));

let post = (path, body) => fetch(path, {method: 'POST', headers: {'Content-Type': 'application/json', 'X-Jarvis-Token': token}, body: JSON.stringify(body)}).then(r => { if (!r.ok) throw new Error(r.status); });
const send = (path, body) => post(path, body).catch(() => note('That did not reach the core.'));
const app = m => native?.postMessage(m);

// ---- agents around the ball
const nodes = new Map();
const orb = new Orb($('#orb'), (id, x, y, left, room) => {
  const n = nodes.get(id); if (!n) return;
  n.style.maxWidth = Math.round(room) + 'px';
  n.classList.toggle('left', left);
  n.style.transform = `translate(${Math.round(left ? x - n.offsetWidth : x)}px,${Math.round(y - n.offsetHeight / 2)}px)`;
});
const WORDS = {ready: 'waits for its turn', thinking: 'thinks', writing: 'writes', tool: 'works', waiting: 'asks you', frozen: 'frozen', done: 'done', failed: 'failed'};
function drawAgents() {
  const shown = [...S.agents.values()].filter(a => a.id !== 'main' && !a.gone).slice(-6);
  for (const [id, n] of nodes) if (!shown.some(a => a.id === id)) { n.remove(); nodes.delete(id); }
  for (const a of shown) {
    let n = nodes.get(a.id);
    if (!n) { n = el('button', 'ag'); n.append(el('b'), el('span')); n.onclick = () => pick(S.to === a.id ? 'main' : a.id); $('#ring').append(n); nodes.set(a.id, n); }
    n.children[0].textContent = a.name; n.children[1].textContent = a.why && a.state !== 'done' ? `${WORDS[a.state]}: ${a.why}` : WORDS[a.state] || a.state;
    n.title = a.task || ''; n.setAttribute('aria-pressed', S.to === a.id);
    const left = n.classList.contains('left');
    n.className = 'ag ' + (left ? 'left ' : '') + (a.state === 'thinking' || a.state === 'writing' ? 'hot' : a.state);
  }
  orb.agents = shown; mood();
}
function pick(id) {
  S.to = S.agents.has(id) ? id : 'main'; const a = S.agents.get(S.to);
  $('#to').textContent = S.to === 'main' ? 'Jarvis' : a.name; panes.focus(S.to === 'main' ? null : S.to); drawAgents(); tools(); $('#say').focus();
}
function tools() {
  $('#to').querySelectorAll('button').forEach(b => b.remove()); const a = S.agents.get(S.to); if (!a || S.to === 'main') return;
  const b = el('button', '', a.state === 'frozen' ? ' Thaw' : ' Freeze'); b.type = 'button'; b.style.marginLeft = '10px'; b.onclick = () => send(a.state === 'frozen' ? '/thaw' : '/freeze', {id: a.id});
  if (!['done', 'failed'].includes(a.state)) $('#to').append(b);
}

// ---- what it does, in words
const GB = m => (m / 1024).toFixed(1) + ' GB';
function mood() {
  const e = S.engine, busy = [...S.agents.values()].find(a => a.state === 'thinking' || a.state === 'writing'), who = busy && busy.id !== 'main' ? busy.name : '';
  const waiting = [...S.agents.values()].filter(a => a.state === 'frozen' && a.id !== 'main').length, main = S.agents.get('main');
  let d = 'Ready', w = '';
  if (e.state === 'parked') { d = 'Frozen in time'; w = e.why || 'The model left the memory to make room.'; }
  else if (e.state === 'off') { d = 'The model is off'; w = e.why || ''; }
  else if (e.state === 'starting') { d = 'Waking up'; w = e.why || 'The model comes back from the SSD.'; }
  else if (S.asks.size) d = 'Your word, please';
  else if (S.voice.listening) d = 'Listening';
  else if (busy) { d = e.state === 'reading' ? 'Reading' : busy.state === 'thinking' ? 'Thinking' : 'Writing'; if (who) w = 'for ' + who; }
  else if (main?.state === 'frozen') { d = 'Waiting for the others'; w = 'Jarvis is frozen until they report.'; }
  else if ([...S.agents.values()].some(a => a.state === 'tool')) { d = 'Working'; w = 'Tools run. The model is free.'; }
  if (!w && e.wps) w = `${e.wps.toFixed(0)} tokens a second`;
  if (S.mem?.level === 'yellow' && e.state !== 'parked') w = `Memory is short: ${GB(S.mem.available)} left. ` + w;
  $('#doing').textContent = d; $('#why').textContent = w;
  orb.mode = e.state; orb.to.ice = e.state === 'parked' || e.state === 'off' ? 1 : main?.state === 'frozen' && !busy ? .55 : 0; orb.to.heat = busy ? (e.state === 'reading' ? .55 : 1) : 0;
  document.body.classList.toggle('parked', e.state === 'parked');
  $('#stop').hidden = !(busy || S.voice.speaking || [...S.agents.values()].some(a => a.state === 'tool'));
  $('#talk').setAttribute('aria-pressed', !!S.voice.handsFree); void waiting;
}
function caption() {
  $('#you').textContent = S.heard; const it = $('#it'), cut = S.spoken.length > 340 ? '… ' + S.spoken.slice(-330).replace(/^\S*\s/, '') : S.spoken;
  it.replaceChildren(document.createTextNode(cut)); if (S.tail) it.append(el('i', '', ' ' + S.tail));
}
function note(t) { S.spoken = t; S.tail = ''; caption(); }

// ---- questions for the user
function drawAsks() {
  const box = $('#asks'); box.replaceChildren(); document.body.classList.toggle('asking', S.asks.size > 0);
  for (const a of S.asks.values()) {
    const c = el('div', 'ask'); c.append(el('small', '', S.agents.get(a.id)?.name || 'Jarvis'), el('h3', '', a.title), el('pre', '', a.detail));
    const b = (t, k, body, cl) => { const e = el('button', cl, t); e.type = 'button'; e.append(el('kbd', '', k)); e.onclick = () => answer(a.ask, body); c.append(e); };
    b('Yes', 'Y', {yes: true}, 'yes'); b('No', 'N', {yes: false}); if (a.always) b(`Always ${a.always}`, 'A', {yes: true, always: true});
    box.append(c);
  }
  mood();
}
function answer(ask, body) { S.asks.delete(ask); drawAsks(); send('/answer', {ask, ...body}); }

// ---- everything the core tells
const on = {
  hello(e) {
    S.agents = new Map(e.agents.map(a => [a.id, a])); S.asks = new Map((e.asks || []).map(a => [a.ask, a])); S.engine = e.engine; S.settings = e.settings || {}; S.workspace = e.workspace;
    if (e.memory) on.memory(e.memory); drawAgents(); drawAsks();
  },
  agent(e) {
    const old = S.agents.get(e.id); S.agents.set(e.id, {...old, ...e});
    if (['done', 'failed'].includes(e.state) && e.id !== 'main') setTimeout(() => { const a = S.agents.get(e.id); if (a && ['done', 'failed'].includes(a.state)) { a.gone = true; if (S.to === e.id) pick('main'); drawAgents(); } }, e.state === 'done' ? 9000 : 60000);
    drawAgents(); if (S.to === e.id) tools(); panes.heat([...S.agents.values()].filter(a => a.state === 'writing' || a.state === 'tool').map(a => a.id));
  },
  text(e) {
    if (e.think) return; if (e.id !== 'main') { panes.prose(e.id, e.delta); return; }
    S.full = (S.full || '') + e.delta; if (!S.voiceOn) { S.spoken = plain(S.full); S.tail = ''; caption(); }
    if (/```|^\s*\|/m.test(S.full)) panes.prose('main', S.full, true);
  },
  tool(e) { if (e.phase === 'start') panes.start(e); else if (e.phase === 'out') panes.out(e); else panes.end(e); },
  diff(e) { panes.diff(e); },
  ask(e) { S.asks.set(e.ask, e); drawAsks(); },
  asked(e) { S.asks.delete(e.ask); drawAsks(); },
  say(e) { if (e.text) { S.voiceOn = !!native && S.settings.voice !== false; if (e.n <= 1) S.spoken = ''; if (S.voiceOn) { S.spoken = (S.spoken + ' ' + e.text).trim(); caption(); } } if (e.end) S.voiceOn = false; },
  hush() { orb.to.level = 0; },
  heard(e) { S.heard = e.text; S.spoken = ''; S.full = ''; S.tail = ''; caption(); if (e.final) S.talk.push(['u', e.text]); },
  level(e) { orb.to.level = e.v; orb.to.who = e.who; clearTimeout(S.lt); S.lt = setTimeout(() => orb.to.level = 0, 220); },
  turn(e) { orb.turn = e; S.engine.wps = e.wrote > 4 ? e.wrote / Math.max(1, e.write_ms) * 1000 : S.engine.wps; if (e.id === 'main' && S.full) { S.talk.push(['a', S.full]); S.full = ''; } mood(); },
  engine(e) { S.engine = {...S.engine, ...e}; mood(); },
  memory(e) {
    S.mem = e; orb.mem = e; const m = $('#mem'); m.replaceChildren();
    for (const [c, t, v] of [['s', 'macOS', e.total - e.available - e.engine - e.tools], ['q', 'Qwen 4', e.engine], ['t', 'Tools', e.tools], ['f', 'Free', e.available], ...(e.swap > 50 ? [['x', 'Swap', e.swap]] : [])]) { const p = el('span', c, t + ' '); p.append(el('b', '', (Math.max(0, v) / 1024).toFixed(1))); m.append(p); }
    m.append(el('span', 's', 'GB')); mood();
  },
  guard(e) { S.guard = e; if (e.action) S.talk.push(['t', `${e.action}. ${e.why || ''}`]); mood(); },
  error(e) { panes.say(e.text, e.id ? S.agents.get(e.id)?.name : '', true); },
  settings(e) { S.settings = e; drawSettings(); },
};
export function feed(e) { if (e.seq) S.seq = e.seq; on[e.type]?.(e); }
const plain = t => t.replace(/```[\s\S]*?(```|$)/g, ' ').replace(/[*_`#]/g, '').replace(/\s+/g, ' ').trim();

// ---- the user
$('#line').onsubmit = e => { e.preventDefault(); const t = $('#say').value.trim(); if (!t) return; $('#say').value = ''; S.heard = t; S.spoken = S.full = S.tail = ''; caption(); S.talk.push(['u', t]); send('/say', {text: t, to: S.to}); };
$('#stop').onclick = () => { app({do: 'stopTalking'}); send('/stop', S.to === 'main' ? {} : {id: S.to}); };
let held = 0;
const talk = down => { if (!native) return note('Speaking needs the Mac app. Typing works everywhere.'); if (down) { held = performance.now(); app({do: 'talk', on: true}); } else { app({do: 'talk', on: false}); if (performance.now() - held < 250) app({do: 'handsFree', on: !S.voice.handsFree}); } };
$('#talk').onpointerdown = e => { e.target.setPointerCapture?.(e.pointerId); talk(true); }; $('#talk').onpointerup = () => talk(false);
addEventListener('keydown', e => {
  const typing = document.activeElement === $('#say') && $('#say').value, first = [...S.asks.values()][0];
  if (e.key === 'Escape') { if (!$('#log').hidden || !$('#set').hidden) { $('#log').hidden = $('#set').hidden = true; } else $('#stop').click(); return; }
  if (first && !typing && !e.metaKey && !e.ctrlKey) { const k = e.key.toLowerCase(); if ('yna'.includes(k) && (k !== 'a' || first.always)) { e.preventDefault(); answer(first.ask, k === 'n' ? {yes: false} : {yes: true, ...(k === 'a' ? {always: true} : {})}); return; } }
  if (e.code === 'Space' && !typing && !e.repeat && !['BUTTON', 'SELECT'].includes(document.activeElement?.tagName) && $('#set').hidden) { e.preventDefault(); talk(true); }
  else if (e.key.length === 1 && !e.metaKey && !e.ctrlKey && document.activeElement === document.body) $('#say').focus();
});
addEventListener('keyup', e => { if (e.code === 'Space' && held) { const h = held; held = 0; if (h) { app({do: 'talk', on: false}); if (performance.now() - h < 250) app({do: 'handsFree', on: !S.voice.handsFree}); } } });
$('#open-log').onclick = async () => {
  const box = $('#talks'); box.replaceChildren(); $('#log').hidden = false; let rows = S.talk;
  try { const r = await fetch('/agents/' + S.to, {headers: {'X-Jarvis-Token': token}}); if (r.ok) rows = (await r.json()).messages.filter(m => m.role !== 'system').map(m => [m.role === 'user' ? 'u' : m.role === 'tool' ? 't' : 'a', m.content || (m.tool_calls || []).map(c => c.function.name + ' ' + c.function.arguments).join('\n')]); } catch {}
  for (const [c, t] of rows) if (t) box.append(el('p', c, t.length > 4000 ? t.slice(0, 4000) + ' …' : t)); box.scrollTop = 1e9; $('#log .x').focus();
};
$('#open-set').onclick = () => { app({do: 'voices'}); drawSettings(); $('#set').hidden = false; $('#set .x').focus(); };
document.querySelectorAll('.x').forEach(b => b.onclick = () => b.closest('aside').hidden = true);
function drawSettings() {
  const o = $('#opts'), s = S.settings; o.replaceChildren(); const put = body => send('/settings', body);
  const row = (t, i, h) => { const l = el('label'); l.append(el('span', '', t), i); if (h) l.append(el('small', '', h)); o.append(l); return i; };
  const pickOne = (list, v, f) => { const e = el('select'); for (const [k, t] of list) { const p = el('option', '', t); p.value = k; p.selected = k === v; e.append(p); } e.onchange = () => f(e.value); return e; };
  const box = (v, f) => { const e = el('input'); e.type = 'checkbox'; e.checked = !!v; e.onchange = () => f(e.checked); return e; };
  row('Before it runs or changes something', pickOne([['ask', 'Ask me'], ['auto', 'Go ahead']], s.mode, v => put({mode: v})), 'It always asks before sudo, git push and deleting outside the workspace.');
  row('Speak the answers', box(s.voice !== false, v => put({voice: v})));
  if (native) {
    row('Voice', pickOne(S.voices.map(v => [v.id, `${v.name}, ${v.quality}`]), S.voice.voice, v => app({do: 'setVoice', id: v, rate: S.voice.rate})), 'Premium voices sound best. They are a free download in the system settings.');
    const b = el('button', '', 'Get more voices'); b.type = 'button'; b.onclick = () => app({do: 'openVoiceSettings'}); const r = el('div', 'row'); r.append(el('span'), b); o.append(r);
    for (const [k, t] of [['microphone', 'The microphone'], ['speech', 'Speech recognition']]) if (S.voice.permission?.[k] === 'denied') o.append(el('p', 'bad', `${t} is not allowed yet: System Settings, Privacy & Security.`));
  } else o.append(el('p', '', 'Voice needs the Mac app.'));
  const w = el('button', '', S.workspace || s.workspace || 'Choose'); w.type = 'button'; w.onclick = () => { if (native) return app({do: 'chooseWorkspace'}); const p = prompt('Folder', S.workspace); if (p) put({workspace: p}); }; row('Workspace', w, 'Agents may read here without asking.');
  const n = el('input'); n.type = 'number'; n.min = 1; n.max = 6; n.value = s.max_agents || 6; n.onchange = () => put({max_agents: +n.value}); row('Agents at most', n);
  row('Go on by itself after a restart', box(s.resume, v => put({resume: v})));
}
window.jarvisNative = e => { if (e.type === 'voices') S.voices = e.list; else { S.voice = {...S.voice, ...e}; if (e.workspace) { S.workspace = e.workspace; send('/settings', {workspace: e.workspace}); } } mood(); if (!$('#set').hidden) drawSettings(); };

// ---- the wire
function connect() {
  const es = new EventSource(`/events?t=${encodeURIComponent(token)}` + (S.seq ? `&since=${S.seq}` : ''));
  es.onopen = () => { $('#off').hidden = true; }; es.onmessage = e => feed(JSON.parse(e.data));
  es.onerror = () => { es.close(); $('#off').hidden = false; setTimeout(connect, 1000); };
}
document.body.classList.add('quiet');
if (q.has('demo')) { post = async () => {}; import('./demo.js').then(d => d.play(feed, q.get('demo'))); } else connect();
$('#say').focus();
