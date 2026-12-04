"""Driver for cxx_completion_memo.k: a C++ member list is asked again at
each letter of the word after it (a cut list is `isIncomplete`), and every
such ask is of the same marked buffer, so it is answered from the last
compiler answer (`how` memo) instead of another re-check of the file. The
memo answer is the fresh one, cut and ordered for the new prefix, with the
new range. A change the marked buffer does not show (another buffer, a file
on disk) is not answered from it. Asked of the live worker (index path on)
and of a process per request.

    python3 cxx_completion_memo.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

HEAD = 'ffi "c++" import "vector"\nffi "c++" import "string"\n\n'
BODY = ("fn main() -> i32 {\n"
        "    var v: cxx::std::vector<i32> = cxx::std::vector<i32>()\n"
        "    v.push_back(1)\n"
        "%s\n"
        "    return 0\n"
        "}\n")
LINE = 6  # the line of %s
M = "main.k"


def text(line, extra=""):
    return HEAD + extra + BODY % line


class Session:
    def __init__(self, root, name, live):
        self.name, self.ver = name, 1
        self.c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1" if live else "0"})
        self.c.start(options={"indexCompletion": live})
        self.c.open(M, text("v.size()"))
        if live:
            print(name, "settled:", "yes" if self.c.settle() else "no")

    def ask(self, typed, extra="", line=LINE):
        self.ver += 1
        self.c.change(M, self.ver, text(typed, extra))
        start = len(self.c.notes)
        r = self.c.request("textDocument/completion", self.c.at(M, line, len(typed)), timeout=300)
        self.c.pump(0.3)
        items = r if isinstance(r, list) else (r or {}).get("items", [])
        done = [n["params"] for n in self.c.notes[start:] if n["method"] == "$/kals/completed"]
        how = done[-1].get("how") if done else None
        ranges = {(i["textEdit"]["range"]["start"]["character"], i["textEdit"]["range"]["end"]["character"])
                  for i in items if "textEdit" in i}
        # the order the editor shows: by sortText, then label
        labels = [i["label"] for i in sorted(items, key=lambda i: (i.get("sortText", i["label"]), i["label"]))]
        return how, labels, (r or {}).get("isIncomplete") if isinstance(r, dict) else None, ranges

    def stop(self):
        print(self.name, "clean shutdown:", "yes" if self.c.stop() == 0 else "no")


def show(name, what, how, labels, inc, ranges, want, word):
    print(name, what, "how:", how)
    print(name, what, "has:", sorted(set(want) & set(labels)))
    if inc:
        # a cut list holds the names the word starts first
        head = [x for x in labels if x.startswith(word)]
        print(name, what, "prefix first:", "yes" if head and labels[:len(head)] == head else "no")
    print(name, what, "cut:", inc)
    print(name, what, "ranges:", sorted(ranges))


def namespace(s, name):
    # The word typed first, fresh; the empty word and the word again are
    # the same marked buffer.
    how, fresh, inc, rg = s.ask("    cxx::std::ve")
    print(name, "fresh ve how:", how, "cut:", inc, "has vector:", "vector" in fresh)
    how, labels, inc, rg = s.ask("    cxx::std::")
    print(name, "empty word how:", how, "count:", len(labels), "cut:", inc, "ranges:", sorted(rg))
    how, labels, inc, rg = s.ask("    cxx::std::ve")
    print(name, "ve again how:", how, "same as fresh:", "yes" if labels == fresh else "no", "ranges:", sorted(rg))
    how, labels, inc, rg = s.ask("    cxx::std::str")
    show(name, "str", how, labels, inc, rg, ["string", "strong_ordering"], "str")


def members(s, name, root):
    how, labels, inc, rg = s.ask("    v.")
    print(name, "v. how:", how, "has:", sorted({"push_back", "size"} & set(labels)))
    how, labels, inc, rg = s.ask("    v.pu")
    show(name, "v.pu", how, labels, inc, rg, ["push_back", "pop_back"], "pu")
    # A line added above: another marked buffer.
    how, labels, inc, rg = s.ask("    v.pu", extra="// above\n", line=LINE + 1)
    print(name, "edited above how:", how, "has push_back:", "push_back" in labels)
    # Another buffer changed: not from the memo.
    how, labels, inc, rg = s.ask("    v.pu")
    print(name, "back how:", how)
    s.c.open("other.k", "fn other() -> i32 { return 1 }\n")
    s.c.change("other.k", 2, "fn other() -> i32 { return 2 }\n")
    how, labels, inc, rg = s.ask("    v.pu")
    print(name, "other buffer changed how:", how, "has push_back:", "push_back" in labels)
    how, labels, inc, rg = s.ask("    v.pu")
    print(name, "asked again how:", how)
    # A file on disk changed: not from the memo.
    with open(os.path.join(root, "disk.k"), "w") as f:
        f.write("fn disk() -> i32 { return 3 }\n")
    s.c.notify("workspace/didChangeWatchedFiles", {"changes": [{"uri": s.c.uri("disk.k"), "type": 1}]})
    how, labels, inc, rg = s.ask("    v.pu")
    print(name, "disk changed how:", how, "has push_back:", "push_back" in labels)


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-cxxmemo-"))
try:
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n')
    with open(os.path.join(root, M), "w") as f:
        f.write(text("v.size()"))
    for name, live in (("live", True), ("run", False)):
        s = Session(root, name, live)
        namespace(s, name)
        members(s, name, root)
        s.stop()
finally:
    shutil.rmtree(root, ignore_errors=True)
