"""Driver for drawn_rows_stay.k: code lenses and inlay hints while a buffer is
typed into and its runs are slow. Requests are raw: an error is a failure, not
a reason to ask again.

    python3 drawn_rows_stay.py <Analyzer/Dev> <kals> <KALS_LIVE_CHECK> <typing|limit|counts>
"""
import os
import queue
import shutil
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

WORK = """pub fn healthy(x: i32) -> i32 {
    var h = x + 1
    return h
}

pub fn typing(x: i32) -> i32 {
    var t = x * 2
    var u = t + 1
    return u
}

pub fn below(x: i32) -> i32 {
    var w = healthy(x)
    return w
}
"""
MAIN = "import work::below\n\nfn main() -> i32 {\n    var m = below(1)\n    return m\n}\n"
FILES = {"main.k": MAIN, "work.k": WORK,
         "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "."] } ] }\n'}
LENS, HINT = "textDocument/codeLens", "textDocument/inlayHint"


class Rows:
    """The requests in flight, sent without waiting as an editor sends them."""

    def __init__(self, c, rel):
        self.c, self.doc, self.open, self.got = c, {"textDocument": {"uri": c.uri(rel)}}, {}, []

    def runs(self):
        return sum(n["method"] == "$/kals/analysed" for n in self.c.notes)

    def ask(self, what):
        whole = {"start": {"line": 0, "character": 0}, "end": {"line": 999, "character": 0}}
        for method in (LENS, HINT):
            self.c.id += 1
            self.open[self.c.id] = (what, method, time.time())
            self.c.send({"jsonrpc": "2.0", "id": self.c.id, "method": method,
                         "params": dict(self.doc, range=whole) if method == HINT else self.doc})

    def read(self, seconds, until_done=False):
        end = time.time() + seconds
        while time.time() < end and (self.open or not until_done):
            try:
                m = self.c.q.get(timeout=0.02)
            except queue.Empty:
                continue
            if m is None:
                raise RuntimeError("server exited")
            if "method" in m:
                if "id" in m:
                    self.c.answer(m)
                self.c.notes.append(m)
            elif m.get("id") in self.open:
                what, method, since = self.open.pop(m["id"])
                self.got.append((what, method, m.get("error") or m.get("result"), (time.time() - since, self.runs())))


def labels(method, rows):
    """What the rows say, without their places."""
    if method == LENS:
        return sorted(r["command"]["title"] for r in rows)
    return sorted(r["label"] for r in rows)


def lens_lines(rows, text):
    """The lines the lenses are on, by the text there."""
    lines = text.split("\n")
    return [lines[r["range"]["start"]["line"]].strip()[:12] for r in rows]


def verdict(name, rows, first):
    bad = []
    for what, method, r, _ in rows.got:
        if not isinstance(r, list):
            bad.append((what, method, "error", r))
            continue
        left = labels(method, r)
        lost = [x for x in first[method] if x not in left or left.remove(x)]
        if lost:
            bad.append((what, method, "lost", lost))
    print("%s: %d answers, %d open, %s" % (name, len(rows.got), len(rows.open), "nothing lost" if not bad else bad[:6]))
    rows.got.clear()


how, root = sys.argv[4], os.path.realpath(tempfile.mkdtemp(prefix="kals-drawn-"))
try:
    for name, text in FILES.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    # Longer than SLOW_RUN_MS; for `limit`, than DRAWN_PARK_LIMIT_MS too
    delay = "13000" if how == "limit" else "1500"
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": sys.argv[3], "KALS_DEBUG_INDEX_DELAY_MS": delay})
    c.start({"debounceMs": 50, "liveCheck": sys.argv[3] == "1"},
            capabilities={"workspace": {"codeLens": {"refreshSupport": True}}})
    c.open("main.k", MAIN)
    c.open("work.k", WORK)
    rows = Rows(c, "work.k")
    rows.ask("open")
    rows.read(60, until_done=True)
    first = {method: labels(method, r) for _, method, r, _ in rows.got}
    print("open: %d lenses, %d hints" % (len(first[LENS]), len(first[HINT])))
    rows.got.clear()
    version = 1

    def edit(text, what, pause=0.15, rel="work.k"):
        global version
        version += 1
        c.change(rel, version, text)
        if rel == "work.k":
            rows.ask(what)
        rows.read(pause)

    def refreshes():
        return sum(n["method"] == "workspace/codeLens/refresh" for n in c.notes)

    if how == "typing":
        # A space at a line end, a new line, a comment typed out, a line gone
        text = WORK
        for n in range(20):
            if n < 5:
                text = text.replace("return u" + " " * n, "return u" + " " * (n + 1))
            elif n < 9:
                text = text.replace("    var u", "\n    var u")
            elif n < 16:
                text = text.replace("    var u", "    // typed\n    var u") if n == 9 else text.replace("// typed", "// typed on")
            else:
                text = text.replace("\n\n    // typed", "\n    // typed")
            edit(text, n)
        rows.read(60, until_done=True)
        verdict("20 quick edits", rows, first)
        print("errors shown:", len(c.diagnostics("work.k") or []))
        # The signature of a function, half typed
        half = text.replace("typing(x: i32)", "typing(x: i32, ")
        edit(half, "half")
        rows.read(60, until_done=True)
        print("half a signature:", [lens_lines(r, half) for _, m, r, _ in rows.got if m == LENS and isinstance(r, list)])
        verdict("half a signature", rows, first)
        edit(text, "whole")
        rows.read(60, until_done=True)
        verdict("whole again", rows, first)
    elif how == "limit":
        # No run lands before the wait is over: the rows of the last index, on
        # the buffer's lines, with the lens of a line that was typed into
        text = "// new\n" + WORK
        before = rows.runs()
        edit(text, "line")
        rows.read(60, until_done=True)
        waits = [w for _, _, _, w in rows.got]
        print("waited for the limit and not for the run:", all(w > 8 and n == before for w, n in waits) or waits)
        print("a line above:", [lens_lines(r, text) for _, m, r, _ in rows.got if m == LENS and isinstance(r, list)])
        verdict("a line above", rows, first)
    else:
        # A use that comes in another file changes a count here
        c.barrier()
        n = refreshes()
        edit(MAIN.replace("below(1)", "below(1) + 1"), "same", rel="main.k")
        c.settle()
        print("a run that changes no count asks for no refresh:", refreshes() == n)
        edit(MAIN.replace("below(1)", "below(1) + below(2)"), "more", rel="main.k")
        c.settle()
        print("one that does asks for one:", refreshes() == n + 1)
        rows.ask("after")
        rows.read(60, until_done=True)
        print("and the count is new:", [labels(m, r) for _, m, r, _ in rows.got if m == LENS])
        edit(WORK.replace("x + 1", "x + 2"), "own")
        rows.read(60, until_done=True)
        c.barrier()
        print("an edit of the file itself asks for none:", refreshes() == n + 1)
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
