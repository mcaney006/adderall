import Base

# Numbers retain their original spelling, including precision and exponents.
type Json is Data:
  Obj{fields: +List<Field>}
  Arr{items: +List<Json>}
  Str{value: String}
  Num{raw: String}
  Flag{value: Bool}
  Null{}

type Field is Data:
  Field{key: String, value: Json}

def str(value: Json) -> String:
  match value:
    case Str{s}: s
    case _: ""

def lookup(xs: +List<Field>, +key: String, found: +Maybe<Json>) -> +Maybe<Json>:
  match xs:
    case Nil{}: found
    case Field{k, v} <> rest:
      lookup(rest, key, Bool.pick(+Maybe<Json>, String.eq(k, key), Some{v}, found))

def find(value: Json, key: String) -> +Maybe<Json>:
  match value:
    case Obj{fields}: lookup(fields, key, None{})
    case _: None{}

def get(value: Json, key: String) -> Json:
  Maybe.default(&2, Json, find(value, key), Null{})

def has(value: Json, key: String) -> Bool:
  Maybe.is_some(&2, Json, find(value, key))

def keyOf(field: Field) -> String:
  Field{k, _} = field
  k

def without(xs: +List<Field>, +key: String, acc: +List<Field>) -> +List<Field>:
  match xs:
    case Nil{}: List.reverse(&2, Field, acc)
    case +f <> rest:
      keep = List.filter.put(Field, f, acc, Bool.not(String.eq(keyOf(f), key)))
      without(rest, key, keep)

def del(value: Json, +key: String) -> Json:
  match value:
    case Obj{fields}:
      Obj{without(fields, key, [])}
    case other: other

def fields(value: Json) -> +List<Field>:
  match value:
    case Obj{xs}: xs
    case _: []

def set(value: Json, +key: String, item: Json) -> Json:
  Obj{Field{key, item} <> fields(del(value, key))}

def space(c: Char) -> Bool:
  match c:
    case ' ': True{}
    case '\r': True{}
    case '\n': True{}
    case '\t': True{}
    case _: False{}

def escape(c: Char, control: Bool) -> String:
  match c control:
    case '"' _: "\\\""
    case '\\' _: "\\\\"
    case Chr{code} True{}: "\\u00" ++ String.drop(U32.hex((256 + code : U32)), 1n)
    case ch False{}: SCon{ch, ""}

def quote.go(s: String, acc: String) -> String:
  match s:
    case SNil{}: String.reverse(SCon{'"', acc})
    case SCon{+c, rest}:
      piece = escape(c, (Char.to_u32(c) < 32 : U32))
      quote.go(rest, String.reverse.go(piece, acc))

def quote(s: String) -> String:
  quote.go(s, "\"")

# Prepend each encoded sibling to the suffix, so a wide array uses constant stack.
def join(items: +List<String>, suffix: String, sep: String) -> String:
  match items:
    case Nil{}: suffix
    case h <> t: join(t, h ++ sep ++ suffix, ",")

def ordered(items: +List<String>, tree: +Map<Unit>) -> +List<String>:
  match items:
    case Nil{}: List.reverse(&2, String, Map.keys(&2, Unit, tree))
    case h <> t: ordered(t, Map.set(&2, Unit, tree, h, Unit{}))

def order(items: +List<String>, sorted: Bool) -> +List<String>:
  match sorted:
    case True{}: ordered(items, Map.new(&2, Unit))
    case False{}: items

def encode(value: Json, +sorted: Bool, acc: +List<String>) -> String:
  match value:
    case Null{}: "null"
    case Flag{b}: Bool.pick(String, b, "true", "false")
    case Num{raw}: raw
    case Str{s}: quote(s)
    case Arr{Nil{}}: "[" ++ join(acc, "]", "")
    case Arr{x <> xs}: encode(Arr{xs}, sorted, encode(x, sorted, []) <> acc)
    case Obj{Nil{}}: "{" ++ join(order(acc, sorted), "}", "")
    case Obj{Field{k, v} <> xs}:
      pair = quote(k) ++ ":" ++ encode(v, sorted, [])
      encode(Obj{xs}, sorted, pair <> acc)

def show(value: Json) -> String:
  encode(value, False{}, [])

def stable(value: Json) -> String:
  encode(value, True{}, [])

# Validate the grammar without converting a number to a machine float.
type Number is Data:
  Begin{}
  Sign{}
  LeadingZero{}
  Whole{}
  Point{}
  Fraction{}
  Power{}
  PowerSign{}
  Exponent{}
  Invalid{}

