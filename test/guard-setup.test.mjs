import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync,
  symlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import test from 'node:test';

const moduleUrl = new URL('../bin/guard.mjs', import.meta.url);
const driver = `import { configureGuard } from ${JSON.stringify(moduleUrl.href)};
  configureGuard(process.argv[1], process.argv.slice(2));`;
const read = path => JSON.parse(readFileSync(path));

function fixture(t) {
  const home = mkdtempSync(join(tmpdir(), "guard's home "));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const claude = join(home, '.claude', 'settings.json');
  const codex = join(home, 'custom codex', 'hooks.json');
  const binary = join(home, '.adderall', 'bin', 'adderall-guard');
  const marker = join(home, 'built');
  mkdirSync(dirname(claude));
  mkdirSync(dirname(codex));

  // No network or real compiler needed for installer tests.
  writeFileSync(join(home, 'cargo'), `#!/bin/sh
set -eu
test "$1 $2 $3 $4" = 'build --release --locked --target-dir'
test -f bin/guard.mjs
test ! -e "$HOME/built"
touch "$HOME/built"
mkdir "$5/release"
printf '#!/bin/sh\\necho "$1"\\n' > "$5/release/adderall-guard"
`, { mode: 0o700 });

  function run(expected, action, ...flags) {
    const result = spawnSync(process.execPath, ['--input-type=module', '-e', driver, '--',
      action, '--guard', ...flags], {
      cwd: home,
      env: { ...process.env, HOME: home, CODEX_HOME: dirname(codex), PATH: home + ':/usr/bin:/bin' },
      encoding: 'utf8',
    });
    assert.equal(result.status, expected, result.stdout + result.stderr);
    return result.stdout + result.stderr;
  }
  return { run, home, marker, claude, codex, binary };
}

const check = (name, fn) => test(name, { skip: process.platform === 'win32' }, fn);

check('guard preserves settings and registers exactly one handler per client event', t => {
  const { run, binary, claude, codex } = fixture(t);
  const prior = { theme: 'dark', hooks: { Stop: [{ hooks: [{ type: 'command', command: 'existing' }] }] } };
  writeFileSync(claude, JSON.stringify(prior));
  run(1, 'status');
  run(0, 'install');
  run(0, 'install');
  run(0, 'status');
  assert.equal(statSync(binary).mode & 0o777, 0o700);
  const events = ['PostToolUse', 'PreToolUse', 'SessionEnd', 'Stop', 'UserPromptSubmit'];
  for (const [client, path] of [['claude', claude], ['codex', codex]]) {
    const { hooks } = read(path);
    const expected = client === 'claude' ? [...events, 'PostToolUseFailure'].sort() : events;
    assert.deepEqual(Object.keys(hooks).sort(), expected);
    for (const [event, groups] of Object.entries(hooks)) {
      assert.equal(groups.length, event === 'Stop' && client === 'claude' ? 2 : 1);
      const group = groups.at(-1);
      assert.equal(group.matcher != null, event.includes('ToolUse'));
      assert.equal(group.hooks[0].timeout, 3);
    }
    const result = spawnSync('/bin/sh', ['-c', hooks.PreToolUse[0].hooks[0].command], { encoding: 'utf8' });
    assert.equal(result.stdout.trim(), client, result.stderr);
  }
  run(0, 'uninstall', '--claude');
  assert.deepEqual(read(claude), prior);
  run(0, 'status', '--codex');
  run(0, 'uninstall', '--codex');
  assert.deepEqual(read(codex), {});
  assert.equal(existsSync(binary), false);
  run(0, 'uninstall');
});

check('preview and project rejection never trigger a build', t => {
  const { run, claude, codex, marker } = fixture(t);
  run(0, 'install', '--dry-run');
  run(1, 'install', '--project');
  for (const path of [claude, codex, marker]) assert.equal(existsSync(path), false);
});

check('malformed config cannot partially install hooks', t => {
  const { run, marker, claude, codex } = fixture(t);
  writeFileSync(codex, '{"hooks":{"Stop":false}}');
  run(1, 'install');
  assert.equal(existsSync(marker), false);
  assert.equal(existsSync(claude), false);
  run(0, 'install', '--claude');
  assert.equal(read(codex).hooks.Stop, false);
});

check('failed builds leave both clients untouched', t => {
  const { run, marker, binary, claude, codex } = fixture(t);
  writeFileSync(marker, '');
  run(1, 'install');
  for (const path of [claude, codex, binary]) assert.equal(existsSync(path), false);
});

check('manual edits to hook groups prevent removal on both clients', t => {
  const { run, binary, claude, codex } = fixture(t);
  run(0, 'install');
  const settings = read(codex);
  settings.hooks.Stop[0].hooks[0].timeout = 4;
  writeFileSync(codex, JSON.stringify(settings));
  const original = readFileSync(claude);
  assert.match(run(1, 'uninstall'), /Conflicting Adderall hook/);
  assert.deepEqual(readFileSync(claude), original);
  assert.equal(existsSync(binary), true);
});

check('guard rejects symlinked configs and refuses to erase changed binaries', t => {
  const { run, claude, codex, binary } = fixture(t);
  symlinkSync(claude, codex);
  run(1, 'install');
  run(0, 'install', '--claude');
  writeFileSync(binary, 'changed');
  run(1, 'uninstall', '--claude');
  assert.equal(readFileSync(binary, 'utf8'), 'changed');
});
