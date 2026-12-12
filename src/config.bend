import Base
import ./json.bend as J

# Plan all changes before asking the installer to write either settings file.
type Plan is Data:
  Planned{installed: Bool, changed: Bool, config: J.Json}
  Conflict{message: String}

def command(binary: String, client: String) -> String:
  "'" ++ String.join(String.split(binary, '\''), "'\\''") ++ "' " ++ client

def group(event: String, cmd: String) -> J.Json:
  handler = {J.Obj{[
    J.Field{"type", J.Str{"command"}},
    J.Field{"command", J.Str{cmd}},
    J.Field{"timeout", J.Num{"3"}}
  ]} : J.Json}
  +entry = {J.Obj{[J.Field{"hooks", J.Arr{[handler]}}]} : J.Json}
  matcher = {"^(Bash|Read|Grep|Glob|Edit|Write|MultiEdit|NotebookEdit|apply_patch)$" : String}
  Bool.pick(J.Json, String.contains(event, "ToolUse"),
    J.set(entry, "matcher", J.Str{matcher}), entry)

def isObject(value: J.Json) -> Bool:
  match value:
    case J.Obj{_}: True{}
    case _: False{}

def valid(group: J.Json) -> Bool:
  match group:
    case J.Arr{items}: List.all(~&2, ~J.Json, ~isObject, items)
    case _: False{}

def mentions(handler: J.Json) -> Bool:
  String.contains(J.str(J.get(handler, "command")), "adderall-guard")

def references(handlers: J.Json) -> Bool:
  match handlers:
    case J.Arr{items}: List.any(~&2, ~J.Json, ~mentions, items)
    case _: False{}

# Remove only the complete, unchanged group. A modified, duplicated or mixed
# group must be left intact for the user to reconcile.
type Scan is Data:
  Scanned{found: Bool, rest: +List<J.Json>}
  Invalid{}

def inspect(
  groups: +List<J.Json>, +expected: String, +found: Bool,
  rest: +List<J.Json>, invalid: Bool
) -> Scan:
  match groups invalid:
    case _ True{}: Invalid{}
    case Nil{} False{}: Scanned{found, List.reverse(&2, J.Json, rest)}
    case +item <> tail False{}:
      +handlers = J.get(item, "hooks")
      +same = String.eq(J.stable(item), expected)
      keep = List.filter.put(J.Json, item, rest, Bool.not(same))
      bad = Bool.not(valid(handlers)) || (same && found) || (Bool.not(same) && references(handlers))
      inspect(tail, expected, same || found, keep, bad)

def scan(groups: J.Json, expected: J.Json) -> Scan:
  match groups:
    case J.Arr{items}: inspect(items, J.stable(expected), False{}, [], False{})
    case _: Invalid{}

def put(hooks: J.Json, event: String, groups: +List<J.Json>) -> J.Json:
  match groups:
    case Nil{}: J.del(hooks, event)
    case items: J.set(hooks, event, J.Arr{items})

def merge(
  result: Scan, +action: String, +event: String, expected: J.Json,
  +hooks: J.Json, installed: Bool, changed: Bool
) -> Plan:
  match result:
    case Invalid{}:
      Conflict{"Invalid or conflicting Adderall hook for " ++ event}
    case Scanned{+found, +rest}:
      +add = String.eq(action, "install") && Bool.not(found)
      +change = add || (String.eq(action, "uninstall") && found)
      groups = Bool.pick(+List<J.Json>, add, List.append(&2, J.Json, rest, [expected]), rest)
      next = Bool.pick(J.Json, change, put(hooks, event, groups), hooks)
      Planned{installed && found, changed || change, next}

def step(prior: Plan, +event: String, cmd: String, action: String) -> Plan:
  match prior:
    case Conflict{err}: Conflict{err}
    case Planned{installed, changed, +hooks}:
      +expected = group(event, cmd)
      groups = Bool.pick(J.Json, J.has(hooks, event), J.get(hooks, event), J.Arr{[]})
      merge(scan(groups, expected), action, event, expected, hooks, installed, changed)

def fold(events: +List<String>, +cmd: String, +action: String, prior: Plan) -> Plan:
  match events:
    case Nil{}: prior
    case event <> rest: fold(rest, cmd, action, step(prior, event, cmd, action))

def writeHooks(config: J.Json, hooks: J.Json) -> J.Json:
  match hooks:
    case J.Obj{Nil{}}: J.del(config, "hooks")
    case value: J.set(config, "hooks", value)

def finish(result: Plan, config: J.Json) -> Plan:
  match result:
    case Conflict{err}: Conflict{err}
    case Planned{ok, False{}, _}: Planned{ok, False{}, config}
    case Planned{ok, True{}, hooks}: Planned{ok, True{}, writeHooks(config, hooks)}

def plan(+config: J.Json, binary: String, +client: String, +action: String) -> Plan:
  +hooks = Bool.pick(J.Json, J.has(config, "hooks"), J.get(config, "hooks"), J.Obj{[]})
  claude = String.eq(client, "claude")
  extra = Bool.pick(+List<String>, claude, ["PostToolUseFailure"], [])
  events = List.append(&2, String, ["UserPromptSubmit", "PreToolUse", "PostToolUse", "Stop", "SessionEnd"], extra)
  known = String.eq(client, "codex") || String.eq(client, "claude")
  validAction = String.eq(action, "install") || String.eq(action, "uninstall") || String.eq(action, "status")
  ready = isObject(config) && isObject(hooks) && known && validAction
  start = Bool.pick(Plan, ready, Planned{True{}, False{}, hooks}, Conflict{"Invalid hook configuration"})
  finish(fold(events, command(binary, client), action, start), config)
