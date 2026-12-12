import Base
import ./fs.bend as F
import ./hook.bend as Hook
import ./skills.bend as Skills
import ./setup.bend as Setup
import ./transaction.bend as Tx

def help() -> IO(Unit):
  IO.print("Adderall " ++ Setup.release() ++ "\n" ++
    "Usage: adderall <install|status|uninstall> [--claude|--codex] [--project|--guard] [--dry-run]\n" ++
    "Defaults to both clients in your home directory. --guard adds native hooks.")

def trimSlash(path: String) -> String:
  match path:
    case SCon{'/', rest}: trimSlash(rest)
    case other: other

def normalize(path: String) -> String:
  String.reverse(trimSlash(String.reverse(path)))

def env(value: Result<&1, &1, U32 & String, String>, +fallback: String) -> String:
  match value:
    case Done{SNil{}}: fallback
    case Done{text}: normalize(text)
    case _: fallback

def valid(option: String) -> Bool:
  List.contains(~String, ~String.eq, ["--guard", "--project", "--codex", "--claude", "--dry-run"], option)

def has(flags: +List<String>, key: String) -> Bool:
  List.contains(~String, ~String.eq, flags, key)

def describe(label: String, state: String, +action: String, dry: Bool, unchanged: Bool) -> String:
  match label:
    case "": ""
    case +name:
      status = name ++ "  " ++ state ++ "\n"
      preview = Bool.pick(String, unchanged, name ++ " unchanged\n", "Would " ++ action ++ " " ++ name ++ "\n")
      Bool.pick(String, String.eq(action, "status"), status, Bool.pick(String, dry, preview, ""))

def execute(action: String, dry: Bool, summary: String, ready: Bool,
            steps: +List<F.Change>, message: String) -> IO(Unit):
  match action dry:
    case "status" _:
      do IO<Unit>:
        IO.write(summary)
        IO.exit(Bool.pick(U32, ready, 0, 1))
    case _ True{}: IO.write(summary)
    case _ False{}:
      do IO<Unit>:
        Tx.apply(steps)
        IO.write(message)

# Resolve every client before writing the first file.
def finish(targets: +List<F.Target>, +action: String, +dry: Bool, summary: String, ready: Bool,
           changes: +List<F.Change>, message: String) -> IO(Unit):
  match targets:
    case Nil{}: execute(action, dry, summary, ready, changes, message)
    case F.Problem{why} <> _: IO.die(Unit, 2, why)
    case F.TargetReady{label, +state, +edits} <> rest:
      line = describe(label, state, action, dry, List.is_empty(&2, F.Change, edits))
      finish(rest, action, dry, summary ++ line, ready && String.eq(state, "installed"),
        List.append(&2, F.Change, changes, edits), message)

def run(+base: String, +root: String, exe: String, +action: String, +flags: +List<String>,
        +claude: Bool, +codex: Bool, +guard: Bool) -> IO(Unit):
  +skip = {F.TargetReady{"", "installed", []} : F.Target}
  +install = String.eq(action, "install")
  invoke = Bool.pick(String, claude, "Claude Code   /adderall <task>\n", "") ++
    Bool.pick(String, codex, "Codex         $adderall <task>\n", "")
  review = Bool.pick(String, guard, "Review Adderall in /hooks before use.\n", "")
  message = Bool.pick(String, install, invoke ++ review, "Adderall removed from the selected targets.\n")
  do IO<Unit>:
    kind : String <- F.fs("kind", base, "", "")
    Bool.pick(IO(Unit), String.starts_with(base, "/") && String.eq(kind, "dir"),
      IO.pure(Unit, Unit{}), IO.die(Unit, 2, "Expected an absolute home or project directory."))
    custom : Result<&1, &1, U32 & String, String> <- IO.get_env("CODEX_HOME")
    a : F.Target <- Bool.pick(IO(F.Target), claude, Skills.skill(base, root, "claude", action), IO.pure(F.Target, skip))
    b : F.Target <- Bool.pick(IO(F.Target), codex, Skills.skill(base, root, "codex", action), IO.pure(F.Target, skip))
    c : F.Target <- Bool.pick(IO(F.Target), guard,
      Setup.setup(base, env(custom, base ++ "/.codex"), exe, action, claude, codex), IO.pure(F.Target, skip))
    finish([a, b, c], action, has(flags, "--dry-run"), "", True{}, [], message)

def check(home: String, root: String, exe: String, +action: String, +flags: +List<String>) -> IO(Unit):
  +a = Bool.not(has(flags, "--codex"))
  +b = Bool.not(has(flags, "--claude"))
  +guard = has(flags, "--guard")
  +project = has(flags, "--project")
  known = List.contains(~String, ~String.eq, ["install", "status", "uninstall"], action)
  ok = known && List.all(~&2, ~String, ~valid, flags) && (a || b) && Bool.not(guard && project)
  do IO<Unit>:
    Bool.pick(IO(Unit), ok, IO.pure(Unit, Unit{}), IO.die(Unit, 2, "Invalid command or options. See adderall --help."))
    base : String <- Bool.pick(IO(String), project, F.fs("cwd", "", "", ""), IO.pure(String, home))
    run(base, root, exe, action, flags, a, b, guard)

def options(xs: List<String>) -> +List<String>:
  match xs:
    case Nil{}: []
    case h <> t: h <> options(t)

def cli(home: String, root: String, exe: String, args: List<String>) -> IO(Unit):
  match args:
    case Nil{}: help()
    case "help" <> _: help()
    case "--help" <> _: help()
    case "-h" <> _: help()
    case "-v" <> _: IO.print(Setup.release())
    case "--version" <> _: IO.print(Setup.release())
    case cmd <> flags: check(home, root, exe, cmd, options(flags))

def dispatch(args: List<String>, home: String) -> IO(Unit):
  match args:
    case _ <> "claude" <> Nil{}: Hook.hook("claude", home)
    case _ <> "codex" <> Nil{}: Hook.hook("codex", home)
    case exe <> "--root" <> root <> rest: cli(home, root, exe, rest)
    case exe <> rest:
      do IO<Unit>:
        root : String <- F.fs("cwd", "", "", "")
        cli(home, root, exe, rest)
    case _: help()

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    home : Result<&1, &1, U32 & String, String> <- IO.get_env("HOME")
    dispatch(args, env(home, ""))
