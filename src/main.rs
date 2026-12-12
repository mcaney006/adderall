//! A synchronous lifecycle hook. No command execution, network, or transcript reads.
use adderall_guard::{fingerprint, Fingerprint, History};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::VecDeque;
use std::env;
use std::fs::{self, DirBuilder, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::Duration;

const MAX_EVENT: u64 = 8 * 1024 * 1024;
const TTL: Duration = Duration::from_secs(2 * 60 * 60);

#[derive(Default, Deserialize, Serialize)]
struct State {
    turn: Option<Fingerprint>,
    pending: VecDeque<(Fingerprint, Fingerprint)>,
    history: History,
}

fn hash(value: &Value) -> Fingerprint {
    fingerprint(value.to_string().as_bytes())
}

fn invoked(prompt: &str) -> bool {
    let text = prompt.trim_start();
    let text = text.strip_prefix("Use ").unwrap_or(text);
    let first = text.split_whitespace().next().unwrap_or_default();
    matches!(first, "/adderall" | "$adderall" | "@adderall")
        || (first.starts_with("[$adderall](") && first.ends_with(')'))
}

fn action(event: &Value) -> Fingerprint {
    let mut input = event["tool_input"].clone();
    if event["tool_name"] == "Bash" {
        if let Some(obj) = input.as_object_mut() {
            obj.remove("description");
        }
    }
    hash(&json!([event["cwd"], event["tool_name"], input]))
}

fn evidence(event: &Value) -> Fingerprint {
    if event["hook_event_name"] == "PostToolUseFailure" {
        return hash(&json!(["error", event["error"]]));
    }
    let mut response = event["tool_response"].clone();
    // Keep the real output, error and exit code. Drop only transport timing.
    if let Some(obj) = response.as_object_mut() {
        for k in ["duration_ms", "durationMs", "wall_time_seconds"] {
            obj.remove(k);
        }
        if let Some(meta) = obj.get_mut("metadata").and_then(Value::as_object_mut) {
            for k in ["duration_seconds", "duration_ms", "wall_time_seconds"] {
                meta.remove(k);
            }
        }
    }
    hash(&json!(["result", response]))
}

enum Decision {
    Skip,
    Save,
    Deny(usize),
}

impl State {
    fn observe(&mut self, event: &Value, kind: &str) -> Decision {
        let Some(name) = event["tool_name"].as_str() else {
            return Decision::Skip;
        };
        let edit = matches!(
            name,
            "Edit" | "Write" | "MultiEdit" | "NotebookEdit" | "apply_patch"
        );
        if !edit && !matches!(name, "Bash" | "Read" | "Grep" | "Glob") {
            return Decision::Skip;
        }
        let Some(id) = event["tool_use_id"].as_str().filter(|s| !s.is_empty()) else {
            return Decision::Skip;
        };
        if event["tool_input"].is_null() {
            return Decision::Skip;
        }
        let id = fingerprint(id.as_bytes());
        let key = action(event);
        if kind == "PreToolUse" {
            if let Some(period) = self.history.cycle(key) {
                return Decision::Deny(period);
            }
            self.pending.retain(|(prev, _)| *prev != id);
            self.pending.push_back((id, key));
            if self.pending.len() > 32 {
                self.pending.pop_front();
            }
            return Decision::Save;
        }
        // Late, denied, duplicated and unmatched completions cannot add history.
        let Some(pos) = self.pending.iter().position(|entry| *entry == (id, key)) else {
            return Decision::Skip;
        };
        self.pending.remove(pos);
        if event["is_interrupt"] == true {
            return Decision::Save;
        }
        if edit && kind == "PostToolUse" && event["tool_response"]["success"] != false {
            self.history = History::default();
            self.pending.clear();
        } else if !event["error"].is_null() || !event["tool_response"].is_null() {
            self.history.record(key, evidence(event));
        }
        Decision::Save
    }
}

fn ensure_private_dir(path: &Path) -> io::Result<()> {
    match DirBuilder::new().mode(0o700).create(path) {
        Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
        other => other?,
    }
    let meta = path.symlink_metadata()?;
    if !meta.is_dir() || group_writable(&meta) {
        return Err(io::ErrorKind::PermissionDenied.into());
    }
    Ok(())
}

fn group_writable(meta: &fs::Metadata) -> bool {
    use std::os::unix::fs::PermissionsExt;
    meta.permissions().mode() & 0o022 != 0
}

fn save(state: &State, path: &Path) -> io::Result<()> {
    let temp = path.with_extension(format!("{}.tmp", std::process::id()));
    let mut f = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&temp)?;
    let result = (|| {
        f.write_all(&serde_json::to_vec(state)?)?;
        fs::rename(&temp, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

fn process(client: &str, event: &Value) -> io::Result<()> {
    let Some(session) = event["session_id"].as_str().filter(|s| !s.is_empty()) else {
        return Ok(());
    };
    let kind = event["hook_event_name"].as_str().unwrap_or("");
    if !matches!(
        kind,
        "UserPromptSubmit"
            | "Stop"
            | "SessionEnd"
            | "PreToolUse"
            | "PostToolUse"
            | "PostToolUseFailure"
    ) || !event["agent_id"].is_null()
    {
        return Ok(());
    }
    let active = kind == "UserPromptSubmit" && invoked(event["prompt"].as_str().unwrap_or(""));
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    if !home.is_absolute() {
        return Ok(());
    }
    let base = home.join(".adderall");
    let dir = base.join("state");
    let key = hash(&json!([client, session]));
    let name: String = key.iter().map(|b| format!("{b:02x}")).collect();
    let path = dir.join(format!("{name}.json"));
    if !active && !path.try_exists()? {
        return Ok(());
    }
    ensure_private_dir(&base)?;
    ensure_private_dir(&dir)?;
    // Serialize only the tiny state transaction, never the underlying tools.
    let lock_path = dir.join(".lock");
    if lock_path.symlink_metadata().is_ok_and(|m| !m.is_file()) {
        return Ok(());
    }
    let lock = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .open(lock_path)?;
    lock.lock()?;
    let turn = event["turn_id"].as_str().map(|s| fingerprint(s.as_bytes()));
    if active {
        return save(
            &State {
                turn,
                ..State::default()
            },
            &path,
        );
    }
    let Ok(meta) = path.symlink_metadata() else {
        return Ok(());
    };
    if !meta.is_file() {
        return Ok(());
    }
    if matches!(kind, "UserPromptSubmit" | "SessionEnd")
        || meta.len() > 65536
        || meta.modified()?.elapsed().unwrap_or_default() > TTL
    {
        return fs::remove_file(path);
    }
    let Ok(mut state) = serde_json::from_slice::<State>(&fs::read(&path)?) else {
        return fs::remove_file(path);
    };
    if state.turn.is_some() && turn.is_some() && turn != state.turn {
        return Ok(());
    }
    if kind == "Stop" {
        return fs::remove_file(path);
    }
    match state.observe(event, kind) {
        Decision::Skip => Ok(()),
        Decision::Save => save(&state, &path),
        Decision::Deny(period) => {
            let reason = format!("Adderall stopped a repeated sequence of {period} tool call(s) with unchanged results. Use a different test or fix the cause. If blocked, report it once.");
            println!(
                "{}",
                json!({"hookSpecificOutput": {
                    "hookEventName": "PreToolUse",
                    "permissionDecision": "deny",
                    "permissionDecisionReason": reason
                }})
            );
            Ok(())
        }
    }
}

fn main() {
    let client = env::args().nth(1).unwrap_or_default();
    if !matches!(client.as_str(), "claude" | "codex") {
        return;
    }
    let mut input = Vec::new();
    if io::stdin()
        .take(MAX_EVENT + 1)
        .read_to_end(&mut input)
        .is_err()
        || input.len() as u64 > MAX_EVENT
    {
        return;
    }
    if let Ok(event) = serde_json::from_slice(&input) {
        if process(&client, &event).is_err() {
            eprintln!(
                "Adderall guard could not access local state. Normal client permissions apply."
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn activation_is_explicit() {
        assert!(invoked("/adderall ship"));
        assert!(invoked("  $adderall debug"));
        assert!(invoked("[$adderall](/example/SKILL.md) fix"));
        assert!(!invoked("Explain /adderall"));
        assert!(!invoked("$adderall-other"));
    }

    #[test]
    fn timing_is_noise_but_exit_code_is_evidence() {
        let event = |ms, code| {
            json!({"tool_response": {
                "output": "same", "metadata": {"duration_ms": ms, "exit_code": code}
            }})
        };
        assert_eq!(evidence(&event(10, 1)), evidence(&event(20, 1)));
        assert_ne!(evidence(&event(10, 1)), evidence(&event(10, 0)));
    }
}
