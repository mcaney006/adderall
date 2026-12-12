import Base
import ./src/cycle.bend as Cycle

law empty:
  for next: String
  {Cycle.period([], next) == 0 : U32}

law once:
  for call: Cycle.Sample
  for next: String
  {Cycle.period([call], next) == 0 : U32}

# Build a block whose only "a" is its oldest call.
def block(n: Nat) -> +List<Cycle.Sample>:
  match n:
    case 0n:
      [Cycle.Sample{"a", "0"}]
    case 1n+p:
      Cycle.Sample{"b", "1"} <> block(p)

def replay(n: Nat, tail: +List<Cycle.Sample>) -> U32:
  +xs = block(n)
  older = List.append(&2, Cycle.Sample, xs, tail)
  Cycle.period(List.append(&2, Cycle.Sample, xs, older), "a")

law periods:
  for tail: +List<Cycle.Sample>
  {[
    replay(0n, tail), replay(1n, tail), replay(2n, tail), replay(3n, tail),
    replay(4n, tail), replay(5n, tail), replay(6n, tail), replay(7n, tail)
  ] == [1, 2, 3, 4, 5, 6, 7, 8] : +List<U32>}

law beyond_window:
  for tail: +List<Cycle.Sample>
  {replay(8n, tail) == 0 : U32}

law changed_result:
  for action: String
  for next: String
  for fresh: String
  for old: String
  for changed: {String.eq(fresh, old) == False{} : Bool}
  {Cycle.period([Cycle.Sample{action, fresh}, Cycle.Sample{action, old}], next) == 0 : U32}

law changed_inside_block:
  {Cycle.period([
    Cycle.Sample{"b", "2"}, Cycle.Sample{"a", "0"},
    Cycle.Sample{"b", "1"}, Cycle.Sample{"a", "0"}
  ], "a") == 0 : U32}

law different_next:
  {Cycle.period([
    Cycle.Sample{"b", "1"}, Cycle.Sample{"a", "0"},
    Cycle.Sample{"b", "1"}, Cycle.Sample{"a", "0"}
  ], "b") == 0 : U32}

law different_action:
  {Cycle.period([
    Cycle.Sample{"c", "1"}, Cycle.Sample{"a", "0"},
    Cycle.Sample{"b", "1"}, Cycle.Sample{"a", "0"}
  ], "a") == 0 : U32}

law partial_block:
  {Cycle.period([
    Cycle.Sample{"b", "1"}, Cycle.Sample{"a", "0"}, Cycle.Sample{"b", "1"}
  ], "a") == 0 : U32}
