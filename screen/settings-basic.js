// The settings as far as this screen knows them by itself. It is only used while the core does not send its own list
// (core/settings.schema.json), and has the same form: key, title, type, range, default, unit, group, live, better, worse, doc.
(() => {
const s = (key, group, title, type, def, about, more = {}) => ({key, group, title, type, default: def, help: about, live: true, ...more});
const CHOICE = (...c) => ({choices: c.map(([value, label]) => ({value, label}))}), R = (min, max, step, unit = '') => ({min, max, step, unit}), restart = {live: false};
window.basicSettings = {
  presets: [
    {title: 'Everyday', about: 'The usual values.', values: null},
    {title: 'Best answers', about: 'I think longer. Everything takes more time.', values: {'model.effort': 'high', 'small.loops': 4, 'small.enabled': true}},
    {title: 'Quick', about: 'Short thinking, more goes to the small model.', values: {'model.effort': 'none', 'small.loops': 1, 'small.enabled': true}},
    {title: 'Room for builds', about: 'I step back while something large runs.', values: {'guard.while_building': 'small', 'guard.target_mb': 1200, 'guard.workers': 4}},
  ],
  settings: [
    s('mode', 'You and me', 'Before I run or change something', 'choice', 'ask', 'Deleting outside the folder, sudo and git push always ask, whatever stands here.', {...CHOICE(['ask', 'I ask you'], ['auto', 'I go ahead']), better: 'Asking: nothing happens that you have not seen.', worse: 'Going ahead: faster, but a wrong command runs before you can stop it.'}),
    s('voice', 'You and me', 'I say my answers', 'bool', true, 'Code, tables and paths are only shown, never read out.'),
    s('workspace', 'You and me', 'The folder we work in', 'text', '', 'I may read everything in it without asking.', {pick: 'folder'}),
    s('resume', 'You and me', 'Go on by myself after a restart', 'bool', true, 'Work that was not finished continues where it was.'),
    s('conversation.new_after_tokens', 'You and me', 'Begin a new talk after', 'int', 12000, 'What matters stays in my memory. A shorter talk makes me quicker.', {...R(2000, 40000, 1000, 'tokens'), better: 'Higher: I have more of our talk in front of me.', worse: 'Higher: every answer needs more reading first.'}),
    s('conversation.new_after_hours', 'You and me', 'Begin a new talk after a break of', 'int', 6, 'After that much quiet I start with a clean page.', R(1, 48, 1, 'hours')),
    s('model.effort', 'Thinking', 'How long I think before I answer', 'choice', 'none', 'This is about the large model.', {...CHOICE(['none', 'Not at all'], ['low', 'Shortly'], ['medium', 'A while'], ['high', 'Long']), better: 'Longer: fewer mistakes in hard tasks.', worse: 'Longer: at a slow moment you may wait minutes for the first word.'}),
    s('engine.context', 'Thinking', 'What the large model keeps in view', 'int', 32768, 'Longer files and talks fit in, and memory is used for it.', {...R(2048, 131072, 1024, 'tokens'), ...restart}),
    s('small.enabled', 'The small model', 'Let the small model help', 'bool', true, 'It answers small things and takes over while a build needs the memory.'),
    s('small.loops', 'The small model', 'Loops for each word', 'int', 2, 'Dory runs the same layers several times. More loops give better answers and take longer.', {...R(1, 4, 1), better: 'From one to four loops a coding test by NVIDIA goes from 47 to 65 of 100.', worse: 'Each loop costs about the same time again.'}),
    s('small.loops_low', 'The small model', 'Loops on battery or when it is hot', 'int', 1, '', R(1, 4, 1)),
    s('small.reasoning', 'The small model', 'It thinks before it answers', 'bool', true, ''),
    s('small.context', 'The small model', 'What it keeps in view', 'int', 12288, '', {...R(2048, 65536, 1024, 'tokens'), ...restart}),
    s('small.temperature', 'The small model', 'Chance in its answers', 'real', 1, 'NVIDIA recommends 1.', {...R(0, 2, .05), advanced: true}),
    s('small.top_p', 'The small model', 'Only the likeliest words, up to', 'real', .95, 'NVIDIA recommends 0.95.', {...R(.05, 1, .05), advanced: true}),
    s('guard.while_building', 'Builds and memory', 'While something large is built, I', 'choice', 'slow', '', {...CHOICE(['slow', 'Get slower'], ['small', 'Use the small model'], ['stop', 'Wait'], ['never', 'Change nothing']), better: 'Wait: the build has the whole Mac and ends sooner.', worse: 'Wait: you get no answers until it is done.'}),
    s('guard.target_mb', 'Builds and memory', 'Memory I leave free for your programs', 'int', 600, '', {...R(300, 4096, 100, 'MB'), better: 'More: browsers and builds stay smooth.', worse: 'More: I answer more slowly.'}),
    s('guard.workers', 'Builds and memory', 'Workers of a build beside me', 'int', 4, '', R(1, 8, 1)),
    s('guard.build_priority', 'Builds and memory', 'Builds give way to me', 'bool', true, 'It matters when every core is busy.'),
    s('guard.server_idle_s', 'Builds and memory', 'Pause a dev server nobody uses after', 'int', 300, 'It wakes up with the next request.', R(10, 3600, 10, 'seconds')),
    s('guard.freeze_helpers', 'Builds and memory', 'Helpers may stand still when memory is short', 'bool', true, 'They go on by themselves.'),
    s('guard.pause_tools', 'Builds and memory', 'The largest program may be paused', 'bool', true, 'Only when nothing else helps.'),
    s('guard.disk_mb', 'Builds and memory', 'Start nothing large with less free disk than', 'int', 3000, '', R(500, 20000, 500, 'MB')),
    s('guard.on', 'Builds and memory', 'Watch over the memory of the Mac', 'bool', true, 'Without it the Mac can freeze.', {worse: 'Off: a large build beside the large model can make the whole Mac stand still.'}),
    s('max_agents', 'Helpers', 'Helpers at the same time', 'int', 6, 'They take turns with the model. More helpers do not make it quicker.', R(1, 32, 1)),
    s('scheduler.turns_in_a_row', 'Helpers', 'Turns of one before the next one gets the model', 'int', 6, 'Each change costs a second or more.', R(1, 40, 1)),
    s('scheduler.most_turns', 'Helpers', 'A helper has to stop after', 'int', 80, '', {...R(1, 400, 1, 'turns'), advanced: true}),
    s('commands.seconds', 'Commands', 'A command may run for', 'int', 120, 'Unless it asks for more.', R(1, 3600, 10, 'seconds')),
    s('commands.most_seconds', 'Commands', 'The most a command may ask for', 'int', 1800, '', R(60, 86400, 60, 'seconds')),
    s('engine.cache_mib', 'The engine of Qwen 4', 'Memory for its experts when the Mac is free', 'int', 3264, 'The model is larger than the memory. What does not fit here is read from the SSD.', {...R(260, 16384, 4, 'MB'), better: 'More: more words a second.', worse: 'More: less is left for your programs.'}),
    s('engine.batch', 'The engine of Qwen 4', 'Words it reads at once', 'int', 512, '', {...R(32, 4096, 32, 'tokens'), ...restart, advanced: true}),
    s('engine.io_threads', 'The engine of Qwen 4', 'Threads that read from the SSD', 'int', 12, '', {...R(1, 64, 1), ...restart, advanced: true}),
    s('engine.sessions', 'The engine of Qwen 4', 'Talks it keeps on the SSD', 'int', 6, 'A kept talk goes on without being read again.', {...R(0, 64, 1), ...restart, advanced: true}),
  ]};
})();
