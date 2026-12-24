"""Driver for object_argument.k: the hints and the `&` marks of a call that writes
its object as the first argument.

    python3 object_argument.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402
from smoke import pos, tokens  # noqa: E402

MAIN = """class V {
    pub var n: i32

    fn V(self, n: i32) {
        self.n = n
    }

    fn put(self, width: i32, height: i32) -> i32 = self.n + width + height
    fn <...Ts> aim(self, to: *i32, ...more: Ts) -> i32 = self.n + *to
}

fn <...Ts> through(v: *V, p: *i32, ...xs: Ts) -> i32 {
    return V::aim(*v, &*p, xs...)
}

fn main() -> i32 {
    var v = V(1)
    var x = 2
    var a = v.put(3, 4)
    var b = V::put(v, 5, 6)
    var c = V::aim(v, &x, 7)
    return a + b + c + through(&v, &x, 8)
}
"""

base = tempfile.mkdtemp(prefix="kals-object-argument-")
try:
    os.makedirs(os.path.join(base, "src"))
    with open(os.path.join(base, "src", "main.k"), "w") as f:
        f.write(MAIN)
    with open(os.path.join(base, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "src/main.k", "args": ["-I", "src"] } ] }\n')

    c = Client(sys.argv[2], base)
    c.start()
    c.open("src/main.k")

    hints = c.request("textDocument/inlayHint", {"textDocument": {"uri": c.uri("src/main.k")}, "range": {}})
    for what, call in (("dot", "v.put("), ("named", "V::put("), ("pack", "V::aim(v, &x")):
        line = pos(MAIN, call)[0]
        at = sorted((h["position"]["character"], h["label"]) for h in hints
                    if h["position"]["line"] == line and h["label"].endswith(":"))
        text = MAIN.split("\n")[line]
        print(what, " ".join(label + text[ch] for ch, label in at))

    marks = {(l, ch): sorted(m) for l, ch, _, _, m in tokens(c, "src/main.k", MAIN)}
    for what, call, off in (("mapped &", "V::aim(v, &x", 10), ("expanded &", "V::aim(*v, &*p", 11)):
        print(what, " ".join(marks.get(pos(MAIN, call, off), ["none"])))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(base, ignore_errors=True)
