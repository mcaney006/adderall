import Base
import ./fs.bend as F

type Inverse is Data:
  Inverse{operation: String, path: String}

# Pair each operation with its inverse. File snapshots stay in the host.
def step(change: F.Change) -> Inverse & IO(String):
  match change:
    case F.Mkdir{+p}:
      (Inverse{"rmdir", p}, F.fs("mkdir", p, "", ""))
    case F.Rmdir{+p}:
      (Inverse{"mkdir", p}, F.fs("rmdir", p, "", ""))
    case F.Put{+p, data, before}:
      (Inverse{"undo", p}, F.fs("put", p, data, before))
    case F.Remove{+p, before}:
      (Inverse{"undo", p}, F.fs("remove", p, "", before))
    case F.Copy{+p, source, before}:
      (Inverse{"undo", p}, F.fs("copy", p, source, before))

def check(ok: Bool, path: String) -> IO(Unit):
  match ok:
    case True{}:
      IO.pure(Unit, Unit{})
    case False{}:
      IO.print_err("Could not roll back " ++ path)

def rollback(entry: Inverse) -> IO(Unit):
  Inverse{op, +path} = entry
  do IO<Unit>:
    result : String <- F.fs(op, path, "", "")
    check(String.eq(result, "ok"), path)

def record(ok: Bool, skip: Bool, entry: Inverse, undo: List<Inverse>) ->
    IO(List<Inverse>):
  match ok skip:
    case True{} _:
      IO.pure(List<Inverse>, entry <> undo)
    case False{} True{}:
      IO.pure(List<Inverse>, undo)
    case False{} False{}:
      Inverse{_, path} = entry
      do IO<List<Inverse>>:
        List.for_each(~&1, ~Inverse, ~rollback, undo)
        IO.die(List<Inverse>, 2, "Could not update " ++ path)

def perform(s: Inverse & IO(String), undo: List<Inverse>) ->
    IO(List<Inverse>):
  (entry, action) = s
  do IO<List<Inverse>>:
    +result : String <- action
    record(String.eq(result, "ok"), String.eq(result, "exists"), entry, undo)

def run(changes: +List<F.Change>, undo: List<Inverse>) -> IO(Unit):
  match changes:
    case Nil{}:
      do IO<Unit>:
        result : String <- F.fs("commit", "", "", "")
        List<Inverse> <- record(String.eq(result, "ok"), False{}, Inverse{"", "install"}, undo)
        return Unit{}
    case head <> tail:
      do IO<Unit>:
        saved : List<Inverse> <- perform(step(head), undo)
        run(tail, saved)

def apply(changes: +List<F.Change>) -> IO(Unit):
  run(changes, [])
