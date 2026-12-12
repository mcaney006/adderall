import Base

type Sample is Data:
  Sample{action: String, result: String}

# Compare two complete blocks. A partial second block never counts.
def same(n: Nat, xs: +List<Sample>, ys: +List<Sample>, matched: Bool) -> Bool:
  match n xs ys matched:
    case 0n _ _ _:
      matched
    case 1n+p Sample{a, r} <> xt Sample{b, s} <> yt True{}:
      same(p, xt, yt, String.eq(r, s) && String.eq(a, b))
    case _ _ _ _:
      False{}

# The oldest call in the most recent block is the only possible restart.
def scan(
  budget: Nat, +xs: +List<Sample>, +next: String, +width: Nat,
  found: Bool, cursor: +List<Sample>
) -> U32:
  match budget found cursor:
    case _ True{} _:
      U32.from_nat(width)
    case 1n+left False{} Sample{action, _} <> +older:
      hit = same(1n+width, xs, older, String.eq(action, next))
      scan(left, xs, next, 1n+width, hit, older)
    case _ _ _:
      0

# Newest first. Return the shortest matching period, or zero to allow the call.
def period(+xs: +List<Sample>, next: String) -> U32:
  scan(8n, xs, next, 0n, False{}, xs)
