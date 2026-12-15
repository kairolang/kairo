"""Driver for stale_hierarchy.k: call and type hierarchies asked on a buffer
that does not parse, so the index is of its last text that did. Every
position is shown as what the BUFFER has there.

    python3 stale_hierarchy.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

TEXT = """fn low(v: i32) -> i32 {
    return v
}

fn mid() -> i32 {
    var x = low(1)
    return low(x)
}

fn main() -> i32 {
    return mid() + low(2)
}

class Base {
    pub var a: i32 = 0
}

class Derived derives Base {
    pub var b: i32 = 0
}
"""
BROKEN = TEXT.replace("    var x = low(1)\n", "    var x = low(1 + ;\n    var junk = ) ;\n")


def at(needle):
    before = BROKEN[:BROKEN.index(needle)]
    return before.count("\n"), len(before) - (before.rfind("\n") + 1)


def shown(r):
    s, e = r["start"], r["end"]
    line = BROKEN.split("\n")[s["line"]]
    return "%s in '%s'" % (line[s["character"]:e["character"]], line.strip())


def items(r):
    return [i["name"] + ": " + shown(i["selectionRange"]) for i in (r or [])]


def calls(r, end):
    return sorted("%s: %s, at %s" % (x[end]["name"], shown(x[end]["selectionRange"]),
                                     [shown(q) for q in x["fromRanges"]]) for x in (r or []))


for live in ("0", "1"):
    root = os.path.realpath(tempfile.mkdtemp(prefix="kals-hier-"))
    try:
        with open(os.path.join(root, "kairo_compile.json"), "w") as f:
            f.write('{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n')
        with open(os.path.join(root, "main.k"), "w") as f:
            f.write(TEXT)
        c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": live})
        c.start()
        c.open("main.k")
        c.settle()
        c.change("main.k", 2, BROKEN)
        print("live" if live == "1" else "runs", "settled:", "yes" if c.settle() else "no")

        def prepare(kind, needle):
            return c.request("textDocument/prepare%sHierarchy" % kind, c.at("main.k", *at(needle)))

        low = prepare("Call", "low(2)")
        print("low:", items(low))
        for x in calls(c.request("callHierarchy/incomingCalls", {"item": low[0]}) if low else None, "from"):
            print("  from", x)
        mid = prepare("Call", "mid() + ")
        print("mid:", items(mid))
        for x in calls(c.request("callHierarchy/outgoingCalls", {"item": mid[0]}) if mid else None, "to"):
            print("  to", x)
        print("on the broken line:", prepare("Call", "low(1"))
        sub = prepare("Type", "Derived")
        print("Derived:", items(sub))
        sup = c.request("typeHierarchy/supertypes", {"item": sub[0]}) if sub else None
        print("  supertypes", items(sup))
        print("  and back", items(c.request("typeHierarchy/subtypes", {"item": sup[0]}) if sup else None))
        r = c.request("textDocument/rename", dict(c.at("main.k", *at("mid() + ")), newName="middle"))
        print("rename:", r["__error__"] if r else r)
        print("clean shutdown:", "yes" if c.stop() == 0 else "no")
    finally:
        shutil.rmtree(root, ignore_errors=True)
