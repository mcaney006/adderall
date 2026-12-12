import Base

# Host effects only. Policy and change planning live in Bend.
def fs(op: String, path: String, data: String, expected: String) -> IO(String):
  import "./host.c"

type Change is Data:
  Put{path: String, data: String, before: String}
  Remove{path: String, before: String}
  Mkdir{path: String}
  Rmdir{path: String}
  Copy{path: String, source: String, before: String}

type Target is Data:
  TargetReady{label: String, state: String, changes: +List<Change>}
  Problem{message: String}
