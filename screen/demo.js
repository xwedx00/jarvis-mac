// A recorded hour in two minutes, for looking at the screen without a model: open /?demo or index.html?demo
// ?demo=N jumps to second N and stands still there (for pictures).
const T = 8192, MEM = (engine, tools, available, level = 'green', swap = 0) => ({type: 'memory', total: T, available, swap, pressure: level === 'red' ? 4 : level === 'yellow' ? 2 : 1, level, engine, tools});
const A = (id, name, state, why = '', task = '') => ({type: 'agent', id, parent: id === 'main' ? null : 'main', name, state, why, task, turns: 1, tokens: 900});
const E = (state, agent, why = '') => ({type: 'engine', state, agent, cache_mib: 3264, why});
const words = (at, id, t, gap = .055) => t.split(/(?<= )/).map((w, i) => [at + i * gap, {type: 'text', id, delta: w}]);
const L = [
  [0, {type: 'hello', version: '0.1', model: 'qwen4', workspace: '~/shop', settings: {mode: 'ask', voice: true, max_agents: 6}, agents: [{id: 'main', name: 'Jarvis', state: 'ready'}], engine: {state: 'ready', cache_mib: 3264}, memory: MEM(5010, 40, 610), asks: []}],
  [2, {type: 'heard', text: 'The checkout', final: false}], [2.6, {type: 'heard', text: 'The checkout loses the cart after login. Find out why,', final: false}], [3.4, {type: 'heard', text: 'The checkout loses the cart after login. Find out why, fix it and test it in a browser.', final: true}],
  [3.6, A('main', 'Jarvis', 'thinking')], [3.6, E('reading', 'main')], [4.6, E('writing', 'main')], [4.6, A('main', 'Jarvis', 'writing')],
  ...words(4.7, 'main', 'I will send three helpers. One reads the login, one the cart, one writes the browser test. I wait here until they report.'),
  [6.6, {type: 'turn', id: 'main', read: 210, reused: 3900, wrote: 96, read_ms: 900, write_ms: 3500}],
  [7, A('a1', 'Login', 'ready', '', 'Find where the session changes at login')], [7.2, A('a2', 'Cart', 'ready', '', 'Find where the cart is stored')], [7.4, A('a3', 'Browser test', 'ready', '', 'Write a test that logs in with a full cart')],
  [7.6, A('main', 'Jarvis', 'frozen', 'until three helpers report')], [8, A('a1', 'Login', 'thinking')], [8, E('reading', 'a1')],
  [9, A('a1', 'Login', 'tool', 'rg session')], [9, {type: 'tool', id: 'a1', call: 'c1', name: 'run', args: {command: "rg -n 'session\\(\\)->(regenerate|invalidate|flush)' app routes"}, phase: 'start'}],
  [9.3, {type: 'tool', id: 'a1', call: 'c1', phase: 'out', out: "app/Http/Controllers/LoginController.php:41:        $request->session()->invalidate();\napp/Http/Controllers/LogoutController.php:18:        $request->session()->invalidate();\n"}], [9.5, {type: 'tool', id: 'a1', call: 'c1', phase: 'end', ok: true, ms: 212, note: '2 places'}],
  [9.6, A('a2', 'Cart', 'thinking')], [9.6, E('writing', 'a2')], ...words(9.7, 'a2', 'The cart lives in the session under `cart.items`. Nothing copies it to the user before the session ends, so whoever logs in starts with an empty one.'),
  [11.4, {type: 'turn', id: 'a2', read: 640, reused: 1180, wrote: 74, read_ms: 4300, write_ms: 2700}], [11.5, A('a2', 'Cart', 'done')], [11.6, A('a1', 'Login', 'writing')], [11.6, E('writing', 'a1')],
  [13, A('a1', 'Login', 'waiting', 'change LoginController.php')], [13, E('ready', null)],
  [13, {type: 'ask', ask: 'q1', id: 'a1', title: 'Change app/Http/Controllers/LoginController.php?', detail: '- $request->session()->invalidate();\n+ $request->session()->regenerate();', always: 'changes in ~/shop'}],
  [16, {type: 'asked', ask: 'q1', yes: true}], [16.1, A('a1', 'Login', 'tool', 'LoginController.php')],
  [16.2, {type: 'diff', id: 'a1', call: 'c2', path: 'app/Http/Controllers/LoginController.php', add: 3, del: 1, lines: [[' ', '    public function store(LoginRequest $request): RedirectResponse'], [' ', '    {'], [' ', '        $request->authenticate();'], ['-', '        $request->session()->invalidate();'], ['+', '        // A new id is enough against session fixation.'], ['+', '        // invalidate() also threw the cart away.'], ['+', '        $request->session()->regenerate();'], [' ', ''], [' ', "        return redirect()->intended('/checkout');"], [' ', '    }']]}],
  [16.6, A('a3', 'Browser test', 'thinking')], [16.6, E('reading', 'a3')], [17.4, A('a3', 'Browser test', 'writing')], [17.4, E('writing', 'a3')],
  [18.6, {type: 'diff', id: 'a3', call: 'c3', path: 'tests/Browser/CartSurvivesLogin.spec.ts', add: 9, del: 0, lines: [['+', "import { test, expect } from '@playwright/test';"], ['+', ''], ['+', "test('the cart survives the login', async ({ page }) => {"], ['+', "  await page.goto('/product/1');"], ['+', "  await page.getByRole('button', { name: 'Add to cart' }).click();"], ['+', "  await page.goto('/login');"], ['+', "  await signIn(page);"], ['+', "  await expect(page.getByTestId('cart-count')).toHaveText('1');"], ['+', '});']]}],
  [19.4, A('a1', 'Login', 'done')], [19.6, A('a3', 'Browser test', 'tool', 'npx playwright test')], [19.6, {type: 'tool', id: 'a3', call: 'c4', name: 'run', args: {command: 'npx playwright test CartSurvivesLogin'}, phase: 'start'}],
  [20, {type: 'guard', level: 'red', action: 'The model steps aside', why: 'A browser test needs about 1.5 GB and 0.6 GB are free. Qwen 4 stores its conversations and leaves the memory. It comes back when the test is over.'}], [20.2, E('parked', null, 'A browser test needs the memory. Qwen 4 is on the SSD until it is over.')], [20.4, MEM(0, 1480, 3900, 'green')],
  [22, {type: 'tool', id: 'a3', call: 'c4', phase: 'out', out: 'Running 1 test using 1 worker\n'}], [25, {type: 'tool', id: 'a3', call: 'c4', phase: 'out', out: '  ✓  1 [chromium] › CartSurvivesLogin.spec.ts:3 › the cart survives the login (3.1s)\n\n  1 passed (4.8s)\n'}], [25.2, {type: 'tool', id: 'a3', call: 'c4', phase: 'end', ok: true, ms: 5600, note: 'exit code 0'}],
  [25.6, E('starting', null)], [25.6, MEM(1900, 30, 2300)], [28, MEM(5010, 40, 640)], [28, E('writing', 'a3')], [28, A('a3', 'Browser test', 'writing')], [29.4, A('a3', 'Browser test', 'done')], [29.6, A('main', 'Jarvis', 'writing')], [29.6, E('writing', 'main')],
  ...words(29.8, 'main', 'Done. The login threw the whole session away, and the cart with it. It now only gets a new id. I tested it in a browser: the cart is still there after the login.'),
  [32.4, {type: 'turn', id: 'main', read: 380, reused: 4210, wrote: 61, read_ms: 2500, write_ms: 2200}], [32.6, A('main', 'Jarvis', 'ready')], [32.6, E('ready', null)],
];
for (let i = 0; i < 70; i++) { L.push([2 + i * .025, {type: 'level', who: 'user', v: .25 + .3 * Math.abs(Math.sin(i * 1.3))}]); L.push([4.8 + i * .05, {type: 'level', who: 'jarvis', v: .2 + .35 * Math.abs(Math.sin(i * .9) * Math.sin(i * .31))}]); L.push([30 + i * .05, {type: 'level', who: 'jarvis', v: .2 + .35 * Math.abs(Math.sin(i * 1.1) * Math.sin(i * .27))}]); }
L.sort((a, b) => a[0] - b[0]);
export function play(feed, at) {
  const stop = at ? +at : 0; if (stop) { for (const [t, e] of L) if (t <= stop) feed(e); return; }
  const go = () => { for (const [t, e] of L) setTimeout(() => feed(e), t * 1000); setTimeout(go, 40000); }; go();
}
