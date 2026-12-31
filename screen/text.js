// The text of the model as elements. Nothing it writes is ever read as HTML.
(() => {
const el = (t, c, x) => { const e = document.createElement(t); if (c) e.className = c; if (x !== undefined) e.textContent = x; return e; };
function inline(box, s) {
  const re = /`([^`\n]+)`|\*\*([^*\n]+)\*\*|__([^_\n]+)__|(?<![\w*])\*([^*\n]+)\*(?!\w)|\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\)|(https?:\/\/[^\s<>)\]]+[^\s<>)\].,;:!?])/g; let at = 0;
  for (const m of s.matchAll(re)) { box.append(s.slice(at, m.index)); at = m.index + m[0].length; if (m[1]) box.append(el('code', '', m[1])); else if (m[2] || m[3]) box.append(el('strong', '', m[2] || m[3])); else if (m[4]) box.append(el('i', '', m[4])); else { const a = el('a', '', m[5] || m[7]); a.href = m[6] || m[7]; a.target = '_blank'; a.rel = 'noreferrer'; box.append(a); } }
  box.append(s.slice(at)); return box;
}
// whole parts of a text, split at empty lines, a block of code stays together
function parts(text) { const out = []; let now = [], code = false; for (const l of text.split('\n')) { if (/^\s*```/.test(l)) { if (!code && now.length) { out.push(now); now = []; } now.push(l); if (code) { out.push(now); now = []; } code = !code; continue; } if (!code && !l.trim()) { if (now.length) out.push(now); now = []; } else now.push(l); } if (now.length) out.push(now); return out.map(p => p.join('\n')); }
function block(s) {
  const l = s.split('\n'); let m;
  if (/^\s*```/.test(l[0])) { const p = el('pre', '', l.slice(1, /^\s*```\s*$/.test(l[l.length - 1]) && l.length > 1 ? -1 : undefined).join('\n')); p.tabIndex = 0; return p; }
  if ((m = /^(#{1,4})\s+(.*)/.exec(l[0]))) { const h = inline(el(l.length ? 'h3' : 'h3'), m[2]); if (l.length === 1) return h; const d = el('div'); d.append(h, block(l.slice(1).join('\n'))); return d; }
  if (l.length > 2 && /^\s*\|?[\s:|-]+\|[\s:|-]*$/.test(l[1]) && l[0].includes('|')) { const t = el('table'), cells = r => r.trim().replace(/^\||\|$/g, '').split('|'); l.forEach((r, i) => { if (i === 1) return; const tr = el('tr'); for (const c of cells(r)) tr.append(inline(el(i ? 'td' : 'th'), c.trim())); t.append(tr); }); return t; }
  const item = /^\s*(?:[-*•]|(\d+)[.)])\s+/; if (l.some(x => item.test(x))) { const d = el('div'); let list = null; const before = []; for (const x of l) { const k = item.exec(x); if (k) { if (before.length) d.append(inline(el('p'), before.splice(0).join(' '))); if (!list) { list = el(k[1] ? 'ol' : 'ul'); if (k[1]) list.start = +k[1]; d.append(list); } list.append(inline(el('li'), x.slice(k[0].length))); } else if (list) inline(list.lastChild, ' ' + x.trim()); else before.push(x); } if (before.length) d.append(inline(el('p'), before.join(' '))); return d; }
  return inline(el('p'), l.join('\n'));
}
// writes a growing text into a box; what is finished is not touched again
function grow(box, text) { const p = parts(text), was = box.parts || []; let i = 0; while (i < was.length && i < p.length && was[i] === p[i]) i++; while (box.childNodes.length > i) box.lastChild.remove(); for (let k = i; k < p.length; k++) box.append(block(p[k])); box.parts = p; }
const plain = t => t.replace(/```[\s\S]*?(```|$)/g, ' ').replace(/`([^`]*)`/g, '$1').replace(/\*\*|__/g, '').replace(/^#+\s*/gm, '').replace(/\[([^\]]+)\]\([^)]+\)/g, '$1').replace(/[ \t]+/g, ' ').trim();
const isLong = t => t.length > 300 || /```|^\s*([-*•]|\d+[.)])\s|^\s*\|.*\||^#/m.test(t);
const clip = (t, n) => { t = t.replace(/\s+/g, ' ').trim(); if (t.length <= n) return t.replace(/\.$/, ''); const c = t.slice(0, n); return c.slice(0, Math.max(c.lastIndexOf(' '), n * .6)).replace(/[,.;:]$/, '') + ' …'; };
window.words = {el, grow, plain, isLong, clip, inline};
})();
