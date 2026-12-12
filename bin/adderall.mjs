#!/usr/bin/env node
import {
  closeSync, fstatSync, lstatSync, mkdirSync, openSync, readdirSync,
  readFileSync, rmdirSync, unlinkSync, writeFileSync,
} from 'node:fs';
import { homedir } from 'node:os';
import { isAbsolute, join } from 'node:path';

const read = path => readFileSync(new URL(path, import.meta.url));
const options = ['--project', '--claude', '--codex', '--dry-run'];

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

function target(base, client, files) {
  const root = join(base, client === 'claude' ? '.claude' : '.agents');
  const parent = join(root, 'skills');
  const dir = join(parent, 'adderall');
  directoryExists(root);
  directoryExists(parent);
  return { client, root, parent, dir, files, state: status(dir, files) };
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

function install(targets) {
  const undo = [];
  try {
    for (const { root, parent, dir, files } of targets) {
      for (const path of [root, parent]) {
        if (!directoryExists(path)) createDirectory(path, undo);
      }
      createTree(dir, files, undo);
      if (status(dir, files) !== 'installed') throw new Error(`Could not verify ${dir}`);
    }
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
Usage: adderall <install|status|uninstall> [--claude|--codex] [--project] [--dry-run]

Defaults to both clients in your home directory.
Use --project for the current directory or --dry-run to preview changes.`);
  }
  if (!['install', 'status', 'uninstall'].includes(command)) throw new Error('Unknown command. Use --help.');
  for (const flag of flags) {
    if (!options.includes(flag)) throw new Error(`Unknown option ${flag}`);
  }
  if (flags.includes('--claude') && flags.includes('--codex')) {
    throw new Error('Omit client flags to select both.');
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
    for (const { client, state, dir } of targets) console.log(`${client}  ${state}  ${dir}`);
    if (targets.some(t => t.state !== 'installed')) process.exitCode = 1;
    return;
  }
  const conflict = targets.find(t => t.state === 'different');
  if (conflict) throw new Error(`Local edits or another version found. Move ${conflict.dir} aside first.`);

  const required = command === 'install' ? 'missing' : 'installed';
  const changes = targets.filter(t => t.state === required);
  if (flags.includes('--dry-run')) {
    for (const { dir } of changes) console.log(`Would ${command} ${dir}`);
    if (!changes.length) console.log('No changes.');
  } else if (command === 'install') {
    install(changes);
    for (const { client } of targets) {
      console.log(client === 'claude' ? 'Claude Code   /adderall <task>' : 'Codex CLI     $adderall <task>');
    }
  } else {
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
