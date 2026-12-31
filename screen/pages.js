// Settings, models, plugins and what was earlier. All of it is made from data of the core, nothing is listed here by hand.
(() => {
const {el, clip, grow, inline} = words, quiet = () => {}; let api, S, live = {};
const button = (t, run, c = 'word') => { const b = el('button', c, t); b.type = 'button'; b.onclick = run; return b; };
const TABS = [['settings', 'Settings'], ['models', 'Models'], ['plugins', 'Plugins']];
function frame(box, is) {
  const side = el('nav', 'side'), body = el('div', 'body'); side.setAttribute('aria-label', 'Pages');
  for (const [k, t] of TABS) { const b = button(t, () => api.view(k), 'top'); if (k === is) b.setAttribute('aria-current', 'page'); side.append(b); }
  side.append(el('hr')); box.append(side, body); return [side, body];
}
const wait = body => { const p = el('p', 'empty', 'One moment.'), t = setTimeout(() => body.append(p), 250); return () => { clearTimeout(t); p.remove(); }; };
const fault = (body, e, again) => { const p = el('p', 'empty', e.status === 404 || e.status === 405 ? 'My program does not know this page yet. A newer version will.' : e.status ? `That did not work: ${e.message}.` : 'I cannot reach my program.'); body.replaceChildren(p, button('Try again', again)); };
const wrong = (line, e) => { line.querySelector('.fault')?.remove(); const f = el('p', 'fault', e.status ? `That did not work: ${e.message}.` : 'I cannot reach my program.'); f.setAttribute('role', 'alert'); line.append(f); };
// removing asks once more, in the same place
const remove = (sure, run) => { const b = button('Remove', () => { if (b.dataset.sure) return run(); b.dataset.sure = 1; b.textContent = sure; }); b.onblur = () => { delete b.dataset.sure; b.textContent = 'Remove'; }; return b; };

// ---- settings
const num = v => Number(v).toLocaleString('en-US', {maximumFractionDigits: 3}), same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
// one form for all lists of settings
function rule(s) {
  const type = {boolean: 'bool', switch: 'bool', integer: 'int', number: 'real', float: 'real', string: 'text', path: 'text', enum: 'choice'}[s.type] || s.type || 'text', r = Array.isArray(s.range) ? {min: s.range[0], max: s.range[1]} : s.range || {}, about = s.help || s.about || s.description || '', first = about.split(/(?<=\.)\s/)[0];
  const c = s.choices || s.options || (Array.isArray(s.values) ? s.values : null) || (type === 'choice' && Array.isArray(s.range) ? s.range : null), label = x => String(x)[0]?.toUpperCase() + String(x).slice(1);
  return {...s, type: c?.length ? 'choice' : type, min: s.min ?? r.min, max: s.max ?? r.max, step: s.step ?? r.step ?? (type === 'int' ? 1 : .05), title: (s.title || first.replace(/\.$/, '') || s.key).replace(/`/g, ''), about: s.title ? about : about.slice(first.length).trim(), group: s.group || 'Other', unit: s.unit || '', live: s.live ?? !(s.restart || s.applies === 'restart' || s.when === 'restart'),
    choices: c?.length ? c.map(x => typeof x === 'object' ? {value: x.value ?? x.key, label: x.label || x.title || x.text || label(x.value ?? x.key), about: x.help || x.about} : {value: x, label: label(x)}) : null};
}
async function known() {
  let r; try { r = await api.call('/settings'); } catch (e) { if (!e.status) throw e; r = {}; }
  let list = Array.isArray(r.settings) ? r.settings : r.schema?.settings || (Array.isArray(r.schema) ? r.schema : null), values = r.values || (list ? {} : r), presets = r.presets || r.schema?.presets;
  if (!list && !api.demo) { const f = await fetch('settings.schema.json').then(x => x.ok ? x.json() : null).catch(() => null); if (f?.settings) { list = f.settings; presets = f.presets; } }
  // a list without titles gets those of this screen; what the core says about values always wins
  if (list) { const mine = new Map(basicSettings.settings.map(s => [s.key, s])); list = list.map(s => { const b = mine.get(s.key); if (!b || s.title) return s; const labels = new Map((b.choices || []).map(c => [c.value, c.label])); return {...b, ...s, help: b.help || '', min: s.min ?? b.min, max: s.max ?? b.max, step: b.step, live: s.live ?? (s.restart === undefined ? b.live : !s.restart), choices: s.choices?.map(c => labels.has(c) ? {value: c, label: labels.get(c)} : c)}; }); if (!presets) presets = basicSettings.presets; }
  // what the core has and no list explains still gets a line, under its own name
  if (!list) { list = basicSettings.settings.filter(s => api.demo || s.key in values); for (const [key, x] of Object.entries(values)) if (!list.some(s => s.key === key) && typeof x !== 'object') list.push({key, title: key, type: typeof x === 'boolean' ? 'bool' : typeof x === 'number' ? (Number.isInteger(x) ? 'int' : 'real') : 'text', group: 'More', live: true}); }
  const rules = list.map(rule), v = {}; for (const s of rules) v[s.key] = values[s.key] ?? s.value ?? s.default; if ('workspace' in v && !v.workspace) v.workspace = S.workspace || ''; Object.assign(S.settings, v); return {rules, v, presets: presets || basicSettings.presets};
}
function control(s, value, put) {
  const id = 'set-' + s.key.replace(/\W/g, '-'), box = el('div', 'ctl');
  if (s.type === 'bool' || (s.type === 'choice' && s.choices.length < 6 && s.choices.reduce((n, c) => n + c.label.length, 0) < 60)) {
    const g = el('div', 'seg'); g.setAttribute('role', 'radiogroup'); g.setAttribute('aria-label', s.title);
    for (const c of s.choices || [{value: true, label: 'Yes'}, {value: false, label: 'No'}]) { const l = el('label', '', c.label), i = el('input'); i.type = 'radio'; i.name = id; i.checked = same(c.value, value); i.onchange = () => put(c.value); if (c.about) l.title = c.about; l.append(i); g.append(l); } box.append(g);
  } else if (s.type === 'choice') {
    const x = el('select'); x.id = id; for (const c of s.choices) { const o = el('option', '', c.label); o.value = String(c.value); o.selected = same(c.value, value); x.append(o); } x.onchange = () => put(s.choices.find(c => String(c.value) === x.value).value); box.append(x);
  } else if (s.type === 'int' || s.type === 'real') {
    const n = el('input'); n.type = 'number'; n.id = id; n.value = value; n.step = s.type === 'int' ? 1 : 'any'; if (s.min !== undefined) n.min = s.min; if (s.max !== undefined) n.max = s.max;
    const fit = x => { x = Math.min(s.max ?? x, Math.max(s.min ?? x, x)); return s.type === 'int' ? Math.round(x) : +x.toFixed(3); };
    if (s.min !== undefined && s.max !== undefined && s.max > s.min) { // a wide range moves in equal steps of size, not of number
      const wide = s.min > 0 && s.max / s.min > 60, r = el('input'), pos = v => wide ? Math.log(v / s.min) / Math.log(s.max / s.min) * 100 : (v - s.min) / (s.max - s.min) * 100, val = p => { const v = wide ? s.min * (s.max / s.min) ** (p / 100) : s.min + (s.max - s.min) * p / 100, step = wide ? Math.max(s.step, 10 ** (Math.floor(Math.log10(v)) - 1)) : s.step; return fit(p <= 0 ? s.min : p >= 100 ? s.max : Math.round(v / step) * step); };
      r.type = 'range'; r.min = 0; r.max = 100; r.step = wide ? .5 : Math.max(.01, s.step / (s.max - s.min) * 100); r.value = pos(value); r.setAttribute('aria-label', s.title); const lit = () => { r.style.setProperty('--at', r.value + '%'); r.setAttribute('aria-valuetext', `${num(n.value)} ${s.unit}`); }; lit(); r.oninput = () => { n.value = val(+r.value); lit(); }; r.onchange = () => put(+n.value); n.addEventListener('change', () => { r.value = pos(fit(+n.value)); lit(); }); box.append(r); }
    n.onchange = () => { if (n.value === '' || isNaN(+n.value)) { n.value = value; return; } const v = fit(+n.value); n.value = v; put(v); }; box.append(n); if (s.unit) box.append(el('span', 'unit', s.unit));
  } else { const i = el('input'); i.type = 'text'; i.id = id; i.value = value ?? ''; i.spellcheck = false; i.onchange = () => put(i.value.trim()); box.append(i); if ((s.pick === 'folder' || s.key === 'workspace') && api.app()) box.append(button('Choose', () => api.native({do: 'chooseWorkspace'}))); }
  return [box, id];
}
// the chapter of a document that a setting names, if the core serves that document; otherwise nothing is shown
async function chapter(ref) {
  const [path, id] = ref.replace(/^\//, '').split('#'); if (api.demo) return ''; const r = await fetch('/' + path).catch(() => null); if (!r?.ok || /html/.test(r.headers.get('Content-Type') || '')) return ''; const l = (await r.text()).split('\n'), slug = t => t.toLowerCase().replace(/[`*]/g, '').replace(/[^\w\s.-]/g, '').trim().replace(/[\s.]+/g, '-'), at = l.findIndex(x => /^#+\s/.test(x) && slug(x.replace(/^#+\s*/, '')) === (id || '').replace(/\./g, '-')); if (at < 0) return ''; const deep = /^#+/.exec(l[at])[0].length, end = l.findIndex((x, i) => i > at && /^#+\s/.test(x) && /^#+/.exec(x)[0].length <= deep); return l.slice(at + 1, end < 0 ? undefined : end).join('\n').trim();
}
const readable = (s, v) => s.type === 'bool' ? (v ? 'yes' : 'no') : s.choices ? (s.choices.find(c => same(c.value, v))?.label || v) : v === '' ? 'empty' : typeof v === 'number' ? `${num(v)} ${s.unit}`.trim() : String(v ?? '');
async function settings(box) {
  const [side, body] = frame(box, 'settings'), ready = wait(body); let k; try { k = await known(); } catch (e) { ready(); return fault(body, e, () => { box.replaceChildren(); settings(box); }); } ready(); if (!body.isConnected) return;
  const find = el('input', 'find'), list = el('div'), presets = el('div', 'presets'), groups = [...new Set(k.rules.map(s => s.group))].sort((a, b) => (a === 'Other') - (b === 'Other')), rows = new Map(), of = key => k.rules.find(s => s.key === key), changed = s => s.default !== undefined && s.key !== 'workspace' && !same(k.v[s.key], s.default), later = new Set(), deep = k.rules.filter(s => s.advanced).length; let only = '', all = deep && S.advanced;
  find.type = 'search'; find.placeholder = 'Find a setting'; find.setAttribute('aria-label', 'Find a setting');
  async function change(patch) {
    const before = {...k.v}, bad = {}, send = Object.fromEntries(Object.entries(patch).map(([key, v]) => [key, same(v, of(key)?.default) ? null : v])); for (const [key, v] of Object.entries(patch)) k.v[key] = v === null ? of(key).default : v;
    try { const r = await api.call('/settings', send); for (const key of r.restart || []) later.add(key); for (const [key, why] of Object.entries(r.refused || {})) { bad[key] = `I could not take that: ${why}.`; k.v[key] = before[key]; } }
    catch (e) { k.v = {...k.v, ...Object.fromEntries(Object.keys(patch).map(key => [key, before[key]]))}; for (const key of Object.keys(patch)) bad[key] = e.status ? `I could not take that: ${e.message}.` : 'I cannot reach my program, so this was not changed.'; }
    Object.assign(S.settings, k.v); for (const key of Object.keys(patch)) redo(key, bad[key]); ahead();
  }
  function redo(key, bad) { const old = rows.get(key); if (!old) return; const had = old.contains(document.activeElement) && document.activeElement, fresh = row(of(key), bad, old.querySelector('.more')); old.replaceWith(fresh); rows.set(key, fresh); if (had) (fresh.querySelector(had.type === 'radio' ? ':checked' : had.type === 'range' ? '[type=range]' : had.classList.contains('help') ? '.help' : '.ctl :is(input,select)') || fresh.querySelector('.help')).focus(); }
  function row(s, bad, open) {
    const r = el('div', 'row'), [c, id] = control(s, k.v[s.key], v => change({[s.key]: v})), t = el('label', '', s.title), h = button('?', () => { const m = r.querySelector('.more'); if (m) m.remove(); else r.append(more(s)); h.setAttribute('aria-expanded', !m); }, 'help'); t.htmlFor = id; r.dataset.key = s.key; r.append(t, c, h); h.setAttribute('aria-label', 'Explain: ' + s.title); h.setAttribute('aria-expanded', !!open);
    if (s.about) r.append(el('p', 'about', s.about)); if (changed(s)) { const w = el('p', 'was', `You changed this. It was: ${readable(s, s.default)}.${later.has(s.key) || !s.live ? ' It counts when the model is loaded again.' : ''}`); w.append(button('Put it back', () => change({[s.key]: s.default}), '')); r.append(w); }
    if (bad) { const f = el('p', 'fault', bad); f.setAttribute('role', 'alert'); r.append(f); } if (open) r.append(more(s)); return r;
  }
  function more(s) {
    const m = el('div', 'more'), d = Array.isArray(s.doc) ? s.doc.join('\n\n') : String(s.doc || ''), link = /^(https?:\S+|\S+\.md(#\S*)?|#\S+)$/.test(d), l = el('dl'), add = (a, b) => { if (b) l.append(el('dt', '', a), inline(el('dd'), String(b))); }; const long = el('div'); m.append(long); if (d && !link) grow(long, d); else if (/\.md(#|$)/.test(d) && !/^https?:/.test(d)) chapter(d).then(t => t && grow(long, t));
    add('Better', s.better); add('The price', s.worse); if (s.min !== undefined && s.max !== undefined && s.type !== 'bool') add('From, to', `${num(s.min)} to ${num(s.max)} ${s.unit}`); if (s.key !== 'workspace') add('Usual', readable(s, s.default)); add('Counts', s.live ? 'at once' : 'when the model is loaded again'); add('Where', s.where); add('Source', s.source); add('Name', '`' + s.key + '`'); if (/^https?:/.test(d)) add('Read more', d); m.append(l); return m;
  }
  const mine = button('', () => pick('*'), ''); mine.dataset.g = '*';
  // a preset touches only what presets are about, never the folder or who may do what
  const touched = [...new Set(k.presets.flatMap(p => Object.keys(p.values || {})))].filter(key => of(key));
  function ahead() {
    presets.replaceChildren(...k.presets.map(p => { const want = Object.fromEntries(touched.map(key => [key, p.values?.[key] ?? of(key).default])), b = button('', () => change(want), ''); b.append(el('b', '', p.title || p.name), el('span', '', p.about || p.help || '')); b.setAttribute('aria-pressed', touched.every(key => same(k.v[key], want[key]))); return b; }));
    const n = k.rules.filter(changed).length; mine.hidden = !n; mine.textContent = `Changed by you (${n})`;
  }
  function put() {
    const w = find.value.trim().toLowerCase().split(/\s+/).filter(Boolean); list.replaceChildren(); rows.clear(); let n = 0; presets.hidden = !!w.length || !!only || !k.presets.length;
    for (const g of groups) { const hit = k.rules.filter(s => s.group === g && (all || !s.advanced || w.length || only === '*') && (w.length ? w.every(x => [s.title, s.about, s.key, s.group, s.better, s.worse, ...(s.choices || []).map(c => c.label)].join(' ').toLowerCase().includes(x)) : !only || only === g || (only === '*' && changed(s)))); if (!hit.length) continue; n += hit.length; list.append(el('h2', '', g)); for (const s of hit) { const r = row(s); rows.set(s.key, r); list.append(r); } }
    if (deep && !w.length && only !== '*' && only !== 'This window') { const r = el('div', 'row deep'); r.append(el('p', 'name', 'Show the advanced settings too'), control({key: 'all', type: 'bool', title: 'Show the advanced settings too'}, !!all, v => { all = S.advanced = v; const at = body.scrollTop; put(); body.scrollTop = at; })[0], el('p', 'about', `There are ${deep} more. The usual values are good for this Mac. The search finds them always.`)); list.prepend(r); }
    if (!w.length && (!only || only === 'This window')) list.append(...here()); if (!n && w.length) list.append(el('p', 'empty', `No setting has to do with “${find.value.trim()}”.`));
  }
  const pick = g => { only = only === g ? '' : g; find.value = ''; for (const b of side.querySelectorAll('[data-g]')) b.dataset.g === only ? b.setAttribute('aria-current', 'true') : b.removeAttribute('aria-current'); put(); body.scrollTop = 0; };
  for (const g of [...groups, 'This window']) { const b = button(g, () => pick(g), ''); b.dataset.g = g; side.append(b); } side.append(mine); find.oninput = () => { only = ''; put(); }; body.append(find, presets, list); ahead(); put(); find.focus({preventScroll: true});
  live = {settings: () => { if (body.isConnected) for (const s of k.rules) if (s.key in S.settings && !same(S.settings[s.key], k.v[s.key])) { k.v[s.key] = S.settings[s.key]; redo(s.key); ahead(); } }, workspace: () => live.settings(), voices: e => { S.voices = e.list; put(); }, native: () => { if (body.isConnected && !list.contains(document.activeElement)) put(); }};
  if (api.app() && !S.voices) api.native({do: 'voices'});
}
// what belongs to this window and to the voice of the Mac app
function here() {
  const out = [el('h2', '', 'This window')], V = S.voice, m = V.models || {}, line = (title, about, c) => { const r = el('div', 'row'); r.append(el('p', 'name', title), c, el('p', 'about', about)); out.push(r); };
  line('Draw the fibre plainly', 'Still lines, drawn without the graphics chip. The model has all of the chip then.', control({key: 'plain', type: 'bool', title: 'Draw the fibre plainly'}, S.plain, on => api.setPlain(on))[0]); if (!api.app()) return out;
  if (S.voices?.length) { const x = el('div', 'ctl'), s = el('select'); s.setAttribute('aria-label', 'My voice'); for (const v of S.voices) { const o = el('option', '', v.name + (v.best ? ', the best one' : '')); o.value = v.id; o.selected = v.id === V.voice; s.append(o); } s.onchange = () => api.native({do: 'setVoice', id: s.value, sample: 'This is how I sound.'}); x.append(s); line('My voice', 'You hear it when you choose it.', x); }
  if (V.canChangeRate) line('How quickly I speak', '', control({key: 'rate', type: 'real', title: 'How quickly I speak', min: .5, max: 2, step: .1, unit: ''}, V.rate || 1, rate => api.native({do: 'setVoice', rate, sample: 'I speak this quickly.'}))[0]);
  const get = el('div', 'ctl'); if (m.speechIn === 'missing' || m.speechOut === 'missing') get.append(button('Get them, 580 MB', () => api.native({do: 'getModels'}), 'go')); else get.append(el('span', 'unit', m.speechIn === 'loading' || m.speechOut === 'loading' ? (m.progress >= 1 ? 'The Mac prepares them. That takes some minutes.' : `${Math.round((m.progress || 0) * 100)} of 100 parts are here`) : 'They are here')); line('My own models for hearing and speaking', 'Until they are here, I use those of the Mac.', get);
  line('Listen all the time', 'You just talk, without a key. A pause ends your turn.', control({key: 'handsfree', type: 'bool', title: 'Listen all the time'}, !!V.handsFree, on => api.native({do: 'handsFree', on}))[0]); return out;
}

// ---- models
const gb = b => b >= 1e9 ? `${(b / 1e9).toFixed(1)} GB` : `${Math.round((b || 0) / 1e6)} MB`, KNOWN = [{address: 'qwen4', role: 'big', bytes: 21796426016, title: 'Qwen 4', why: 'The large one. It knows most and does long and hard work.'}, {address: 'dory', role: 'small', bytes: 2184753088, title: 'Dory 2.0', why: 'The small one, by NVIDIA. Quick answers and small tasks, in English.'}], ROLE = {big: 'The large model', small: 'The small model'};
const AGENT = 'Add a language model to Jarvis on this Mac.\n1. Run `jarvis models list` to see what is there, and `df -h ~` to see the free disk.\n2. Run `jarvis models add <repo:file | https address | file> --as big` (or `--as small`). It checks the file and says why when it cannot be used. Fine-tuned Qwen4-35B-A3B files run in our own engine, everything else in llama.cpp.\n3. Run `jarvis models check` and report what it says. Do not work around a failed checksum.\n4. Ask the owner before anything larger than 1 GB is downloaded, and before a model is removed.';
async function models(box) {
  const [, body] = frame(box, 'models'), ready = wait(body); let r; const again = async () => { try { r = await api.call('/models'); if (body.isConnected) show(); } catch (e) { ready(); fault(body, e, again); } };
  const act = (what, more, line) => api.call('/models', {do: what, ...more}).then(() => again().then(() => true), e => wrong(line, e)), parts = m => Math.round(m.progress || 0);
  const how = m => m.progress >= 100 ? 'All of it is here. I check that it is whole.' : `${m.bytes ? `${gb((m.progress || 0) / 100 * m.bytes)} of ${gb(m.bytes)}` : `${parts(m)} of 100 parts`} are here. After a break it goes on where it was.`, NOW = {asleep: 'Asleep, it wakes up when it is needed.', loading: 'It is being loaded into memory.', missing: ''};
  function show() {
    ready(); const at = body.scrollTop, all = r.models || [], typed = body.querySelector('[name=from]')?.value || ''; body.replaceChildren(el('h2', '', all.length ? 'On this Mac' : 'No model is here yet')); if (!all.length) body.append(el('p', '', 'I need one to think with. Everything stays on this Mac.'));
    for (const m of all) {
      const d = el('div', 'model'), w = el('div'), does = el('div', 'does'), title = m.title || m.name, p = el('p'); d.dataset.name = m.name; w.append(el('b', '', title)); if (ROLE[m.role]) p.append(el('span', 'role', ROLE[m.role] + '. ')); p.append([m.bytes ? `${gb(m.bytes)}${m.source || m.file ? ', from ' + (m.source || m.file) : ''}.` : '', NOW[m.state] || ''].join(' ').trim()); w.append(p); if (m.note) w.append(el('p', m.state === 'missing' ? 'fault' : '', m.note)); d.append(w, does);
      if (m.state === 'downloading') { const way = el('div', 'way'), i = el('i'); i.style.width = parts(m) + '%'; way.append(i); way.setAttribute('role', 'progressbar'); way.setAttribute('aria-label', 'Download of ' + title); way.setAttribute('aria-valuenow', parts(m)); d.append(way); w.append(el('p', 'how', how(m))); does.append(button('Stop it', () => act('stop', {name: m.name}, d))); }
      else { if (m.role && m.state === 'asleep') does.append(button('Wake it', () => act('load', {role: m.role}, d))); if (m.state === 'ready') does.append(button('Let it sleep', () => act('load', {role: 'none'}, d))); for (const role of ['big', 'small']) if (m.role !== role && m.state !== 'missing' && !(role === 'big' && m.family === 'dory2')) does.append(button(role === 'big' ? 'Use as the large one' : 'Use as the small one', () => act('use', {name: m.name, role}, d))); if (!m.role || m.state === 'missing') does.append(remove(`Really remove ${gb(m.bytes)}?`, () => act('remove', {name: m.name}, d))); } body.append(d);
    }
    const good = (r.known || KNOWN).filter(k => !all.some(m => m.name === k.address || m.title === k.title || (m.source && m.source === k.address))); if (good.length) body.append(el('h2', '', 'Good ones for this Mac'));
    for (const k of good) { const d = el('div', 'model'), w = el('div'), does = el('div', 'does'); w.append(el('b', '', k.title), el('p', '', `${(k.why || '').replace(/\.$/, '')}. ${gb(k.bytes)}.`)); does.append(button('Get it', () => act('add', {from: k.address, role: k.role || (k.bytes < 6e9 ? 'small' : 'big')}, d), 'go')); d.append(w, does); body.append(d); }
    const f = el('form', 'own'), i = el('input'), role = control({key: 'as', type: 'choice', title: 'Use it as', choices: [{value: 'big', label: 'As the large one'}, {value: 'small', label: 'As the small one'}]}, 'big', v => { f.dataset.role = v; })[0]; i.type = 'text'; i.name = 'from'; i.value = typed; i.placeholder = 'owner/name:file.gguf'; i.spellcheck = false; i.setAttribute('aria-label', 'Address, link or file'); f.append(i); if (api.app()) f.append(button('Choose a file', () => api.native({do: 'chooseFile', for: 'model'}))); f.append(role, el('button', 'go', 'Add it'));
    f.onsubmit = e => { e.preventDefault(); const from = i.value.trim(); if (!from) return i.focus(); act('add', {from, role: f.dataset.role || 'big'}, f).then(ok => { const x = body.querySelector('[name=from]'); if (ok && x) x.value = ''; }); }; body.append(el('h2', '', 'Another one'), el('p', '', 'An address at Hugging Face, a link that ends in .gguf, or a file on this Mac. Fine-tuned versions of Qwen 4 work too.'), f);
    const t = el('textarea'), cp = button('Copy it', () => navigator.clipboard?.writeText(t.value).then(() => { cp.textContent = 'Copied'; setTimeout(() => { cp.textContent = 'Copy it'; }, 1600); }, () => t.select()), 'go'); t.readOnly = true; t.value = r.prompt || AGENT; t.setAttribute('aria-label', 'Text for a coding agent'); cp.style.marginTop = t.style.marginTop = '12px'; body.append(el('h2', '', 'Let another agent do it'), el('p', '', 'Give this text to Claude, or to any other agent that can use this Mac.'), t, cp);
    body.scrollTop = at; if (S.part === 'own') { S.part = ''; i.scrollIntoView({block: 'center'}); setTimeout(() => i.focus(), 90); }
  }
  live = {models: e => { if (!body.isConnected || !r) return; const m = (r.models || []).find(x => x.name === e.name), was = m?.state; if (!m) return again(); Object.assign(m, e); if (was !== m.state) return again(); const d = body.querySelector(`.model[data-name="${CSS.escape(m.name)}"]`), way = d?.querySelector('.way'); if (way) { way.firstChild.style.width = parts(m) + '%'; way.setAttribute('aria-valuenow', parts(m)); d.querySelector('.how').textContent = how(m); } }, file: e => { const i = body.querySelector('[name=from]'); if (i) { i.value = e.file; i.focus(); } }};
  await again();
}

// ---- plugins
const KIND = {skill: 'Instructions that I read', mcp: 'An MCP server', opencode: 'A plugin of OpenCode', program: 'A program'};
async function plugins(box) {
  const [, body] = frame(box, 'plugins'), ready = wait(body); let r; const again = async () => { try { r = await api.call('/plugins'); if (body.isConnected) show(); } catch (e) { ready(); fault(body, e, again); } }, // the core answers 200 here also when it could not do it, and says why
    act = (what, more, line) => api.call('/plugins', {do: what, ...more}).then(async x => { if (x?.ok !== false) return again(); const e = {status: 400, message: (x.why || 'it gave no reason').replace(/\.$/, '')}; if (what === 'add') return wrong(line, e); await again(); const d = [...body.querySelectorAll('.model')].find(d => d.dataset.name === more.name); if (d) wrong(d, e); }, e => wrong(line, e));
  function show() {
    ready(); const all = r.plugins || []; body.replaceChildren(el('h2', '', all.length ? 'What I can use' : 'Nothing is connected yet'), el('p', '', 'A plugin starts when I first need it and stops when I have not used it for a while.'));
    for (const p of all) { const d = el('div', 'model'), w = el('div'), does = el('div', 'does'), title = p.title && p.title.length < 60 ? p.title : p.name, about = p.about || (title === p.title ? '' : p.title), bad = /fail|error|broken|missing/i.test(p.state || ''); d.dataset.name = p.name; w.append(el('b', '', title)); if (about) w.append(el('p', 'brief', about)); w.append(el('p', '', `${KIND[p.kind] || 'A plugin'}${p.from ? ', from ' + p.from : ''}. ${{running: 'It runs now.', starting: 'It is starting.', adding: 'It is being fetched.'}[p.state] || ''}`)); if (p.why) w.append(el('p', bad ? 'fault' : '', p.why)); if (bad) does.append(button('Try again', () => act('reload', {name: p.name}, d)));
      does.append(control({key: 'plugin-' + p.name, type: 'choice', title, choices: [{value: true, label: 'On'}, {value: false, label: 'Off'}]}, !!p.on, on => act(on ? 'on' : 'off', {name: p.name}, d))[0], remove('Really remove it?', () => act('remove', {name: p.name}, d))); d.append(w, does); body.append(d); }
    const f = el('form', 'own'), i = el('input'); i.type = 'text'; i.placeholder = '~/plugins/calendar'; i.setAttribute('aria-label', 'Folder, address or command'); i.spellcheck = false; f.append(i, el('button', 'go', 'Add it')); f.onsubmit = e => { e.preventDefault(); if (i.value.trim()) act('add', {from: i.value.trim()}, f); }; body.append(el('h2', '', 'Add one'), el('p', '', 'A folder on this Mac, an address, or the command of an MCP server.'), f);
  }
  live = {plugins: () => body.isConnected && again()}; await again();
}

// ---- earlier: everything that was finished or said. The line at the bottom searches it.
const when = at => { if (!at) return ''; const d = new Date(at * 1000), n = new Date(), days = Math.round((new Date(n.toDateString()) - new Date(d.toDateString())) / 864e5); return days <= 0 ? d.toLocaleTimeString('en-GB', {hour: '2-digit', minute: '2-digit'}) : days === 1 ? 'Yesterday' : days < 7 ? d.toLocaleDateString('en-GB', {weekday: 'long'}) : d.toLocaleDateString('en-GB', {day: 'numeric', month: 'short', year: n.getFullYear() === d.getFullYear() ? undefined : 'numeric'}); };
function earlier(box) {
  const side = el('nav', 'side'), body = el('div', 'body'); side.setAttribute('aria-label', 'Show'); box.append(side, body); let kind = '', shown = 0, hits = []; const asked = () => api.type.value.trim().toLowerCase().split(/\s+/).filter(Boolean);
  const mark = (t, w) => { const e = el('b'), low = t.toLowerCase(); let at = 0; while (w.length && at < t.length) { let best = -1, len = 0; for (const x of w) { const i = low.indexOf(x, at); if (i >= 0 && (best < 0 || i < best)) { best = i; len = x.length; } } if (best < 0) break; e.append(t.slice(at, best), el('mark', '', t.slice(best, best + len))); at = best + len; } e.append(t.slice(at)); return e; };
  const more = () => { const w = asked(); for (const c of hits.slice(shown, shown + 60)) { const d = el('article', 'entry'), b = button('', () => api.show(c), ''), bad = c.kind === 'bad', x = (c.said || c.text || '').replace(/[#*`|]/g, '').slice(0, 260); b.append(el('time', '', when(c.at)), mark(clip(c.title, 140), w)); if (bad || x) b.append(el('span', 'kind' + (bad ? ' bad' : ''), bad ? 'Went wrong' : ''), el('p', '', x)); d.append(b); body.append(d); } shown += 60; };
  const put = () => { const w = asked(); hits = [...S.log].reverse().filter(c => (!kind || (kind === 'good' ? !['bad', 'said'].includes(c.kind) : c.kind === kind)) && w.every(x => (c.title + ' ' + (c.text || '') + ' ' + (c.said || '') + ' ' + (c.you || '')).toLowerCase().includes(x))); shown = 0; body.replaceChildren(); body.scrollTop = 0; if (hits.length) more(); else body.append(el('p', 'empty', w.length ? `I find nothing with “${api.type.value.trim()}”.` : 'Nothing yet. What I finish and what we say will be here.')); };
  body.onscroll = () => { if (shown < hits.length && body.scrollTop + body.clientHeight > body.scrollHeight - 500) more(); };
  for (const [k, t] of [['', 'Everything'], ['good', 'Finished work'], ['bad', 'Went wrong'], ['said', 'What we said']]) { const b = button(t, () => { kind = k; for (const x of side.children) x === b ? x.setAttribute('aria-current', 'true') : x.removeAttribute('aria-current'); put(); }, 'top'); if (!k) b.setAttribute('aria-current', 'true'); side.append(b); } Pages.find = put; put();
}
const wrap = f => (box, a) => { api = a; S = a.S; live = {}; return f(box); };
window.Pages = {settings: wrap(settings), models: wrap(models), plugins: wrap(plugins), earlier: wrap(earlier), changed: (what, e) => live[what]?.(e)};
})();
