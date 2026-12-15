"""Driver for primitive_receiver_completion.k: the members of a value of a
primitive, asked with the index path on (no compile) and off (the compiler's
own list), which are the same.

    python3 primitive_receiver.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

TEXT = """pub class Meter {
    pub var ticks: usize = 0
    pub var loads: [f64]

    pub fn Meter(self) = default

    pub fn level(const self) -> f64 {
        return 0.5
    }

    pub fn same(const self, a: i32) -> i32 {
        return a
    }

    pub fn same(const self, a: f64) -> f64 {
        return a
    }
}

fn count_of(m: *const Meter) -> usize {
    return m->ticks
}

fn main() -> i32 {
    var m = Meter()
%s
    return 0
}
"""
ASKS = [
    ("a call's result", ["    count_of(&m)."]),
    ("a local typed since", ["    var n = count_of(&m)", "    n."]),
    ("a literal's local", ["    var n = 7", "    n."]),
    ("a field", ["    m.ticks."]),
    ("a float method's result", ["    m.level()."]),
    ("an element", ["    m.loads[0]."]),
    ("a float local", ["    var x = m.level()", "    x."]),
    ("a written float", ["    var x: f64 = 1.0", "    x."]),
    ("overloads that differ", ["    m.same(1)."]),
]

root = os.path.realpath(tempfile.mkdtemp(prefix="kals-prim-"))
try:
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n')
    with open(os.path.join(root, "main.k"), "w") as f:
        f.write(TEXT % "")
    for index in (True, False):
        c = Client(sys.argv[2], root)
        c.start(options={"indexCompletion": index})
        c.open("main.k", TEXT % "")
        print("index" if index else "compiler", "settled:", "yes" if c.settle() else "no")
        for k, (what, lines) in enumerate(ASKS):
            text = TEXT % "\n".join(lines)
            c.change("main.k", k + 2, text)
            row = (TEXT % "@").split("\n").index("@") + len(lines) - 1
            start = len(c.notes)
            r = c.request("textDocument/completion", c.at("main.k", row, len(lines[-1])), timeout=300)
            c.pump(0.2)
            how = [n["params"].get("how") for n in c.notes[start:] if n["method"] == "$/kals/completed"]
            labels = {i["label"] for i in (r if isinstance(r, list) else r["items"])}
            print(" ", what + ":", "index" if how == ["index"] else "compiler",
                  "sqrt" if "sqrt" in labels else "no sqrt", "MAX" if "MAX" in labels else "no MAX")
        print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
