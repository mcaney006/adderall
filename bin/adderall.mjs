#!/usr/bin/env node
import {
  closeSync, fstatSync, lstatSync, mkdirSync, openSync, readdirSync,
  readFileSync, rmdirSync, unlinkSync, writeFileSync,
} from 'node:fs';
import { createHash } from 'node:crypto';
import { configureGuard, replace } from './guard.mjs';
import { homedir } from 'node:os';
import { isAbsolute, join } from 'node:path';

const read = path => readFileSync(new URL(path, import.meta.url));
const options = ['--guard', '--project', '--claude', '--codex', '--dry-run'];

function directoryExists(path) {
  const stat = lstatSync(path, { throwIfNoEntry: false });
  if (!stat) return false;
  if (!stat.isDirectory()) throw new Error(`Refusing to follow a link or file at ${path}`);
  return true;
}

function status(dir, files) {
  if (!directoryExists(dir)) return 'missing';

  const names = readdirSync(dir);
  if (names.length !== Object.keys(files).length) return 'different';
  for (const [name, expected] of Object.entries(files)) {
    if (!names.includes(name)) return 'different';
    const path = join(dir, name);
    if (Buffer.isBuffer(expected)) {
      const stat = lstatSync(path);
      if (!stat.isFile() || stat.size !== expected.length || !readFileSync(path).equals(expected)) {
        return 'different';
      }
    } else if (status(path, expected) !== 'installed') {
      return 'different';
    }
  }
  return 'installed';
}

// Upgrade only byte-for-byte matches of the two original releases.
const previous = new Map([
  ['ad1d1b10e2462e6030291878475ec4026c54ebb5bdf4fbb4901658b5967c5495',
   '2dd84e23ac214257fa38806a661951c350373ee91412cb48bb5f162210aef4de'],
  ['3f42c35511d4aa38b65b6b1ed3dbdd9769b77718f90858329b15f90b37e61ec3',
   '5e837255bce8861d2ca41dd60afcf6792282a622d01ede2211516a01e759f955'],
]);

function upgrade(dir, files) {
  const changes = [];
  const old = {};
  function inspect(name, after) {
    const path = join(dir, name);
    const entry = lstatSync(path, { throwIfNoEntry: false });
    if (!entry?.isFile() || entry.size > 16384) return;
    const before = readFileSync(path);
    changes.push({ path, before, after, mode: entry.mode & 0o777 });
    return createHash('sha256').update(before).digest('hex');
  }
  const key = inspect('SKILL.md', files['SKILL.md']);
  if (!previous.has(key)) return;
  old['SKILL.md'] = changes[0].before;
  if (files.agents) {
    if (!directoryExists(join(dir, 'agents'))) return;
    if (inspect('agents/openai.yaml', files.agents['openai.yaml']) !== previous.get(key)) return;
    old.agents = { 'openai.yaml': changes[1].before };
  }
  if (status(dir, old) === 'installed') return changes;
}

function target(base, client, files) {
  const root = join(base, client === 'claude' ? '.claude' : '.agents');
  const parent = join(root, 'skills');
  const dir = join(parent, 'adderall');
  directoryExists(root);
  directoryExists(parent);
  const current = status(dir, files);
  const updates = current === 'different' && upgrade(dir, files);
  return { client, root, parent, dir, files, updates, state: updates ? 'outdated' : current };
}

function createDirectory(dir, undo) {
  mkdirSync(dir);
  undo.push(() => rmdirSync(dir));
}

function createTree(dir, files, undo) {
  createDirectory(dir, undo);
  for (const [name, data] of Object.entries(files)) {
    const path = join(dir, name);
    if (!Buffer.isBuffer(data)) {
      createTree(path, data, undo);
      continue;
    }

    const fd = openSync(path, 'wx', 0o644);
    try {
      const original = fstatSync(fd);
      // A write can fail halfway through. Only remove bytes we wrote to the same file.
      undo.push(() => {
        const now = lstatSync(path, { throwIfNoEntry: false });
        if (!now?.isFile() || now.dev !== original.dev || now.ino !== original.ino) return;
        if (now.size <= data.length && readFileSync(path).equals(data.subarray(0, now.size))) {
          unlinkSync(path);
        }
      });
      writeFileSync(fd, data);
    } finally {
      closeSync(fd);
    }
  }
}

