"""Driver for live_loose_file.k: w.k is opened under a project that has no
entry. KALS_DEBUG_INDEX_DELAY_MS makes each run slow, which is what gives a
loose file its worker; what analysed an edit is read from `$/kals/analysed`.

    python3 live_loose_file.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

LIB = """pub class R {
    pub var a: i32 = 1
}
"""
# Its error names the member that w.k's first extension of G declares
GAP = """pub class G {
    pub var a: i32 = 1

    pub fn twice(self) -> i32 {
        return self.half() * 2
    }
}
"""
TEXT = """import gap::*
import lib::*

extend R {
    pub fn half(self) -> i32 {
        return self.a + 1
    }
}

fn main() -> i32 {
    return R().half()
}
"""
BROKEN = TEXT.replace("self.a + 1", "self.b + 1")


def analysed(c, start):
    return [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]


def errors(c):
    return sorted((d["range"]["start"]["line"], d["message"]) for d in c.diagnostics("w.k") or [])


def session(live, body):
    root = os.path.realpath(tempfile.mkdtemp(prefix="kals-loose-"))
    try:
        for name, text in {"w.k": TEXT, "lib.k": LIB, "gap.k": GAP, "kairo_compile.json": '{ "version": 1, "entries": [] }\n'}.items():
            with open(os.path.join(root, name), "w") as f:
                f.write(text)
        c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": live, "KALS_DEBUG_INDEX_DELAY_MS": "1200"})
        c.start(options={"debounceMs": 0})
        c.open("w.k")
        c.settle()
        return body(c)
    finally:
        shutil.rmtree(root, ignore_errors=True)


version = 1


def edit(c, text):
    """Edits w.k and returns what the server said of the runs that followed."""
    global version
    version += 1
    start = len(c.notes)
    c.change("w.k", version, text)
    c.settle()
    return analysed(c, start)


def said(runs):
    last = runs[-1]
    return "%s, %d file%s" % (last.get("mode", "process"), last.get("rechecked", 0), "" if last.get("rechecked") == 1 else "s")


def workers(c):
    out = subprocess.run(["pgrep", "-P", str(c.p.pid), "-f", "index-server"], capture_output=True, text=True).stdout
    return out.split()


def whole(c):
    edit(c, BROKEN)
    c.stop()
    return errors(c)


def live(c):
    print("first run:", analysed(c, 0)[-1].get("mode", "process"))
    edit(c, TEXT + "\n")  # the worker's own first check
    print("extension body:", said(edit(c, TEXT.replace("self.a + 1", "self.a + 2"))))
    print("broken body:", said(edit(c, BROKEN)))
    print("same errors as a whole check:", "yes" if errors(c) and errors(c) == session("0", whole) else "no")
    print("mended body:", said(edit(c, TEXT)))
    runs = edit(c, TEXT + "\nextend G {\n    pub fn half(self) -> i32 {\n        return self.a\n    }\n}\n")
    modes = [r.get("mode") for r in runs]
    print("whole check due:", "refresh with files pending, then full" if modes == ["refresh", "full"] and runs[0]["pending"] > 0
          else modes)
    c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri("w.k")}})
    end = time.time() + 20
    while time.time() < end and workers(c):
        c.pump(0.1)
    print("worker after the close:", "still there" if workers(c) else "none")
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")


session("1", live)