def digit(phase: Number, zero: Bool) -> Number:
  match phase:
    case Begin{}: Bool.pick(Number, zero, LeadingZero{}, Whole{})
    case Sign{}: Bool.pick(Number, zero, LeadingZero{}, Whole{})
    case Whole{}: Whole{}
    case Point{}: Fraction{}
    case Fraction{}: Fraction{}
    case Power{}: Exponent{}
    case PowerSign{}: Exponent{}
    case Exponent{}: Exponent{}
    case _: Invalid{}

def complete(phase: Number) -> Bool:
  match phase:
    case Whole{}: True{}
    case LeadingZero{}: True{}
    case Fraction{}: True{}
    case Exponent{}: True{}
    case _: False{}

def marker(c: Char, phase: Number) -> Number:
  match c phase:
    case '-' Begin{}: Sign{}
    case '-' Power{}: PowerSign{}
    case '+' Power{}: PowerSign{}
    case '.' LeadingZero{}: Point{}
    case '.' Whole{}: Point{}
    case 'e' LeadingZero{}: Power{}
    case 'e' Whole{}: Power{}
    case 'e' Fraction{}: Power{}
    case _ _: Invalid{}

def next(phase: Number, +c: Char, isDigit: Bool) -> Number:
  match isDigit:
    case True{}: digit(phase, Char.is_eq(c, '0'))
    case False{}: marker(Char.to_lower(c), phase)

def number(text: String, phase: Number) -> Bool:
  match text:
    case SNil{}: complete(phase)
    case SCon{+c, rest}:
      number(rest, next(phase, c, Char.is_digit(c)))

# A frame holds the siblings read so far, newest first.
type Frame is Data:
  Root{}
  Element{outer: Frame, items: +List<Json>}
  Property{outer: Frame, fields: +List<Field>}
  Member{outer: Frame, fields: +List<Field>, key: String}

type State is Data:
  Value{frame: Frame}
  ArrayStart{outer: Frame}
  ObjectKey{outer: Frame, fields: +List<Field>, first: Bool}
  Colon{frame: Frame}
  After{frame: Frame, value: Json}
  Bare{frame: Frame, acc: String}
  Quoted{frame: Frame, acc: String}
  Escape{frame: Frame, acc: String}
  Hex{frame: Frame, acc: String, high: U32, code: U32, left: Nat}
  PairSlash{frame: Frame, acc: String, high: U32}
  PairU{frame: Frame, acc: String, high: U32}
  Bad{}

def room(depth: Nat, frame: Frame) -> Bool:
  match depth frame:
    case 0n _: False{}
    case _ Root{}: True{}
    case 1n+d Element{outer, _}: room(d, outer)
    case 1n+d Member{outer, _, _}: room(d, outer)
    case _ _: False{}

def closeString(frame: Frame, s: String) -> State:
  match frame:
    case Property{outer, fs}: Colon{Member{outer, fs, s}}
    case other: After{other, Str{s}}

def unescape(c: Char, f: Frame, acc: String) -> State:
  match c:
    case '"': Quoted{f, SCon{'"', acc}}
    case '\\': Quoted{f, SCon{'\\', acc}}
    case '/': Quoted{f, SCon{'/', acc}}
    case 'b': Quoted{f, SCon{Chr{8}, acc}}
    case 'f': Quoted{f, SCon{Chr{12}, acc}}
    case 'n': Quoted{f, SCon{'\n', acc}}
    case 'r': Quoted{f, SCon{'\r', acc}}
    case 't': Quoted{f, SCon{'\t', acc}}
    case 'u': Hex{f, acc, 0, 0, 3n}
    case _: Bad{}

def inRange(+x: U32, lo: U32, hi: U32) -> Bool:
  (x >= lo : U32) && (x <= hi : U32)

def nibble(+x: U32) -> U32:
  Bool.pick(U32, inRange(x, 48, 57), (x - 48 : U32),
    Bool.pick(U32, inRange(x, 97, 102), (x - 87 : U32), 16))

def unicode(f: Frame, acc: String, +high: U32, +code: U32, pair: Bool, hi: Bool, lo: Bool) -> State:
  match pair hi lo:
    case False{} False{} False{}: Quoted{f, SCon{Chr{code}, acc}}
    case False{} True{} _: PairSlash{f, acc, code}
    case True{} _ True{}:
      cp = (65536 + (high - 55296) * 1024 + code - 56320 : U32)
      Quoted{f, SCon{Chr{cp}, acc}}
    case _ _ _: Bad{}

def hexStep(f: Frame, acc: String, +high: U32, +code: U32, left: Nat, valid: Bool) -> State:
  match left valid:
    case _ False{}: Bad{}
    case 1n+n True{}: Hex{f, acc, high, code, n}
    case 0n True{}:
      unicode(f, acc, high, code, U32.is_ne(high, 0),
        inRange(code, 55296, 56319), inRange(code, 56320, 57343))

