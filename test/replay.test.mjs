import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

const bin = process.env.ADDERALL_GUARD_BIN;
const options = { skip: bin ? false : 'Set ADDERALL_GUARD_BIN to run native hook replays' };
const a = 'npm test -- private-case';
const b = 'npm run build';

function sandbox(t) {
  const home = mkdtempSync(join(tmpdir(), 'adderall replay '));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  return home;
}

function session(home, client, session_id = 'one') {
  const claude = client === 'claude';
  let call = 0;
  let turn = 0;

  function emit(hook_event_name, fields = {}) {
    const event = { session_id, cwd: home, hook_event_name, ...fields };
    if (!claude) event.turn_id = 'turn-' + turn;
    return new Promise((resolve, reject) => {
      const child = execFile(bin, [client], {
        cwd: home, timeout: 5000, env: { HOME: home, XDG_STATE_HOME: home, XDG_CACHE_HOME: home },
      }, (err, stdout) => err ? reject(err) : resolve(stdout.trim()));
      child.stdin.end(JSON.stringify(event));
    });
  }

  function prompt(text = (claude ? '/adderall' : '$adderall') + ' debug private-prompt') {
    turn++;
    return emit('UserPromptSubmit', { prompt: text });
  }

  function tool(tool_name, tool_input) {
    return { tool_name, tool_input, tool_use_id: session_id + '-' + ++call };
  }

  async function fail(command, error = 'private-failure') {
    const request = tool('Bash', { command });
    assert.equal(await emit('PreToolUse', request), '');
    if (claude) await emit('PostToolUseFailure', { ...request, error, is_interrupt: false });
    else await emit('PostToolUse', {
      ...request, tool_response: { output: error, metadata: { exit_code: 1 } },
    });
  }

  async function blocked(command) {
    const output = await emit('PreToolUse', tool('Bash', { command }));
    const decision = JSON.parse(output).hookSpecificOutput;
    assert.equal(decision.hookEventName, 'PreToolUse');
    assert.equal(decision.permissionDecision, 'deny');
    assert.ok(decision.permissionDecisionReason.trim());
  }

  async function edit() {
    const request = claude
      ? tool('Write', { file_path: join(home, 'a.txt'), content: 'fixed' })
      : tool('apply_patch', { command: '*** Begin Patch\n*** Add File: a.txt\n+fixed\n*** End Patch' });
    assert.equal(await emit('PreToolUse', request), '');
    await emit('PostToolUse', { ...request, tool_response: { success: true } });
  }

  return { prompt, fail, blocked, edit, stop: () => emit('Stop', { stop_hook_active: false }) };
}

for (const client of ['claude', 'codex']) {
  test(client + ' denies a third unchanged failure and permits retesting after an edit', options, async t => {
    const home = sandbox(t);
    const s = session(home, client);
    await s.prompt();
    await s.fail(a);
    await s.fail(a);
    await s.blocked(a);
    for (const entry of readdirSync(home, { recursive: true, withFileTypes: true })) {
      if (!entry.isFile()) continue;
      const data = readFileSync(join(entry.parentPath, entry.name), 'utf8');
      assert.doesNotMatch(data, /private-(case|failure|prompt)/);
    }
    await s.edit();
    await s.fail(a);
  });

  test(client + ' catches alternating failures without suppressing new evidence', options, async t => {
    const s = session(sandbox(t), client);
    await s.prompt();
    await s.fail(a, 'first error');
    await s.fail(a, 'new evidence');
    for (const command of [a, b, a, b]) await s.fail(command);
    await s.blocked(a);
  });

  test(client + ' isolates simultaneous sessions and deactivates on Stop or a new prompt', options, async t => {
    const home = sandbox(t);
    const x = session(home, client);
    const y = session(home, client, 'two');
    await Promise.all([x.prompt(), y.prompt()]);
    await Promise.all([x.fail(a), y.fail(a)]);
    await x.fail(a);
    await x.blocked(a);
    await y.fail(a);
    await y.blocked(a);
    await Promise.all([x.stop(), y.prompt('Explain the output')]);
    for (let i = 0; i < 3; i++) await Promise.all([x.fail(a), y.fail(a)]);
  });
}
