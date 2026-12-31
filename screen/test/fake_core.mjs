// A stand-in for the core, for the tests of the screen: the same addresses and events, and what it is asked is kept in `seen`.
import { createServer } from 'node:http'; import { readFile } from 'node:fs/promises'; import { extname, join, normalize } from 'node:path';
const TYPES = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.json': 'application/json', '.md': 'text/plain; charset=utf-8' };
export function fakeCore(root, { token = 'secret', port = 0 } = {}) {
  const c = { token, seen: [], kept: [], seq: 100, open: new Set(), values: {}, on: null, refuse: {}, hello: { version: 'test', model: 'qwen4', workspace: '/tmp/ws', settings: {}, agents: [{ id: 'main', parent: '', name: 'Jarvis', task: '', state: 'done', why: '' }], engine: { state: 'ready' }, memory: {}, asks: [] } };
  // the question that is read out now, as the core tells it: an event, and a field of `hello` for a window that opens later
  c.put = ask => { c.hello.put = ask; c.tell('put', { ask }); };
  const line = e => `id: ${e.seq}\ndata: ${JSON.stringify(e)}\n\n`;
  c.tell = (type, o = {}) => { const e = { seq: ++c.seq, at: Date.now() / 1000, type, ...o }; c.kept.push(e); for (const r of c.open) r.write(line(e)); return e; };
  c.server = createServer(async (q, r) => {
    const u = new URL(q.url, 'http://x'), json = (o, s = 200) => { r.writeHead(s, { 'Content-Type': 'application/json' }); r.end(JSON.stringify(o)); }, known = (q.headers['x-jarvis-token'] || u.searchParams.get('t')) === c.token;
    const calls = ['/events', '/state', '/settings', '/models', '/plugins', '/say', '/stop', '/answer', '/freeze', '/thaw', '/agents/main', '/open'];
    if (calls.includes(u.pathname)) {
      if (!known) return json({ error: 'the token is missing or wrong' }, 401);
      if (q.method === 'POST') { let b = ''; for await (const x of q) b += x; const body = JSON.parse(b || '{}'); c.seen.push([u.pathname, body]); if (u.pathname === '/settings') { const refused = {}; for (const [k, v] of Object.entries(body)) if (c.refuse[k]) refused[k] = c.refuse[k]; else if (v === null) delete c.values[k]; else c.values[k] = v; return json({ ok: true, restart: [], refused }); } json(c.reply?.[u.pathname] ?? { ok: true }); return c.on?.(u.pathname, body); }
      if (u.pathname === '/events') { r.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store' }); c.open.add(r); q.on('close', () => c.open.delete(r)); const since = u.searchParams.get('since'); c.since = since; if (since) for (const e of c.kept) { if (e.seq > +since) r.write(line(e)); } else r.write(line({ seq: c.seq, at: 0, type: 'hello', ...c.hello })); return r.write(':\n\n'); }
      if (u.pathname === '/state') return json(c.hello); if (u.pathname === '/settings') return json({ settings: c.schema, values: c.values, presets: [] }); if (u.pathname === '/models') return json({ models: [], known: [], prompt: 'text' }); if (u.pathname === '/plugins') return json({ plugins: c.plugins || [] }); return json({ messages: [] });
    }
    if (c.docs?.[u.pathname]) { r.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8' }); return r.end(c.docs[u.pathname]); }
    try { const f = normalize(u.pathname === '/' ? '/index.html' : u.pathname), b = await readFile(join(root, f)); r.writeHead(200, { 'Content-Type': TYPES[extname(f)] || 'text/plain' }); r.end(b); } catch { json({ error: 'there is no such file' }, 404); }
  });
  c.start = () => new Promise(d => c.server.listen(c.port || port, '127.0.0.1', () => { c.port = c.server.address().port; c.url = `http://127.0.0.1:${c.port}/?t=${token}`; d(c); }));
  c.stop = () => new Promise(d => { c.server.close(() => d()); for (const r of c.open) r.destroy(); c.open.clear(); c.server.closeAllConnections?.(); });
  return c;
}
