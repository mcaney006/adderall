import Base
import ./fs.bend as F
import ./json.bend as J
import ./cycle.bend as Cycle

# The on-disk state is [turn, pending pairs, finished pairs], newest first.
# Every nonempty string is a 128-bit fingerprint.
type Session is Data:
  Session{turn: String, pending: +List<Cycle.Sample>, history: +List<Cycle.Sample>}

type Decision is Data:
  Allow{}
  Forget{}
  Save{session: Session}
  Deny{period: U32}

def text(event: J.Json, key: String) -> String:
  J.str(J.get(event, key))

def present(value: J.Json) -> Bool:
  match value:
    case J.Null{}: False{}
    case _: True{}

def fingerprint(value: String) -> IO(String):
  do IO<String>:
    hash : String <- F.fs("sha", "", value, "")
    return String.take(hash, 32n)

def pack(xs: +List<Cycle.Sample>) -> +List<J.Json>:
  match xs:
    case Nil{}: []
    case Cycle.Sample{a, b} <> rest:
      J.Arr{[J.Str{a}, J.Str{b}]} <> pack(rest)

def encode(session: Session) -> String:
  Session{turn, pending, history} = session
  J.show(J.Arr{[J.Str{turn}, J.Arr{pack(pending)}, J.Arr{pack(history)}]})

def unpack(xs: +List<J.Json>, limit: Nat, acc: +List<Cycle.Sample>) -> +Maybe<+List<Cycle.Sample>>:
  match xs limit:
    case Nil{} _: Some{List.reverse(&2, Cycle.Sample, acc)}
    case J.Arr{J.Str{a} <> J.Str{b} <> Nil{}} <> rest 1n+k:
      unpack(rest, k, Cycle.Sample{a, b} <> acc)
    case _ _: None{}

def restore(turn: String, pending: +Maybe<+List<Cycle.Sample>>, history: +Maybe<+List<Cycle.Sample>>) -> +Maybe<Session>:
  match pending history:
    case Some{ps} Some{hs}: Some{Session{turn, ps, hs}}
    case _ _: None{}

def decode(data: +Maybe<J.Json>) -> +Maybe<Session>:
  match data:
    case Some{J.Arr{J.Str{t} <> J.Arr{ps} <> J.Arr{hs} <> Nil{}}}:
      restore(t, unpack(ps, 32n, []), unpack(hs, 16n, []))
    case _: None{}

def word(s: String, acc: String) -> String:
  match s:
    case SNil{}: String.reverse(acc)
    case SCon{' ', _}: String.reverse(acc)
    case SCon{'\t', _}: String.reverse(acc)
    case SCon{'\r', _}: String.reverse(acc)
    case SCon{'\n', _}: String.reverse(acc)
    case SCon{c, t}: word(t, SCon{c, acc})

def tokenMatch(token: String) -> Bool:
  match token:
    case "/adderall": True{}
    case "$adderall": True{}
    case "@adderall": True{}
    case +other: String.starts_with(other, "[$adderall](") && String.ends_with(other, ")")

def invoked(prompt: String) -> Bool:
  +s = String.trim_start(prompt)
  tokenMatch(word(Bool.pick(String, String.starts_with(s, "Use "), String.drop(s, 4n), s), ""))

def editor(name: String) -> Bool:
  match name:
    case "Write": True{}
    case "Edit": True{}
    case "MultiEdit": True{}
    case "NotebookEdit": True{}
    case "apply_patch": True{}
    case _: False{}

def watched(name: String) -> Bool:
  match name:
    case "Bash": True{}
    case "Read": True{}
    case "Glob": True{}
    case "Grep": True{}
    case other: editor(other)

def action(+event: J.Json, +name: String) -> String:
  +input = J.get(event, "tool_input")
  body = Bool.pick(J.Json, String.eq(name, "Bash"), J.del(input, "description"), input)
  J.stable(J.Arr{[J.get(event, "cwd"), J.Str{name}, body]})

# Ignore transport timing only. A changed exit code or diagnostic is evidence.
def response(+raw: J.Json, meta: J.Json) -> J.Json:
  match meta:
    case J.Obj{xs}:
      cleaned = J.del(J.del(J.del(J.Obj{xs}, "duration_seconds"), "duration_ms"), "wall_time_seconds")
      J.set(raw, "metadata", cleaned)
    case _: raw

