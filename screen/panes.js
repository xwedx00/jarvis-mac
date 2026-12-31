// Windows that open while somebody works: a command, a change to a file, a helper's words. At most four are open,
// the newest on top; older ones go to the shelf and come back with a click. All text is set as text, never as HTML.
const el = (t, c, x) => { const e = document.createElement(t); if (c) e.className = c; if (x !== undefined) e.textContent = x; return e; };
const VERB = {read: 'Reading', write: 'Writing', edit: 'Changing', run: 'Running', agent: 'Starting', remember: 'Noting'};
export class Panes {
  constructor(box, shelf, name, changed) { Object.assign(this, {box, shelf, name, changed, all: new Map(), only: null}); }
  any() { return this.box.children.length > 0 || this.shelf.children.length > 0; }
  get(key, id, title) {
    let p = this.all.get(key);
    if (!p) {
      const e = el('article', 'pane'), h = el('header'), b = el('b', '', title), s = el('span', '', this.name(id)), r = el('span', 'r'), x = el('button', '', 'Close'); x.type = 'button';
      h.append(b, s, r, x); const body = el('div', 'in'); body.tabIndex = 0; e.append(h, body);
      p = {key, id, e, b, r, body, at: 0, open: true}; x.onclick = () => { p.open = false; p.pinned = false; this.lay(); }; this.all.set(key, p);
    }
    p.at = performance.now(); return p;
  }
  show(p) { p.open = true; this.lay(); }
  lay() {
    const list = [...this.all.values()].filter(p => !this.only || p.id === this.only).sort((a, b) => b.at - a.at), room = innerHeight > 820 ? 4 : 3;
    const up = list.filter(p => p.open).slice(0, room), want = new Set(up);
    for (const c of [...this.box.children]) if (!up.some(p => p.e === c)) c.remove();
    for (const p of up) if (!p.e.isConnected) this.box.prepend(p.e);
    this.shelf.replaceChildren(...list.filter(p => !want.has(p)).slice(0, 14).map(p => { const b = el('button', p.bad ? 'bad' : '', p.b.textContent); b.type = 'button'; b.onclick = () => { p.at = performance.now(); this.show(p); }; return b; }));
    if (this.all.size > 60) for (const p of [...this.all.values()].sort((a, b) => a.at - b.at).slice(0, 20)) if (!want.has(p)) this.all.delete(p.key);
    this.changed();
  }
  focus(id) { this.only = id; this.lay(); }
  heat(ids) { for (const p of this.all.values()) p.e.classList.toggle('hot', ids.includes(p.id) && !p.over); }
  stick(p) { const b = p.body; if (b.scrollHeight - b.scrollTop - b.clientHeight < 90) requestAnimationFrame(() => b.scrollTop = b.scrollHeight); }
  start(e) {
    if (e.name === 'agent' || e.name === 'read' || e.name === 'remember') return;
    const a = e.args || {}, file = (a.path || '').split('/').slice(-2).join('/'), p = this.get(e.id + e.call, e.id, `${VERB[e.name] || e.name} ${a.command ? a.command.split('\n')[0].slice(0, 60) : file}`);
    if (a.command) p.body.append(el('div', 'cmd', a.command)); this.show(p);
  }
  out(e) {
    const p = this.all.get(e.id + e.call); if (!p) return; let o = p.body.lastElementChild; if (!o || o.className !== 'out') { o = el('div', 'out'); p.body.append(o); }
    o.append(e.out); if (o.childNodes.length > 400) for (let i = 0; i < 200; i++) o.firstChild.remove(); this.stick(p);
  }
  end(e) {
    const p = this.all.get(e.id + e.call); if (!p) return; p.over = true; p.bad = e.ok === false; p.e.classList.remove('hot');
    p.r.textContent = e.ms >= 1000 ? (e.ms / 1000).toFixed(1) + ' s' : e.ms + ' ms'; if (e.note || !e.ok) p.body.append(el('div', 'end' + (e.ok ? '' : ' bad'), e.note || 'Failed')); this.stick(p);
    if (e.ok) setTimeout(() => { if (!p.pinned && p.open && performance.now() - p.at > 14000) { p.open = false; this.lay(); } }, 15000);
  }
  diff(e) {
    const p = this.get(e.id + e.call, e.id, ''); p.b.textContent = e.path.split('/').slice(-2).join('/'); p.r.textContent = `+${e.add} −${e.del}`; p.body.replaceChildren(...e.lines.map(([k, t]) => el('div', k === '+' ? 'new' : k === '-' ? 'old' : 'ctx', t))); this.show(p);
    p.body.querySelector('.new,.old')?.scrollIntoView({block: 'center'});
  }
  prose(id, text, whole) {
    const p = this.get('words' + id, id, id === 'main' ? 'Answer' : 'Thoughts'); p.raw = whole ? text : (p.raw || '') + text; p.body.classList.add('prose'); clearTimeout(p.wait);
    p.wait = setTimeout(() => { p.body.replaceChildren(...md(p.raw)); this.stick(p); }, 80); if (!p.e.isConnected) this.show(p);
  }
  say(text, why, bad) { const p = this.get('note' + text, '', text); p.bad = bad; p.body.replaceChildren(el('div', bad ? 'end bad' : 'out', why || text)); p.e.querySelector('header span').textContent = ''; this.show(p); setTimeout(() => { p.open = false; this.lay(); }, bad ? 30000 : 9000); }
}
function inline(e, t) { for (const part of t.split(/(`[^`]+`|\*\*[^*]+\*\*)/)) if (part) e.append(part[0] === '`' ? el('code', '', part.slice(1, -1)) : part.startsWith('**') ? el('strong', '', part.slice(2, -2)) : part); return e; }
export function md(t) {
  const out = []; let code = null;
  for (const l of t.split('\n')) {
    if (l.startsWith('```')) { if (code) { out.push(el('pre', '', code.join('\n'))); code = null; } else code = []; continue; }
    if (code) { code.push(l); continue; } if (!l.trim()) continue;
    const h = l.match(/^#+ (.*)/), li = l.match(/^\s*(?:[-*]|\d+\.) (.*)/); out.push(inline(el(h ? 'h4' : 'p'), h ? h[1] : li ? '•  ' + li[1] : l));
  }
  if (code) out.push(el('pre', '', code.join('\n'))); return out;
}
