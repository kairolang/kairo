"""Drivers for the disk_*.k tests here: files that change on disk while no
editor has them open, or while one does.

    python3 disk_changes.py <Analyzer/Dev> <kals> <a mode: see the last line>
"""
import glob
import os
import shutil
import sys
import tempfile
import threading
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

FILES = 100
# Longer than the server waits between two looks at the disk, with the quiet
# time after it and a run on a loaded machine.
NOTICED = 60
# Long enough for a run that must not come.
QUIET = 6

ONE = "pub fn one() -> i32 {\n    return 1\n}\n"
TWO = "pub fn two() -> i32 {\n    return 2\n}\n"
MAIN = "import util\n\nfn main() -> i32 {\n    return util::one()\n}\n"


def yes(b):
    return "yes" if b else "no"


class Project:
    def __init__(self, files, entry="main.k", capabilities=None, env=None):
        self.base = tempfile.mkdtemp(prefix="kals-disk-")
        self.root = os.path.realpath(self.base)
        self.put("kairo_compile.json", '{ "version": 1, "entries": [ { "entry": "%s", "args": [] } ] }\n' % entry)
        for rel, text in files.items():
            self.put(rel, text)
        self.c = Client(sys.argv[2], self.root, env=env)
        self.asked = []
        answer = self.c.answer
        self.c.answer = lambda m: (self.asked.append(m), answer(m))
        self.c.start({"debounceMs": 150}, capabilities=capabilities)

    def put(self, rel, text):
        path = os.path.join(self.root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        # LF on every host: the disk has the bytes the buffers send
        with open(path, "w", newline="\n") as f:
            f.write(text)

    def codes(self, rel):
        return sorted({d["code"] for d in self.c.diagnostics(rel) or []})

    def until(self, cond, timeout=NOTICED):
        end = time.time() + timeout
        while time.time() < end:
            if cond():
                self.c.barrier()
                return True
            self.c.pump(0.1)
        return False

    def rest(self):
        """Pumps until nothing has run for a while; the note it began at."""
        for _ in range(6):
            at = len(self.c.notes)
            self.c.pump(QUIET)
            if self.runs(at) == 0:
                break
        return at

    def runs(self, start):
        """The runs since note `start`: a live worker's slices share the
        revision of the request they belong to."""
        return len({n["params"]["revision"] for n in self.c.notes[start:] if n["method"] == "$/kals/analysed"})

    def changed(self, rel, kind=2):
        self.c.notify("workspace/didChangeWatchedFiles", {"changes": [{"uri": self.c.uri(rel), "type": kind}]})

    def shut(self, rel):
        self.c.notify("textDocument/didClose", {"textDocument": {"uri": self.c.uri(rel)}})

    def close(self):
        print("clean shutdown:", yes(self.c.stop() == 0))
        shutil.rmtree(self.base, ignore_errors=True)


def changes():
    p = Project({"main.k": MAIN, "util.k": ONE})
    p.c.open("main.k")
    p.c.settle()
    print("first check clean:", yes(p.codes("main.k") == []))
    p.put("util.k", TWO)
    print("a closed file changed, its importer has errors:", yes(p.until(lambda: p.codes("main.k") != [])))
    p.put("util.k", ONE)
    print("changed back, clean:", yes(p.until(lambda: p.codes("main.k") == [])))
    p.c.pump(QUIET)

    at = len(p.c.notes)
    p.put("util.k", ONE)
    p.c.pump(QUIET)
    print("the same content written again, runs:", p.runs(at))

    os.remove(os.path.join(p.root, "util.k"))
    print("the file removed: R011E:", yes(p.until(lambda: p.codes("main.k") == ["R011E"])))
    p.put("util.k", ONE)
    print("the file made again, clean:", yes(p.until(lambda: p.codes("main.k") == [])))

    # No directory of the path exists when the import fails, and the file is
    # saved from a buffer: until a run finds it, the disk's text counts.
    deep = MAIN.replace("util", "kit::deep").replace("kit::deep::one", "deep::one")
    p.c.change("main.k", 2, deep)
    print("an import of no file: R011E:", yes(p.until(lambda: p.codes("main.k") == ["R011E"])))
    p.c.open("kit/deep.k", ONE)
    p.put("kit/deep.k", ONE)
    print("its file made, clean:", yes(p.until(lambda: p.codes("main.k") == [])))
    p.close()

    names = ["part%d" % i for i in range(FILES)]
    files = {n + ".k": "pub fn %s_v() -> i32 {\n    return 1\n}\n" % n for n in names}
    files["main.k"] = "".join("import %s\n" % n for n in names) + "\nfn main() -> i32 {\n    return %s\n}\n" % (
        " + ".join("%s::%s_v()" % (n, n) for n in names))
    p = Project(files)
    p.c.open("main.k")
    p.c.settle()
    print("%d files, clean:" % FILES, yes(p.codes("main.k") == []))
    at = len(p.c.notes)
    for n in names:
        p.put(n + ".k", files[n + ".k"].replace("_v", "_w"))
    print("all changed, the importer has errors:", yes(p.until(lambda: p.codes("main.k") != [])))
    p.c.pump(QUIET)
    print("runs:", p.runs(at))
    p.close()


def flood(p, rels, gap):
    """Sends an event for each of `rels` in turn, one every `gap` seconds, on
    a thread of its own until the function it returns is called."""
    done = threading.Event()
    lock = threading.Lock()
    send = p.c.send

    def locked(obj):
        with lock:
            send(obj)

    def loop():
        i = 0
        while not done.wait(gap):
            p.changed(rels[i % len(rels)], 1 if i < len(rels) else 2)
            i += 1

    p.c.send = locked
    t = threading.Thread(target=loop)
    t.start()

    def stop():
        done.set()
        t.join()
    return stop


def events():
    p = Project({"main.k": MAIN, "util.k": ONE},
                capabilities={"workspace": {"didChangeWatchedFiles": {"dynamicRegistration": True}}})
    p.c.open("main.k")
    p.c.settle()
    globs = {w["globPattern"] for m in p.asked if m["method"] == "client/registerCapability"
             for r in m["params"]["registrations"] for w in r["registerOptions"]["watchers"]}
    print("asks for Kairo files:", yes("**/*.k" in globs), "project files:", yes("**/kairo_compile.json" in globs))

    # Another checkout under the project, as a build directory holds them.
    others = ["build/wt/a/x%d.k" % i for i in range(20)] + ["build/wt/a/y.cc"]
    theirs = ["build/wt/a/kairo_compile.json", "build/wt/a/compile_commands.json"]
    for rel in others + theirs:
        p.put(rel, ONE)
    at = len(p.c.notes)
    for rel in theirs:
        p.changed(rel, 1)
    p.c.pump(QUIET)
    print("another checkout's project files, runs:", p.runs(at))
    at = len(p.c.notes)
    for gap in (0.02, 0.1):
        stop = flood(p, others, gap)
        p.c.pump(2)
        print("events for files no entry reads, one in %d ms, runs:" % (gap * 1000), p.runs(at))
        bad = p.codes("main.k") == []
        p.c.change("main.k", at + 2, MAIN.replace("one()", "none()") if bad else MAIN)
        print("an edit made meanwhile is checked:", yes(p.until(lambda: (p.codes("main.k") != []) == bad)))
        stop()
        p.c.settle(5)
        at = len(p.c.notes)

    p.put("util.k", TWO)
    p.changed("util.k")
    print("an event for a file that changed, the importer has errors:", yes(p.until(lambda: p.codes("main.k") != [])))
    p.c.pump(QUIET)
    at = len(p.c.notes)
    p.put("util.k", TWO)
    p.changed("util.k")
    p.c.pump(QUIET)
    print("an event for the same content, runs:", p.runs(at))
    p.put("kairo_compile.json", '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-I", "build"] } ] }\n')
    print("the project file changed with no event, checked again:", yes(p.until(lambda: p.runs(at) > 0)))
    p.close()


def rewritten():
    p = Project({"main.k": MAIN, "util.k": ONE})
    t0 = time.time()
    p.c.open("main.k")
    p.c.settle()
    run = time.time() - t0
    at, end, i = len(p.c.notes), time.time() + 24, 0
    while time.time() < end:
        i += 1
        p.put("util.k", ONE + "// %d\n" % i)
        p.changed("util.k")
        p.c.pump(1)
    n = p.runs(at)
    # Three at once, then one in 5 s at the most.
    print("rewritten every second for 24 s: checked:", yes(n >= 1), "at most 8 times:", yes(n <= 8), "(%d)" % n)
    at = len(p.c.notes)
    p.c.change("main.k", 2, MAIN.replace("one()", "none()"))
    # Less than the shortest rest, and what the machine needs for the run in
    # flight and its own.
    print("an edit does not wait:", yes(p.until(lambda: p.codes("main.k") != [], 4 + 3 * run)))
    p.close()


def buffers():
    p = Project({"main.k": MAIN, "util.k": ONE})
    p.c.open("main.k")
    p.c.settle()
    # Each file is made only after the runs that its buffer starts have ended.
    os.remove(os.path.join(p.root, "util.k"))
    print("the file removed: R011E:", yes(p.until(lambda: p.codes("main.k") == ["R011E"])))
    p.c.open("util.k", ONE)
    p.c.settle()
    p.c.pump(QUIET)
    p.put("util.k", ONE)
    print("made again under an open buffer, clean:", yes(p.until(lambda: p.codes("main.k") == [])))

    kit = MAIN.replace("util", "kit::%s").replace("kit::%s::one", "%s::one")
    p.c.change("main.k", 2, kit % ("deep", "deep"))
    print("an import of no file: R011E:", yes(p.until(lambda: p.codes("main.k") == ["R011E"])))
    p.c.open("kit/deep.k", ONE)
    p.c.settle()
    p.c.pump(QUIET)
    p.put("kit/deep.k", ONE)
    print("made after its buffer was checked, clean:", yes(p.until(lambda: p.codes("main.k") == [])))

    p.c.change("main.k", 3, kit % ("brief", "brief"))
    print("another import of no file: R011E:", yes(p.until(lambda: p.codes("main.k") == ["R011E"])))
    p.c.open("kit/brief.k", ONE)
    p.put("kit/brief.k", ONE)
    p.changed("kit/brief.k", 1)
    p.shut("kit/brief.k")
    print("made, reported and closed at once, clean:", yes(p.until(lambda: p.codes("main.k") == [])))

    at = p.rest()
    p.put("kit/deep.k", ONE)
    p.changed("kit/deep.k")
    p.c.pump(QUIET)
    print("an open file saved as it is, runs:", p.runs(at))
    p.close()


def project():
    # A run lasts longer than the time between two writes.
    p = Project({"main.k": MAIN, "lib/util.k": ONE}, env={"KALS_DEBUG_INDEX_DELAY_MS": "3000"})
    text = '{ "version": 1, "entries": [ { "entry": "main.k", "args": [%s] } ] }\n'
    began = time.time()
    p.c.open("main.k")
    p.c.settle()
    run = time.time() - began
    print("the import is in no root: R011E:", yes(p.codes("main.k") == ["R011E"]))
    at, end, i = len(p.c.notes), time.time() + NOTICED, 0
    while p.runs(at) == 0 and time.time() < end:
        i += 1
        p.put("kairo_compile.json", text % ('"-I", "none%d"' % i))
        p.changed("kairo_compile.json")
        p.c.pump(1)
    print("the project file rewritten every second, a run ends:", yes(p.runs(at) > 0))
    p.put("kairo_compile.json", text % '"-I", "lib"')
    p.changed("kairo_compile.json")
    # The rest is in proportion to the run before it.
    print("its last text is the one checked, clean:", yes(p.until(lambda: p.codes("main.k") == [], NOTICED + 20 * run)))
    p.close()


def joined():
    # The file is made in a root the project spells as one word.
    p = Project({"main.k": MAIN, "lib/other.k": ONE,
                 "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": ["-Ilib"] } ] }\n'})
    p.c.open("main.k")
    p.c.settle()
    print("an import of no file: R011E:", yes(p.codes("main.k") == ["R011E"]))
    p.put("lib/util.k", ONE)
    print("its file made, clean:", yes(p.until(lambda: p.codes("main.k") == [])))
    p.close()


