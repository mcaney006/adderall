import Base
import ./src/cycle.bend as Cycle
import ./LAWS.bend as Laws

def Laws.empty(next):
  {==}

def Laws.once(call, next):
  match call:
    case Cycle.Sample{a, r}:
      {==}

def Laws.periods(tail):
  {==}

def Laws.beyond_window(tail):
  {==}

# A changed result rules out a match regardless of the next action.
def mismatch(
  -action: String, -fresh: String, -old: String, hit: Bool,
  changed: {String.eq(fresh, old) == False{} : Bool}
) -> {Cycle.same(
  1n, [Cycle.Sample{action, fresh}, Cycle.Sample{action, old}],
  [Cycle.Sample{action, old}], hit
) == False{} : Bool}:
  match hit:
    case False{}:
      {==}
    case True{}:
      eq = Equal.sym(Bool, String.eq(fresh, old), False{}, changed)
      %eq : {_ && String.eq(action, action) == False{} : Bool}
      {==}

def Laws.changed_result(action, next, fresh, old, changed):
  -tail = {[Cycle.Sample{action, old}] : +List<Cycle.Sample>}
  -xs = {Cycle.Sample{action, fresh} <> tail : +List<Cycle.Sample>}
  hit = String.eq(action, next)
  no = mismatch(action, fresh, old, hit, changed)
  eq = Equal.sym(Bool, Cycle.same(1n, xs, tail, hit), False{}, no)
  %eq : {Cycle.scan(7n, xs, next, 1n, _, tail) == 0 : U32}
  {==}

def Laws.changed_inside_block():
  {==}

def Laws.different_next():
  {==}

def Laws.different_action():
  {==}

def Laws.partial_block():
  {==}
