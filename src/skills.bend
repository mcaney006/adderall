import Base
import ./fs.bend as F

# Only upgrade complete pairs from previous releases. Claude has no UI file.
def release(md: String, ui: String, codex: Bool, skill: String, yaml: String) -> Bool:
  String.eq(md, skill) && (Bool.not(codex) || String.eq(ui, yaml))

def known(+md: String, +ui: String, +codex: Bool) -> Bool:
  v1 = release(md, ui, codex,
    "ad1d1b10e2462e6030291878475ec4026c54ebb5bdf4fbb4901658b5967c5495",
    "2dd84e23ac214257fa38806a661951c350373ee91412cb48bb5f162210aef4de")
  v1patch = release(md, ui, codex,
    "3f42c35511d4aa38b65b6b1ed3dbdd9769b77718f90858329b15f90b37e61ec3",
    "5e837255bce8861d2ca41dd60afcf6792282a622d01ede2211516a01e759f955")
  v2 = release(md, ui, codex,
    "26488e17dda6ec13c5036f69bec3214a242ac34a55f17b298a3103fcbb1a01f5",
    "5038458bf053f26f113d6017d09b843102ab03d3570b84c30e76969536af5726")
  v1 || v1patch || v2

# Stop at unsafe parents before probing any path beneath them.
def directories(xs: +List<String>, valid: Bool, dirs: +List<F.Change>) -> IO(+Maybe<+List<F.Change>>):
  match xs valid:
    case _ False{}: IO.pure(+Maybe<+List<F.Change>>, None{})
    case Nil{} _: IO.pure(+Maybe<+List<F.Change>>, Some{List.reverse(&2, F.Change, dirs)})
    case +path <> rest _:
      do IO<+Maybe<+List<F.Change>>>:
        +kind : String <- F.fs("kind", path, "", "")
        +new : Bool = String.eq(kind, "missing")
        directories(rest, new || String.eq(kind, "dir"), List.filter.put(F.Change, F.Mkdir{path}, dirs, new))

def metadata(+dir: String, codex: Bool) -> IO(String):
  match codex:
    case False{}: IO.pure(String, "")
    case True{}:
      do IO<String>:
        kind : String <- F.fs("kind", dir, "", "")
        count : String <- Bool.pick(IO(String), String.eq(kind, "dir"),
          F.fs("count", dir, "", ""), IO.pure(String, ""))
        Bool.pick(IO(String), String.eq(count, "1"),
          F.fs("digest", dir ++ "/openai.yaml", "", ""), IO.pure(String, ""))

type Version is Data:
  Missing{}
  Installed{}
  Outdated{}
  Different{}

def version(new: Bool, complete: Bool, current: Bool, previous: Bool) -> Version:
  match new complete current previous:
    case True{} _ _ _: Missing{}
    case _ True{} True{} _: Installed{}
    case _ True{} _ True{}: Outdated{}
    case _ _ _ _: Different{}

def plan(
  version: Version, install: Bool, remove: Bool, client: String, +dir: String, codex: Bool,
  +dirs: +List<F.Change>, md: String, ui: String, before: String, prior: String
) -> F.Target:
  match version install remove:
    case Different{} False{} False{}: F.TargetReady{client, "different", []}
    case Different{} _ _: F.Problem{"Local edits found at " ++ dir}
    case Installed{} _ True{}:
      tail = Bool.pick(+List<F.Change>, codex,
        [F.Remove{dir ++ "/agents/openai.yaml", prior}, F.Rmdir{dir ++ "/agents"}, F.Rmdir{dir}],
        [F.Rmdir{dir}])
      F.TargetReady{client, "installed", F.Remove{dir ++ "/SKILL.md", before} <> tail}
    case Installed{} _ _: F.TargetReady{client, "installed", []}
    case Outdated{} _ True{}: F.Problem{"Another version is installed at " ++ dir}
    case Outdated{} False{} _: F.TargetReady{client, "outdated", []}
    case Missing{} False{} _: F.TargetReady{client, "missing", []}
    case _ True{} _:
      +new = Bool.not(List.is_empty(&2, F.Change, dirs))
      yaml = {F.Put{dir ++ "/agents/openai.yaml", ui, prior} : F.Change}
      extra = List.filter.put(F.Change, F.Mkdir{dir ++ "/agents"}, [yaml], new)
      files = Bool.pick(+List<F.Change>, codex, extra, [])
      changes = List.append(&2, F.Change, dirs, F.Put{dir ++ "/SKILL.md", md, before} <> files)
      F.TargetReady{client, Bool.pick(String, new, "missing", "outdated"), changes}

def inspect(dirs: +Maybe<+List<F.Change>>, +dir: String, +client: String, +action: String,
            +md: String, +ui: String, valid: Bool) -> IO(F.Target):
  match dirs valid:
    case None{} _: IO.pure(F.Target, F.Problem{"Unsafe path to " ++ dir})
    case _ False{}: IO.pure(F.Target, F.Problem{"Missing or invalid skill files"})
    case Some{+xs} True{}:
      +codex = String.eq(client, "codex")
      do IO<F.Target>:
        count : String <- F.fs("count", dir, "", "")
        +before : String <- F.fs("digest", dir ++ "/SKILL.md", "", "")
        +prior : String <- metadata(dir ++ "/agents", codex)
        expected : String <- F.fs("sha", "", md, "")
        yaml : String <- Bool.pick(IO(String), codex, F.fs("sha", "", ui, ""), IO.pure(String, ""))
        files : Bool = Bool.not(String.is_empty(before) || (codex && String.is_empty(prior)))
        complete : Bool = files && String.eq(count, Bool.pick(String, codex, "2", "1"))
        current : Bool = String.eq(before, expected) && String.eq(prior, yaml)
        new : Bool = Bool.not(List.is_empty(&2, F.Change, xs))
        v : Version = version(new, complete, current, known(before, prior, codex))
        return plan(v, String.eq(action, "install"), String.eq(action, "uninstall"),
          client, dir, codex, xs, md, ui, before, prior)

def header(lines: +List<String>) -> Bool:
  match lines:
    case a <> b <> c <> d <> _:
      name = String.eq(String.trim_end(b), "name: adderall")
      description = String.starts_with(String.trim_end(c), "description: ")
      markers = String.eq(String.trim_end(a), "---") && String.eq(String.trim_end(d), "---")
      name && description && markers
    case _: False{}

def skill(base: String, +root: String, +client: String, action: String) -> IO(F.Target):
  +codex = String.eq(client, "codex")
  +parent = base ++ Bool.pick(String, codex, "/.agents", "/.claude")
  +dir = parent ++ "/skills/adderall"
  do IO<F.Target>:
    +md : String <- F.fs("read", root ++ "/skills/adderall/SKILL.md", "", "")
    +ui : String <- Bool.pick(IO(String), codex,
      F.fs("read", root ++ "/skills/adderall/agents/openai.yaml", "", ""), IO.pure(String, ""))
    dirs : +Maybe<+List<F.Change>> <- directories([parent, parent ++ "/skills", dir], True{}, [])
    valid : Bool = header(String.lines(md))
    inspect(dirs, dir, client, action, md, ui, valid && (Bool.not(codex) || Bool.not(String.is_empty(ui))))