def opened():
    p = Project({"main.k": MAIN, "util.k": ONE})
    p.c.open("main.k")
    p.c.settle()
    at = p.rest()
    p.c.open("util.k", ONE)
    p.c.pump(QUIET)
    print("opened as it was read, runs:", p.runs(at))
    p.shut("util.k")
    p.rest()
    # As a branch is switched and the file is clicked on: the server has not
    # looked, and the report comes after the buffer. Tried again when this
    # process was held up in between, long enough for the server to look twice.
    for _ in range(10):
        at, began = len(p.c.notes), time.time()
        p.put("util.k", TWO)
        p.c.open("util.k", TWO)
        if time.time() - began < 0.2:
            break
        p.shut("util.k")
        p.put("util.k", ONE)
        p.until(lambda: p.codes("main.k") == [])
        p.rest()
    p.changed("util.k")
    print("changed on disk and opened at once, its importer has errors:", yes(p.until(lambda: p.codes("main.k") != [])))
    p.c.pump(QUIET)
    print("runs:", p.runs(at))
    p.close()


def rename():
    # Slow runs: while one goes a request is answered from the index before it.
    p = Project({"main.k": MAIN, "util.k": ONE}, env={"KALS_DEBUG_INDEX_DELAY_MS": "2500"})
    p.c.open("main.k")
    p.c.settle()

    def lines():
        """The lines a rename of `one` edits per file, or None: refused."""
        r = p.c.request("textDocument/rename", dict(p.c.at("main.k", 3, 17), newName="uno"), timeout=NOTICED)
        if not r or "__error__" in r:
            return None
        return {os.path.basename(u): [e["range"]["start"]["line"] for e in es] for u, es in r["changes"].items()}

    def follow(what, line):
        """Asks from the write on until the edits are at `line`."""
        want, seen, end = {"main.k": [3], "util.k": [line]}, [], time.time() + NOTICED
        while time.time() < end and want not in seen:
            seen.append(lines())
            p.c.pump(0.1)
        print("%s: no edit at an old line:" % what, yes(all(s in (None, want) for s in seen)),
              "renamed in the end:", yes(want in seen))

    follow("as it was read", 0)
    p.put("util.k", "// a line\n" + ONE)
    follow("a closed file changed", 1)
    p.c.pump(QUIET)
    # Closed with an edit that was never saved: the disk's text is another.
    p.c.open("util.k", "// a line\n" + ONE)
    p.c.change("util.k", 2, "// a line\n// and one\n" + ONE)
    follow("an open file edited", 2)
    p.shut("util.k")
    follow("closed unsaved", 1)
    p.close()