def start(c: Char, +f: Frame) -> State:
  match c:
    case '{': Bool.pick(State, room(64n, f), ObjectKey{f, [], True{}}, Bad{})
    case '[': Bool.pick(State, room(64n, f), ArrayStart{f}, Bad{})
    case '"': Quoted{f, ""}
    case ch: Bare{f, SCon{ch, ""}}

# Reject ambiguous settings before an edit could silently drop one of two values.
def remember(key: String, probe: +Map<Unit> & Bool) -> +Map<Unit> & Bool:
  (seen, hit) = probe
  (Map.set(&2, Unit, seen, key, Unit{}), hit)

def unique(xs: +List<Field>, probe: +Map<Unit> & Bool) -> Bool:
  match xs probe:
    case _ Tuple{_, True{}}: False{}
    case Nil{} _: True{}
    case Field{+key, _} <> rest Tuple{seen, False{}}:
      unique(rest, remember(key, Map.has(&2, Unit, seen, key)))

def closeObject(outer: Frame, +fields: +List<Field>) -> State:
  ok = unique(fields, (Map.new(&2, Unit), False{}))
  Bool.pick(State, ok, After{outer, Obj{List.reverse(&2, Field, fields)}}, Bad{})

def after(c: Char, f: Frame, v: Json) -> State:
  match c f:
    case ',' Element{outer, xs}: Value{Element{outer, v <> xs}}
    case ',' Member{outer, fs, k}: ObjectKey{outer, Field{k, v} <> fs, False{}}
    case ']' Element{outer, xs}: After{outer, Arr{List.reverse(&2, Json, v <> xs)}}
    case '}' Member{outer, fs, k}: closeObject(outer, Field{k, v} <> fs)
    case _ _: Bad{}

def outside(blank: Bool, state: State, c: Char) -> State:
  match blank:
    case True{}: state
    case False{}:
      match state c:
        case Value{f} ch: start(ch, f)
        case ArrayStart{outer} ']': After{outer, Arr{[]}}
        case ArrayStart{outer} ch: start(ch, Element{outer, []})
        case ObjectKey{outer, _, True{}} '}': After{outer, Obj{[]}}
        case ObjectKey{outer, fs, _} '"': Quoted{Property{outer, fs}, ""}
        case Colon{f} ':': Value{f}
        case After{f, v} ch: after(ch, f, v)
        case _ _: Bad{}

def atom(f: Frame, +s: String, isTrue: Bool, isFalse: Bool, isNull: Bool) -> State:
  match isTrue isFalse isNull:
    case True{} _ _: After{f, Flag{True{}}}
    case _ True{} _: After{f, Flag{False{}}}
    case _ _ True{}: After{f, Null{}}
    case _ _ _: Bool.pick(State, number(s, Begin{}), After{f, Num{s}}, Bad{})

def delimiter(c: Char) -> Bool:
  match c:
    case ',': True{}
    case '}': True{}
    case ']': True{}
    case ch: space(ch)

def bare(f: Frame, acc: String, +c: Char, end: Bool) -> State:
  match end:
    case False{}: Bare{f, SCon{c, acc}}
    case True{}:
      +s = String.reverse(acc)
      v = atom(f, s, String.eq(s, "true"), String.eq(s, "false"), String.eq(s, "null"))
      outside(space(c), v, c)

def step(state: State, c: Char) -> State:
  match state c:
    case Quoted{f, acc} '"': closeString(f, String.reverse(acc))
    case Quoted{f, acc} '\\': Escape{f, acc}
    case Quoted{f, acc} Chr{+x}:
      Bool.pick(State, (x < 32 : U32), Bad{}, Quoted{f, SCon{Chr{x}, acc}})
    case Escape{f, acc} ch: unescape(ch, f, acc)
    case PairSlash{f, acc, hi} '\\': PairU{f, acc, hi}
    case PairSlash{_, _, _} _: Bad{}
    case PairU{f, acc, hi} 'u': Hex{f, acc, hi, 0, 3n}
    case PairU{_, _, _} _: Bad{}
    case Hex{f, acc, hi, code, left} ch:
      +d = nibble(Char.to_u32(Char.to_lower(ch)))
      hexStep(f, acc, hi, (code * 16 + d : U32), left, (d < 16 : U32))
    case Bare{f, acc} +ch: bare(f, acc, ch, delimiter(ch))
    case other +ch: outside(space(ch), other, ch)

def finish(state: State) -> +Maybe<Json>:
  match state:
    case After{Root{}, v}: Some{v}
    case _: None{}

def scan(text: String, state: State) -> +Maybe<Json>:
  match text:
    case SNil{}: finish(step(state, ' '))
    case SCon{c, rest}: scan(rest, step(state, c))

def parse(text: String) -> +Maybe<Json>:
  scan(text, Value{Root{}})
