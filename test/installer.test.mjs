import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync,
  statSync, symlinkSync, unlinkSync, writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';

const bin = fileURLToPath(new URL('../bin/adderall.mjs', import.meta.url));
const skill = readFileSync(new URL('../skills/adderall/SKILL.md', import.meta.url));
const ui = readFileSync(new URL('../skills/adderall/agents/openai.yaml', import.meta.url));

function fixture(t) {
  const base = mkdtempSync(join(tmpdir(), 'adderall test '));
  t.after(() => rmSync(base, { recursive: true, force: true }));
  const home = join(base, 'home');
  const cwd = join(base, 'repo');
  mkdirSync(home);
  mkdirSync(cwd);

  function run(expected, args, preload = []) {
    const result = spawnSync(process.execPath, [...preload, bin, ...args], {
      cwd, env: { ...process.env, HOME: home, USERPROFILE: home }, encoding: 'utf8',
    });
    const output = result.stdout + result.stderr;
    assert.equal(result.status, expected, output);
    return output;
  }

  const cli = (code, ...args) => run(code, args);
  const claude = join(home, '.claude', 'skills', 'adderall');
  const codex = join(home, '.agents', 'skills', 'adderall');
  return { home, cwd, cli, run, claude, codex };
}

test('preview and status leave a clean machine alone', t => {
  const { cli, home } = fixture(t);
  assert.match(cli(0, 'install', '--dry-run'), /Would install/);
  assert.match(cli(1, 'status'), /missing/);
  assert.deepEqual(readdirSync(home), []);
});

test('both clients receive the skill and only Codex gets UI metadata', t => {
  const { cli, claude, codex } = fixture(t);
  cli(0, 'install');
  cli(0, 'status');
  assert.deepEqual(readdirSync(claude), ['SKILL.md']);
  for (const dir of [claude, codex]) assert.deepEqual(readFileSync(join(dir, 'SKILL.md')), skill);
  assert.deepEqual(readFileSync(join(codex, 'agents', 'openai.yaml')), ui);
});

test('install and uninstall are idempotent', t => {
  const { cli, claude, codex } = fixture(t);
  cli(0, 'install');
  const path = join(claude, 'SKILL.md');
  const before = statSync(path).mtimeMs;
  cli(0, 'install');
  assert.equal(statSync(path).mtimeMs, before);
  cli(0, 'uninstall', '--dry-run');
  cli(0, 'status');
  cli(0, 'uninstall');
  cli(0, 'uninstall');
  assert.ok(!existsSync(claude) && !existsSync(codex));
});

test('project scope selects one client', t => {
  const { cli, cwd, home } = fixture(t);
  cli(0, 'install', '--project', '--claude');
  cli(0, 'status', '--project', '--claude');
  assert.ok(existsSync(join(cwd, '.claude', 'skills', 'adderall', 'SKILL.md')));
  assert.ok(!existsSync(join(cwd, '.agents')));
  assert.deepEqual(readdirSync(home), []);
});

test('an edited copy blocks changes to either client', t => {
  const { cli, codex, claude } = fixture(t);
  cli(0, 'install', '--codex');
  const file = join(codex, 'SKILL.md');
  writeFileSync(file, 'my changes');
  cli(2, 'install');
  cli(2, 'uninstall');
  assert.match(cli(1, 'status'), /different/);
  assert.equal(readFileSync(file, 'utf8'), 'my changes');
  assert.ok(!existsSync(claude));
});

test('uninstall preserves extra files', t => {
  const { cli, codex, claude } = fixture(t);
  cli(0, 'install');
  const file = join(codex, 'agents', 'custom.md');
  writeFileSync(file, 'mine');
  cli(2, 'uninstall');
  assert.ok(existsSync(join(claude, 'SKILL.md')));
  assert.equal(readFileSync(file, 'utf8'), 'mine');
});

test('refuses a symlinked parent', { skip: process.platform === 'win32' }, t => {
  const { cli, home, cwd, claude } = fixture(t);
  symlinkSync(cwd, join(home, '.agents'), 'dir');
  cli(2, 'install');
  assert.ok(!existsSync(claude));
  assert.deepEqual(readdirSync(cwd), []);
});

test('a link to identical content still blocks removal', { skip: process.platform === 'win32' }, t => {
  const { cli, codex, claude } = fixture(t);
  cli(0, 'install');
  const link = join(codex, 'SKILL.md');
  unlinkSync(link);
  symlinkSync(join(claude, 'SKILL.md'), link);
  cli(2, 'uninstall');
  assert.deepEqual(readFileSync(link), skill);
});

test('invalid options fail before any writes', t => {
  const { cli, home } = fixture(t);
  cli(2, 'install', '--force');
  cli(2, 'install', '--claude', '--codex');
  cli(2, 'publish');
  assert.deepEqual(readdirSync(home), []);
});

test('a partial write rolls back new files for both clients', t => {
  const { home, cwd, run } = fixture(t);
  const fault = join(cwd, 'fault.mjs');
  writeFileSync(fault, `
    import fs from 'node:fs';
    import { syncBuiltinESMExports } from 'node:module';
    const write = fs.writeFileSync;
    let count = 0;
    fs.writeFileSync = (fd, data, ...options) => {
      if (typeof fd === 'number' && ++count === 3) {
        write(fd, data.slice(0, 7));
        throw new Error('simulated short write');
      }
      return write(fd, data, ...options);
    };
    syncBuiltinESMExports();
  `);
  const output = run(2, ['install'], ['--import', pathToFileURL(fault).href]);
  assert.match(output, /simulated short write/);
  assert.deepEqual(readdirSync(home), []);
});