def first():
    # The first run reads every file and then checks them, which takes a while:
    # there are many, and util.k is one that has been read when a file is checked.
    names = ["part%d" % i for i in range(60)]
    body = "".join("pub fn %%s_%d(v: i32) -> i32 {\n    var a = v * %d\n    return a + 1\n}\n" % (i, i) for i in range(60))
    files = {n + ".k": body.replace("%s", n) for n in names}
    files["main.k"] = "".join("import %s\n" % n for n in names) + MAIN
    files["util.k"] = ONE
    tmp = tempfile.mkdtemp(prefix="kals-disk-tmp-")
    p = Project(files, env={"TMPDIR": tmp})
    p.c.open("main.k")

    def checking():
        for path in glob.glob(os.path.join(tmp, "kals*", "*.prog")):
            with open(path) as f:
                if f.read().strip() not in ("", "0"):
                    return True
        return False

    end = time.time() + NOTICED
    while not checking() and time.time() < end:
        time.sleep(0.002)
    p.put("util.k", TWO)
    p.c.open("util.k", TWO)
    print("the first run was going:", yes(p.runs(0) == 0))
    print("changed and opened during it, the importer has errors:", yes(p.until(lambda: p.codes("main.k") != [])))
    p.rest()
    at = len(p.c.notes)
    p.c.pump(QUIET)
    print("and then, runs:", p.runs(at))
    p.close()
    shutil.rmtree(tmp, ignore_errors=True)


{
    "changes": changes, "events": events, "rewritten": rewritten, "buffers": buffers, "project": project,
    "joined": joined, "opened": opened, "rename": rename, "first": first,
}[sys.argv[3]]()
