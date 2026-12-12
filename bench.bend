import Base

# Time complete native hook processes, including parsing, locking and writes.
# The caller supplies an isolated HOME and the path to the executable.
def event(kind: String, fields: String) -> String:
  "{\"session_id\":\"bench\",\"turn_id\":\"1\",\"hook_event_name\":\"" ++ kind ++ "\"," ++ fields ++ "}"

def check(reply: Result<&1, &1, U32 & String, U32 & (String & String)>, deny: Bool) -> IO(Unit):
  match reply:
    case Done{(0, (+out, SNil{}))}:
      ok = Bool.pick(Bool, deny, String.contains(out, "\"permissionDecision\":\"deny\""), String.is_empty(out))
      Bool.pick(IO(Unit), ok, IO.pure(Unit, Unit{}), IO.die(Unit, 1, "Wrong hook decision"))
    case _: IO.die(Unit, 1, "Hook failed")

def send(bin: String, payload: String, deny: Bool) -> IO(Unit):
  do IO<Unit>:
    result : Result<&1, &1, U32 & String, U32 & (String & String)> <- Process.run(bin, ["codex"], payload, 4096, 3000)
    check(result, deny)

def request(i: Nat) -> String:
  id = U32.show(U32.from_nat(i))
  "\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"make test\"},\"tool_use_id\":\"" ++ id ++ "\""

def sample(+bin: String, n: Nat, +times: +List<Nat>) -> IO(+List<Nat>):
  match n:
    case 0n:
      do IO<+List<Nat>>:
        send(bin, event("PreToolUse", request(61n)), True{})
        send(bin, event("Stop", "\"stop_hook_active\":false"), False{})
        return List.sort(~Nat, ~Nat.is_le, times)
    case 1n+ +k:
      +call = request(k)
      msg = U32.show(U32.from_nat(Bool.pick(Nat, Nat.is_eq(k, 0n), 1n, k)))
      post = call ++ ",\"tool_response\":{\"output\":\"failure " ++ msg ++ "\",\"exit_code\":1}"
      do IO<+List<Nat>>:
        a : Nat <- IO.now()
        send(bin, event("PreToolUse", call), False{})
        +b : Nat <- IO.now()
        send(bin, event("PostToolUse", post), False{})
        c : Nat <- IO.now()
        pair : +List<Nat> = Nat.sub(c, b) <> Nat.sub(b, a) <> times
        sample(bin, k, Bool.pick(+List<Nat>, Nat.is_lt(k, 50n), pair, times))

def ms(times: +List<Nat>, index: Nat) -> String:
  U32.show(U32.from_nat(Maybe.default(&2, Nat, List.get(&2, Nat, times, index), 0n))) ++ " ms"

def run(args: List<String>) -> IO(Unit):
  match args:
    case _ <> +bin <> Nil{}:
      do IO<Unit>:
        send(bin, event("UserPromptSubmit", "\"prompt\":\"$adderall debug\""), False{})
        +times : +List<Nat> <- sample(bin, 60n, [])
        IO.print("100 hook events after 20 warmups. Median " ++ ms(times, 49n) ++ ", p95 " ++ ms(times, 94n))
    case _: IO.die(Unit, 2, "Pass the path to the compiled hook.")

def main() -> IO(Unit):
  do IO<Unit>:
    args : List<String> <- IO.args()
    run(args)
