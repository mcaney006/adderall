import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  chmodSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, renameSync,
  rmSync, unlinkSync, writeFileSync,
} from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { dirname, isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { isDeepStrictEqual } from 'node:util';

const root = fileURLToPath(new URL('../', import.meta.url));
const version = JSON.parse(readFileSync(join(root, 'package.json'))).version;
const matcher = '^(Bash|Read|Grep|Glob|Edit|Write|MultiEdit|NotebookEdit|apply_patch)$';
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const stat = path => lstatSync(path, { throwIfNoEntry: false });
const object = value => value && typeof value === 'object' && !Array.isArray(value);

function checkDir(path) {
  const entry = stat(path);
  if (!isAbsolute(path) || (entry && !entry.isDirectory())) {
    throw new Error(`Expected a directory at ${path}`);
  }
}

function snapshot(path, mode = 0o600) {
  checkDir(dirname(path));
  const entry = stat(path);
  if (!entry) return { path, mode, before: null };
  if (!entry.isFile()) throw new Error(`Expected a regular file at ${path}`);
  return { path, mode: entry.mode & 0o777, before: readFileSync(path) };
}

function json(value) {
  return Buffer.from(JSON.stringify(value, null, 2) + '\n');
}

function plan(client, path, binary, action) {
  const file = snapshot(path);
  const config = file.before ? JSON.parse(file.before) : {};
  if (!object(config) || ('hooks' in config && !object(config.hooks))) {
    throw new Error(`Invalid hook configuration in ${path}`);
  }
  const hooks = config.hooks ?? {};
  const command = `'${binary.replaceAll("'", "'\\''")}' ${client}`;
  const events = ['UserPromptSubmit', 'PreToolUse', 'PostToolUse', 'Stop', 'SessionEnd'];
  if (client === 'claude') events.push('PostToolUseFailure');

  let found = 0;
  for (const event of events) {
    const groups = event in hooks ? hooks[event] : [];
    if (!Array.isArray(groups)) throw new Error(`Invalid ${event} groups in ${path}`);
    const group = { hooks: [{ type: 'command', command, timeout: 3 }] };
    if (event.includes('ToolUse')) group.matcher = matcher;
    const ours = groups.filter(g => g?.hooks?.some(h => h?.command?.includes('adderall-guard')));
    if (ours.length > 1 || (ours.length && !isDeepStrictEqual(ours[0], group))) {
      throw new Error(`Conflicting Adderall hook for ${event} in ${path}`);
    }
    if (ours.length) {
      found++;
      if (action === 'uninstall') {
        hooks[event] = groups.filter(g => g !== ours[0]);
        if (!hooks[event].length) delete hooks[event];
      }
    } else if (action === 'install') {
      hooks[event] = [...groups, group];
    }
  }
  const installed = found === events.length;
  const changed = action === 'install' ? !installed : action === 'uninstall' && found > 0;
  if (changed) {
    if (Object.keys(hooks).length) config.hooks = hooks;
    else delete config.hooks;
    file.after = json(config);
  }
  return { client, installed, file };
}

function build() {
  const dir = mkdtempSync(join(tmpdir(), 'adderall-build-'));
  try {
    execFileSync('cargo', ['build', '--release', '--locked', '--target-dir', dir],
      { cwd: root, stdio: 'inherit' });
    return readFileSync(join(dir, 'release', 'adderall-guard'));
  } catch (error) {
    if (error.code === 'ENOENT') throw new Error('Install Rust and Cargo to build the guard.');
    throw error;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// Write in the destination directory so readers never see half a JSON file.
export function replace({ path, before, after, mode }) {
  if (!isDeepStrictEqual(snapshot(path).before, before)) {
    throw new Error(`File changed during setup at ${path}`);
  }
  if (after === null) return unlinkSync(path);
  mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
  const temp = mkdtempSync(join(dirname(path), '.adderall-'));
  try {
    const staged = join(temp, 'new');
    writeFileSync(staged, after, { flag: 'wx', mode: 0o600 });
    chmodSync(staged, mode);
    renameSync(staged, path);
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}

export function configureGuard(action, flags) {
  if (!flags.includes('--guard')) return;
  if (process.platform === 'win32') throw new Error('The native guard requires macOS or Linux.');
  if (flags.includes('--project')) throw new Error('The guard is a user-level install.');
  const home = homedir();
  const base = join(home, '.adderall');
  checkDir(base);
  const binary = snapshot(join(base, 'bin', 'adderall-guard'), 0o700);
  const receipt = snapshot(join(base, 'bin', 'install.json'));
  const saved = receipt.before ? JSON.parse(receipt.before) : null;
  if (receipt.before || binary.before) {
    if (!binary.before || saved?.sha256 !== digest(binary.before) || !Array.isArray(saved.configs)) {
      throw new Error(`Unrecognized or changed guard at ${binary.path}`);
    }
    if (action === 'install' && saved.version !== version) {
      throw new Error('Uninstall the previous guard before changing versions.');
    }
  }

  const plans = [];
  if (!flags.includes('--codex')) {
    plans.push(plan('claude', join(home, '.claude', 'settings.json'), binary.path, action));
  }
  if (!flags.includes('--claude')) {
    const codex = process.env.CODEX_HOME || join(home, '.codex');
    plans.push(plan('codex', join(codex, 'hooks.json'), binary.path, action));
  }
  if (action === 'status') {
    for (const { client, installed } of plans) {
      const ready = installed && saved?.version === version && binary.mode === 0o700;
      console.log(`${client} guard  ${ready ? 'configured' : 'not configured'}`);
      if (!ready) process.exitCode = 1;
    }
    return;
  }
  if (flags.includes('--dry-run')) {
    for (const { file } of plans) console.log(`Would ${action} guard for ${file.path}`);
    return;
  }

  const configs = new Set(saved?.configs);
  for (const { file } of plans) {
    if (action === 'install') configs.add(file.path);
    else configs.delete(file.path);
  }
  const changes = plans.map(p => p.file).filter(file => file.after);
  if (action === 'install' || configs.size) {
    if (!binary.before) binary.after = build();
    else if (binary.mode !== 0o700) throw new Error(`Expected mode 0700 at ${binary.path}`);
    receipt.after = json({ version: saved?.version ?? version,
      sha256: saved?.sha256 ?? digest(binary.after), configs: [...configs] });
    if (binary.after) changes.unshift(binary);
    if (!receipt.after.equals(receipt.before ?? Buffer.alloc(0))) changes.push(receipt);
  } else if (saved) {
    changes.push({ ...binary, after: null }, { ...receipt, after: null });
  }

  const undo = [];
  try {
    for (const file of changes) {
      replace(file);
      undo.push({ ...file, before: file.after, after: file.before });
    }
  } catch (error) {
    for (const file of undo.reverse()) {
      try { replace(file); } catch (failure) { console.error('Rollback failed:', failure.message); }
    }
    throw error;
  }
  if (action === 'install') console.log('Review the Adderall hooks in /hooks before use.');
}