def result(event: J.Json, failure: Bool) -> String:
  match failure:
    case True{}: J.stable(J.Arr{[J.Str{"error"}, J.get(event, "error")]})
    case False{}:
      +raw = J.del(J.del(J.del(J.get(event, "tool_response"), "durationMs"), "duration_ms"), "wall_time_seconds")
      J.stable(J.Arr{[J.Str{"result"}, response(raw, J.get(raw, "metadata"))]})

def dropId(xs: +List<Cycle.Sample>, +id: String) -> +List<Cycle.Sample>:
  match xs:
    case Nil{}: []
    case Cycle.Sample{+key, v} <> t:
      List.filter.put(Cycle.Sample, Cycle.Sample{key, v}, dropId(t, id), Bool.not(String.eq(key, id)))

def paired(xs: +List<Cycle.Sample>, +id: String, +key: String) -> Bool:
  match xs:
    case Nil{}: False{}
    case Cycle.Sample{a, b} <> t:
      (String.eq(a, id) && String.eq(b, key)) || paired(t, id, key)

def before(session: Session, +id: String, +key: String, width: U32) -> Decision:
  Session{turn, ps, hs} = session
  match width:
    case 0:
      next = {Cycle.Sample{id, key} <> List.take(&2, Cycle.Sample, dropId(ps, id), 31n) : +List<Cycle.Sample>}
      Save{Session{turn, next, hs}}
    case n: Deny{n}

def yes(value: J.Json) -> Bool:
  match value:
    case J.Flag{True{}}: True{}
    case _: False{}

def edited(name: String, failure: Bool, status: J.Json) -> Bool:
  match status:
    case J.Flag{False{}}: False{}
    case _: editor(name) && Bool.not(failure)

def after(session: Session, matched: Bool, interrupted: Bool, changed: Bool,
          evidence: Bool, +event: J.Json, failure: Bool, key: String) -> IO(Decision):
  Session{+turn, +ps, +hs} = session
  match matched interrupted changed evidence:
    case False{} _ _ _: IO.pure(Decision, Allow{})
    case _ True{} _ _: IO.pure(Decision, Save{Session{turn, ps, hs}})
    case _ _ True{} _: IO.pure(Decision, Save{Session{turn, [], []}})
    case _ _ _ False{}: IO.pure(Decision, Save{Session{turn, ps, hs}})
    case _ _ _ True{}:
      do IO<Decision>:
        hash : String <- fingerprint(result(event, failure))
        next : +List<Cycle.Sample> = Cycle.Sample{key, hash} <> List.take(&2, Cycle.Sample, hs, 15n)
        return Save{Session{turn, ps, next}}

def decide(session: Session, +event: J.Json, name: String, kind: String, +id: String, +key: String) -> IO(Decision):
  Session{turn, +ps, +hs} = session
  match kind:
    case "PreToolUse":
      IO.pure(Decision, before(Session{turn, ps, hs}, id, key, Cycle.period(hs, key)))
    case k:
      +failure = String.eq(k, "PostToolUseFailure")
      +r = J.get(event, "tool_response")
      changed = edited(name, failure, J.get(r, "success"))
      pairedCall = paired(ps, id, key)
      evidence = Bool.pick(Bool, failure, present(J.get(event, "error")), present(r))
      trimmed = {Session{turn, dropId(ps, id), hs} : Session}
      after(trimmed, pairedCall, yes(J.get(event, "is_interrupt")), changed, evidence, event, failure, key)

def observe(ok: Bool, session: Session, +event: J.Json, +name: String, kind: String, call: String) -> IO(Decision):
  match ok:
    case False{}: IO.pure(Decision, Allow{})
    case True{}:
      do IO<Decision>:
        id : String <- fingerprint(call)
        key : String <- fingerprint(action(event, name))
        decide(session, event, name, kind, id, key)

def resume(state: +Maybe<Session>, +event: J.Json, +kind: String, +turn: String, expired: Bool) -> IO(Decision):
  match state expired:
    case None{} _: IO.pure(Decision, Forget{})
    case _ True{}: IO.pure(Decision, Forget{})
    case Some{Session{+stored, ps, hs}} False{}:
      +same = String.is_empty(stored) || String.is_empty(turn) || String.eq(turn, stored)
      +name = text(event, "tool_name")
      +call = text(event, "tool_use_id")
      ok = same && watched(name) && Bool.not(String.is_empty(call)) && present(J.get(event, "tool_input"))
      stop = same && String.eq(kind, "Stop")
      Bool.pick(IO(Decision), stop, IO.pure(Decision, Forget{}),
        observe(ok, Session{stored, ps, hs}, event, name, kind, call))

