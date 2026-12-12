import Base
import ./fs.bend as F
import ./json.bend as J
import ./config.bend as C
import ./skills.bend as S

def release() -> String:
  "3.0.0"

# Nothing here writes to disk. A conflict on either client rejects the whole plan.
type Snapshot is Data:
  Snapshot{before: String, value: J.Json}
  Rejected{}

def validDir(+kind: String) -> Bool:
  String.eq(kind, "dir") || String.eq(kind, "missing")

def snapshot(before: String, json: +Maybe<J.Json>) -> Snapshot:
  match before json:
    case SNil{} _: Rejected{}
    case hash Some{value}: Snapshot{hash, value}
    case _ _: Rejected{}

def inspect(safe: Bool, +path: String) -> IO(Snapshot):
  match safe:
    case False{}: IO.pure(Snapshot, Rejected{})
    case True{}:
      do IO<Snapshot>:
        +text : String <- F.fs("read", path, "", "")
        digest : String <- F.fs("sha", "", text, "")
        return snapshot(digest, J.parse(text))

def load(+path: String, +safe: Bool) -> IO(Snapshot):
  do IO<Snapshot>:
    +kind : String <- F.fs("kind", path, "", "")
    Bool.pick(IO(Snapshot), safe && String.eq(kind, "missing"),
      IO.pure(Snapshot, Snapshot{"", J.Obj{[]}}),
      inspect(safe && String.eq(kind, "file"), path))

type Hooks is Data:
  Hooks{paths: +List<J.Json>, ready: Bool, edits: +List<F.Change>}
  Refuse{why: String}

def without(xs: +List<J.Json>, +path: String) -> +List<J.Json>:
  match xs:
    case Nil{}: []
    case +x <> rest:
      List.filter.put(J.Json, x, without(rest, path), Bool.not(String.eq(J.str(x), path)))

def merge(
  plan: C.Plan, prior: Hooks, +path: String, before: String,
  createDir: +List<F.Change>, install: Bool
) -> Hooks:
  match plan prior:
    case C.Conflict{why} _: Refuse{why ++ " in " ++ path}
    case _ Refuse{why}: Refuse{why}
    case C.Planned{ok, changed, json} Hooks{+paths, ready, edits}:
      +rest = without(paths, path)
      +tracked = Bool.not(Nat.is_eq(List.length(&2, J.Json, paths), List.length(&2, J.Json, rest)))
      add = Bool.pick(+List<J.Json>, tracked, paths, J.Str{path} <> rest)
      next = Bool.pick(+List<J.Json>, install, add, rest)
      put = {F.Put{path, J.show(json) ++ "\n", before} : F.Change}
      writes = List.append(&2, F.Change, createDir, [put])
      steps = List.append(&2, F.Change, edits, Bool.pick(+List<F.Change>, changed, writes, []))
      Hooks{next, ready && ok && tracked, steps}

def configure(
  file: Snapshot, prior: Hooks, path: String, createDir: +List<F.Change>,
  binary: String, client: String, +action: String
) -> Hooks:
  match file:
    case Rejected{}: Refuse{"Invalid or unsafe configuration at " ++ path}
    case Snapshot{hash, json}:
      merge(C.plan(json, binary, client, action), prior, path, hash, createDir, String.eq(action, "install"))

def clientPlan(
  enabled: Bool, prior: Hooks, +dir: String, name: String,
  binary: String, client: String, action: String
) -> IO(Hooks):
  match enabled:
    case False{}: IO.pure(Hooks, prior)
    case True{}:
      +path = dir ++ "/" ++ name
      do IO<Hooks>:
        +kind : String <- F.fs("kind", dir, "", "")
        file : Snapshot <- load(path, String.starts_with(dir, "/") && validDir(kind))
        dirs : +List<F.Change> = Bool.pick(+List<F.Change>, String.eq(kind, "missing"), [F.Mkdir{dir}], [])
        return configure(file, prior, path, dirs, binary, client, action)

# Only a matching binary and receipt may be upgraded or removed.
def absolute(path: J.Json) -> Bool:
  String.starts_with(J.str(path), "/")

def clients(configs: J.Json, valid: Bool) -> Hooks:
  match configs valid:
    case J.Arr{+paths} True{}:
      ok = List.all(~&2, ~J.Json, ~absolute, paths)
      Bool.pick(Hooks, ok, Hooks{paths, True{}, []}, Refuse{"Invalid guard configuration paths"})
    case _ _: Refuse{"Unrecognized or changed guard"}