function install(targets, flags) {
  const undo = [];
  try {
    for (const { root, parent, dir, files, updates } of targets) {
      if (updates) {
        for (const change of updates) {
          replace(change);
          undo.push(() => replace({ ...change, before: change.after, after: change.before }));
        }
        continue;
      }
      for (const path of [root, parent]) {
        if (!directoryExists(path)) createDirectory(path, undo);
      }
      createTree(dir, files, undo);
      if (status(dir, files) !== 'installed') throw new Error(`Could not verify ${dir}`);
    }
    configureGuard('install', flags);
  } catch (error) {
    for (const revert of undo.reverse()) {
      try {
        revert();
      } catch (cleanup) {
        console.error('Rollback failed:', cleanup.message);
      }
    }
    throw error;
  }
}

function removeTree(dir, files) {
  if (status(dir, files) !== 'installed') throw new Error(`Contents changed at ${dir}`);
  for (const [name, data] of Object.entries(files)) {
    const path = join(dir, name);
    if (Buffer.isBuffer(data)) unlinkSync(path);
    else removeTree(path, data);
  }
  rmdirSync(dir);
}

function main([command = 'help', ...flags]) {
  if (['-v', '--version', 'help', '-h', '--help'].includes(command)) {
    const { version } = JSON.parse(read('../package.json'));
    if (command === '-v' || command === '--version') return console.log(version);
    return console.log(`Adderall ${version}
Usage: adderall <install|status|uninstall> [--claude|--codex] [--project | --guard] [--dry-run]

Defaults to both clients in your home directory.
Use --project for the current directory or --dry-run to preview changes.
Use --guard to include the native Rust hooks (user scope, macOS/Linux).`);
  }
  if (!['install', 'status', 'uninstall'].includes(command)) throw new Error('Unknown command. Use --help.');
  for (const flag of flags) {
    if (!options.includes(flag)) throw new Error(`Unknown option ${flag}`);
  }
  if (flags.includes('--claude') && flags.includes('--codex')) {
    throw new Error('Omit client flags to select both.');
  }

  if (flags.includes('--project') && flags.includes('--guard')) {
    throw new Error('The guard is a user-level install.');
  }
  const base = flags.includes('--project') ? process.cwd() : homedir();
  if (!isAbsolute(base) || !directoryExists(base)) throw new Error('Invalid home or project directory.');
  const skill = read('../skills/adderall/SKILL.md');
  if (!/^---\r?\nname: adderall\r?\ndescription: [^\r\n]+\r?\n---\r?\n/.test(skill.toString())) {
    throw new Error('Check the SKILL.md header.');
  }

  // Inspect both clients before changing either one.
  const targets = [];
  if (!flags.includes('--codex')) targets.push(target(base, 'claude', { 'SKILL.md': skill }));
  if (!flags.includes('--claude')) {
    const ui = read('../skills/adderall/agents/openai.yaml');
    targets.push(target(base, 'codex', { 'SKILL.md': skill, agents: { 'openai.yaml': ui } }));
  }
  if (command === 'status') {
    configureGuard(command, flags);
    for (const { client, state, dir } of targets) console.log(`${client}  ${state}  ${dir}`);
    if (targets.some(t => t.state !== 'installed')) process.exitCode = 1;
    return;
  }
  const conflict = targets.find(t => t.state === 'different' || (t.state === 'outdated' && command !== 'install'));
  if (conflict) throw new Error(`Local edits or another version found. Move ${conflict.dir} aside first.`);

  const changes = targets.filter(t => command === 'install' ? t.state !== 'installed' : t.state === 'installed');
  if (flags.includes('--dry-run')) {
    configureGuard(command, flags);
    for (const { dir, updates } of changes) console.log(`Would ${updates ? 'upgrade' : command} ${dir}`);
    if (!changes.length) console.log('Skill files unchanged.');
  } else if (command === 'install') {
    install(changes, flags);
    for (const { client } of targets) {
      console.log(client === 'claude' ? 'Claude Code   /adderall <task>' : 'Codex CLI     $adderall <task>');
    }
  } else {
    configureGuard(command, flags);
    for (const { dir, files } of changes) {
      removeTree(dir, files);
      console.log(`Removed ${dir}`);
    }
  }
}

try {
  main(process.argv.slice(2));
} catch (error) {
  console.error('Adderall:', error.message);
  process.exitCode = 2;
}
