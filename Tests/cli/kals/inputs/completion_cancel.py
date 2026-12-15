"""Driver for completion_cancel.k: completions cancelled while the live worker
has yet to answer them (KALS_DEBUG_INDEX_DELAY_MS keeps it busy with an edit).

    python3 completion_cancel.py <Analyzer/Dev> <kals>
"""
import glob
import os
import queue
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

TEXT = """class Meter {
    pub var ticks: i32 = 0
    pub var loads: i32 = 0

    pub fn Meter(self) = default
}

class Lamp {
    pub var glow: i32 = 0

    pub fn Lamp(self) = default
}

fn main() -> i32 {
    var m = Meter()
    var l = Lamp()
    return m.ticks + l.glow
}
"""
ROW = TEXT.split("\n").index("    return m.ticks + l.glow")
TICKS = len("    return m.ti")
GLOW = len("    return m.ticks + l.")


def cancelled(c, col):
    """Asks at column `col` and takes it back: the answer's error code."""
    c.id += 1
    me = c.id
    c.send({"jsonrpc": "2.0", "id": me, "method": "textDocument/completion", "params": c.at("main.k", ROW, col)})
    c.notify("$/cancelRequest", {"id": me})
    end = time.time() + 120
    while time.time() < end:
        try:
            m = c.q.get(timeout=0.1)
        except queue.Empty:
            continue
        if m is None:
            return "server exited"
        if "method" in m:
            if "id" in m:
                c.answer(m)
            c.notes.append(m)
        elif m.get("id") == me:
            return m.get("error", {}).get("code", "answered")
    return "no answer"


def ask(c, col):
    start = len(c.notes)
    r = c.request("textDocument/completion", c.at("main.k", ROW, col), timeout=120)
    c.pump(0.2)
    how = [n["params"].get("how") for n in c.notes[start:] if n["method"] == "$/kals/completed"]
    labels = {i["label"] for i in (r if isinstance(r, list) else r["items"])}
    return how, sorted(labels & {"ticks", "loads", "glow"})


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-cancel-"))
try:
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n')
    with open(os.path.join(root, "main.k"), "w") as f:
        f.write(TEXT)
    tmp = os.path.join(root, "tmp")
    os.mkdir(tmp)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "KALS_DEBUG_INDEX_DELAY_MS": "3000", "TMPDIR": tmp})
    c.start(options={"indexCompletion": False, "debounceMs": 20})
    c.open("main.k")
    print("settled:", "yes" if c.settle() else "no")

    def busy(version):
        # The worker has the edit, and waits before it looks at anything.
        c.change("main.k", version, TEXT + "// %d\n" % version)
        c.pump(1)

    busy(2)
    print("cancelled:", cancelled(c, TICKS))
    print("then another place:", *ask(c, GLOW))
    c.settle(10)
    trace = "".join(open(p).read() for p in glob.glob(os.path.join(tmp, "kals*", "trace.log")))
    print("sent:", trace.count("live completion sent"), "dropped:", trace.count("live completion dropped"),
          "done:", trace.count("live completion done"))
    busy(3)
    print("cancelled:", cancelled(c, TICKS))
    print("then the same word:", *ask(c, TICKS + 1))
    busy(4)
    print("cancelled:", cancelled(c, TICKS))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