def denial(n: U32) -> String:
  reason = "Adderall stopped a repeated sequence of " ++ U32.show(n) ++ " call(s) with unchanged results. Change the test or fix the cause."
  J.show(J.Obj{[J.Field{"hookSpecificOutput", J.Obj{[
    J.Field{"hookEventName", J.Str{"PreToolUse"}},
    J.Field{"permissionDecision", J.Str{"deny"}},
    J.Field{"permissionDecisionReason", J.Str{reason}}
  ]}}]})

def emit(decision: Decision, path: String, prior: String) -> IO(Unit):
  match decision:
    case Allow{}: IO.pure(Unit, Unit{})
    case Deny{width}: IO.print(denial(width))
    case Forget{}:
      do IO<Unit>:
        String <- F.fs("unlink", path, "", "")
        return Unit{}
    case Save{session}:
      do IO<Unit>:
        String <- F.fs("put", path, encode(session), prior)
        return Unit{}

def transact(active: Bool, +path: String, +event: J.Json, +kind: String, turn: String) -> IO(Unit):
  match active:
    case True{}:
      do IO<Unit>:
        prior : String <- F.fs("digest", path, "", "")
        emit(Save{Session{turn, [], []}}, path, prior)
    case False{}:
      do IO<Unit>:
        age : String <- F.fs("age", path, "", "")
        +raw : String <- F.fs("read", path, "65536", "")
        prior : String <- F.fs("sha", "", raw, "")
        secs : U32 = Maybe.default(&2, U32, U32.read(age), 7201)
        reset : Bool = String.eq(kind, "UserPromptSubmit") || String.eq(kind, "SessionEnd") || (secs > 7200 : U32)
        decision : Decision <- resume(decode(J.parse(raw)), event, kind, turn, reset)
        emit(decision, path, prior)

def locked(+base: String, path: String, shard: String, active: Bool, +event: J.Json, kind: String) -> IO(Unit):
  +dir = base ++ "/state"
  +t = text(event, "turn_id")
  do IO<Unit>:
    root : String <- F.fs("private", base, "", "")
    state : String <- Bool.pick(IO(String), String.eq(root, "ok"), F.fs("private", dir, "", ""), IO.pure(String, ""))
    lock : String <- Bool.pick(IO(String), String.eq(state, "ok"), F.fs("lock", dir ++ "/.lock-" ++ shard, "", ""), IO.pure(String, ""))
    turn : String <- Bool.pick(IO(String), String.is_empty(t), IO.pure(String, ""), fingerprint(t))
    Bool.pick(IO(Unit), String.eq(lock, "ok"), transact(active, path, event, kind, turn), IO.pure(Unit, Unit{}))

def process(ok: Bool, client: String, session: String, home: String, +event: J.Json, +kind: String) -> IO(Unit):
  match ok:
    case False{}: IO.pure(Unit, Unit{})
    case True{}:
      +base = home ++ "/.adderall"
      +active = String.eq(kind, "UserPromptSubmit") && invoked(text(event, "prompt"))
      do IO<Unit>:
        +key : String <- fingerprint(J.show(J.Arr{[J.Str{client}, J.Str{session}]}))
        +path : String = base ++ "/state/" ++ key ++ ".json"
        file : String <- F.fs("kind", path, "", "")
        check : Bool = Bool.not(String.is_empty(key)) && (active || String.eq(file, "file"))
        Bool.pick(IO(Unit), check, locked(base, path, String.take(key, 2n), active, event, kind), IO.pure(Unit, Unit{}))

def handle(input: +Maybe<J.Json>, client: String, +home: String) -> IO(Unit):
  match input:
    case None{}: IO.pure(Unit, Unit{})
    case Some{+event}:
      +kind = text(event, "hook_event_name")
      +session = text(event, "session_id")
      known = List.contains(~String, ~String.eq,
        ["UserPromptSubmit", "Stop", "SessionEnd", "PreToolUse", "PostToolUse", "PostToolUseFailure"], kind)
      ok = known && String.starts_with(home, "/") && Bool.not(String.is_empty(session)) && Bool.not(present(J.get(event, "agent_id")))
      process(ok, client, session, home, event, kind)

def hook(client: String, home: String) -> IO(Unit):
  do IO<Unit>:
    event : String <- F.fs("stdin", "", "1048576", "")
    handle(J.parse(event), client, home)