def registry(record: Snapshot, kind: String, +digest: String, mode: String) -> String & Hooks:
  match record:
    case Snapshot{SNil{}, _}:
      fresh = String.eq(kind, "missing")
      ("", Bool.pick(Hooks, fresh, Hooks{[], False{}, []}, Refuse{"Unrecognized guard binary"}))
    case Snapshot{_, +json}:
      +version = J.str(J.get(json, "version"))
      known = String.eq(version, release()) || String.eq(version, "2.0.0")
      regular = String.eq(kind, "file") && String.eq(mode, "700")
      verified = Bool.not(String.is_empty(digest)) && String.eq(digest, J.str(J.get(json, "sha256")))
      (version, clients(J.get(json, "configs"), known && regular && verified))
    case Rejected{}: ("", Refuse{"Invalid guard receipt"})

def status(version: String, ready: Bool) -> String:
  match version ready:
    case "" _: "missing"
    case "2.0.0" _: "outdated"
    case _ True{}: "installed"
    case _ _: "different"

def receiptChange(
  +path: String, before: String, old: J.Json, version: String,
  hash: String, paths: +List<J.Json>
) -> +List<F.Change>:
  +next = {J.Obj{[J.Field{"version", J.Str{version}}, J.Field{"sha256", J.Str{hash}},
                  J.Field{"configs", J.Arr{paths}}]} : J.Json}
  same = String.eq(J.stable(old), J.stable(next))
  Bool.pick(+List<F.Change>, same, [], [F.Put{path, J.show(next) ++ "\n", before}])

def finish(
  hooks: Hooks, record: Snapshot, +action: String, +version: String,
  +binary: String, +receipt: String, +digest: String, exe: String, +source: String, dirs: +List<F.Change>
) -> F.Target:
  match hooks record:
    case Refuse{why} _: F.Problem{why}
    case _ Rejected{}: F.Problem{"Invalid guard receipt"}
    case Hooks{+paths, ready, +edits} Snapshot{+before, old}:
      +install = String.eq(action, "install")
      +copy = install && Bool.not(String.eq(version, release()))
      start = List.append(&2, F.Change, dirs, [F.Copy{binary, exe, digest}])
      steps = Bool.pick(+List<F.Change>, copy, List.append(&2, F.Change, start, edits), edits)
      hash = Bool.pick(String, copy, source, digest)
      current = Bool.pick(String, install, release(), version)
      last = Bool.not(install) && List.is_empty(&2, J.Json, paths)
      cleanup = Bool.pick(+List<F.Change>, String.is_empty(before), [],
        [F.Remove{receipt, before}, F.Remove{binary, digest}])
      tail = Bool.pick(+List<F.Change>, last, cleanup, receiptChange(receipt, before, old, current, hash, paths))
      changes = Bool.pick(+List<F.Change>, String.eq(action, "status"), [],
        List.append(&2, F.Change, steps, tail))
      Bool.pick(F.Target, copy && String.is_empty(source), F.Problem{"Cannot read the compiled guard"},
        F.TargetReady{"guard", status(version, ready), changes})

def prepare(
  state: String & Hooks, record: Snapshot, +binary: String, receipt: String,
  digest: String, dirs: +List<F.Change>, home: String, codex: String,
  +exe: String, +action: String, claude_on: Bool, codex_on: Bool
) -> IO(F.Target):
  (+version, prior) = state
  copy = String.eq(action, "install") && Bool.not(String.eq(version, release()))
  do IO<F.Target>:
    first : Hooks <- clientPlan(claude_on, prior, home ++ "/.claude", "settings.json", binary, "claude", action)
    both : Hooks <- clientPlan(codex_on, first, codex, "hooks.json", binary, "codex", action)
    source : String <- Bool.pick(IO(String), copy, F.fs("digest", exe, "", ""), IO.pure(String, ""))
    return finish(both, record, action, version, binary, receipt, digest, exe, source, dirs)

def check(
  dirs: +Maybe<+List<F.Change>>, +bin: String, home: String, codex: String,
  exe: String, action: String, claude_on: Bool, codex_on: Bool
) -> IO(F.Target):
  match dirs:
    case None{}: IO.pure(F.Target, F.Problem{"Unsafe path to " ++ bin})
    case Some{steps}:
      +binary = bin ++ "/adderall-guard"
      +receipt = bin ++ "/install.json"
      do IO<F.Target>:
        +record : Snapshot <- load(receipt, True{})
        +kind : String <- F.fs("kind", binary, "", "")
        mode : String <- F.fs("mode", binary, "", "")
        +digest : String <- Bool.pick(IO(String), String.eq(kind, "file"),
          F.fs("digest", binary, "", ""), IO.pure(String, ""))
        prepare(registry(record, kind, digest, mode), record, binary, receipt, digest, steps,
          home, codex, exe, action, claude_on, codex_on)

def setup(
  +home: String, codex: String, exe: String, action: String, claude_on: Bool, codex_on: Bool
) -> IO(F.Target):
  +base = home ++ "/.adderall"
  +bin = base ++ "/bin"
  do IO<F.Target>:
    dirs : +Maybe<+List<F.Change>> <- S.directories([base, bin], True{}, [])
    check(dirs, bin, home, codex, exe, action, claude_on, codex_on)
