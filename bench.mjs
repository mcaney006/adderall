// Measure process startup, JSON parsing, file locks and the decision together.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const bin = resolve(process.argv[2] || 'target/release/adderall-guard');
const home = mkdtempSync(join(tmpdir(), 'adderall-bench-'));
const samples = [];

function event(name, payload) {
  const input = JSON.stringify({
    session_id: 'example', turn_id: '1', hook_event_name: name, cwd: home, ...payload,
  });
  const start = performance.now();
  const result = spawnSync(bin, ['codex'], {
    input, cwd: home, env: { HOME: home }, encoding: 'utf8', timeout: 3000,
  });
  const elapsed = performance.now() - start;
  assert.equal(result.status, 0, result.error?.message || result.stderr);
  assert.equal(result.stderr, '');
  if (name === 'PreToolUse' || name === 'PostToolUse') samples.push(elapsed);
  return result.stdout.trim();
}

try {
  event('UserPromptSubmit', { prompt: '$adderall debug the failing test' });
  for (let i = 0; i < 60; i++) {
    const call = { tool_name: 'Bash', tool_input: { command: 'npm test' }, tool_use_id: String(i) };
    assert.equal(event('PreToolUse', call), '');
    const output = 'failure ' + Math.min(i, 58);
    event('PostToolUse', { ...call, tool_response: { output, exit_code: 1 } });
  }
  const final = event('PreToolUse', {
    tool_name: 'Bash', tool_input: { command: 'npm test' }, tool_use_id: 'last',
  });
  assert.equal(JSON.parse(final).hookSpecificOutput.permissionDecision, 'deny');
  event('Stop', {});
  const times = samples.slice(20, 120).sort((a, b) => a - b);
  console.log(process.platform, process.arch, '100 individual hook invocations after 20 warmups');
  console.log('Median', ((times[49] + times[50]) / 2).toFixed(2), 'ms. p95', times[94].toFixed(2), 'ms.');
} finally {
  rmSync(home, { recursive: true, force: true });
}
