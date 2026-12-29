"""live_path_import_order.py <kals> <Analyzer/Dev>: w.k names the types of m.k by
their path and imports only x.k, which m.k imports too. An edit of x.k checks both
again, and w.k has to come after m.k; main.k, checked alone after it, compares the
type w.k returns with the one it names itself.
"""
import os
import shutil
import sys
import tempfile

KALS, DEV = sys.argv[1:3]
sys.path.insert(0, DEV)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lsp_client import Client
from run_count import quiet

FILES = {
    "x.k": "pub struct X { pub var n: i32 }\n",
    "m.k": "import self::x\n\npub enum Kind derives u8 { A, B }\n\npub fn kind() -> Kind { return Kind::B }\n\n"
           "pub fn wrap(n: i32) -> x::X { return x::X{n: n} }\n",
    "w.k": "import self::x\n\npub fn mine() -> self::m::Kind { return self::m::kind() }\n\n"
           "pub fn both(a: x::X) -> i32 { return a.n }\n",
    "main.k": "import self::w\n\nfn take(k: self::m::Kind) -> i32 { return if (k == self::m::Kind::B) => 1 else => 2 }\n\n"
              "fn main() -> i32 { return take(w::mine()) }\n",
}

root = tempfile.mkdtemp(prefix="path-order-")
tmp = os.path.join(root, "tmp")
os.mkdir(tmp)
for name, text in FILES.items():
    with open(os.path.join(root, name), "w") as f:
        f.write(text)
with open(os.path.join(root, "kairo_compile.json"), "w") as f:
    f.write('{"version": 1, "entries": [{"entry": "main.k", "args": []}]}')

c = Client(KALS, root, env={"KALS_LIVE_CHECK": "1", "TMPDIR": tmp, "KAIRO_OBJECT_STORE": os.path.join(root, "store")})
seen = 0


def told(what):
    """The kind of every check since the last call, and the errors that stand."""
    global seen
    quiet(c, tmp, seen, seconds=300, many=99)
    runs = [n["params"] for n in c.notes if n["method"] == "$/kals/analysed"][seen:]
    seen += len(runs)
    stand = {}
    for n in c.notes:
        if n["method"] == "textDocument/publishDiagnostics":
            stand[os.path.basename(n["params"]["uri"])] = [
                d["message"] for d in n["params"]["diagnostics"] if d.get("severity") == 1]
    kinds = sorted({p.get("mode", "process") for p in runs})
    print(f"{what}: {', '.join(kinds)}; errors: {[m for ms in stand.values() for m in ms] or 'none'}", flush=True)


try:
    c.start({"debounceMs": 0})
    for name in ("main.k", "w.k", "x.k"):
        c.open(name)
    told("first check")
    version = 2
    for name in ("x.k", "main.k", "x.k", "main.k"):
        c.change(name, version, FILES[name] + "\n// a line\n" * version)
        version += 1
        told(f"edit of {name}")
finally:
    c.stop()
    shutil.rmtree(root, ignore_errors=True)
