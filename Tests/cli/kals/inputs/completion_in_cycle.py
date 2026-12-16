"""Driver for completion_in_cycle.k: a completion in a file of an import
cycle, asked of the live worker (the index path is off). How many files the
worker re-checked for the ask is read from its own step lines
(KAIRO_LIVE_DEBUG): a step of one file prints none.

    python3 completion_in_cycle.py <Analyzer/Dev> <kals>
"""
import os
import re
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

LEFT = """import right::{
    lend,
    till,
}

pub class Purse {
    priv var coins: i32 = 1
    pub var label: i32 = 2

    pub fn Purse(self) = default

    pub fn count(self) -> i32 {
%s
        return self.coins
    }
}
"""
RIGHT = """import left::Purse

pub struct Till {
    pub var drawer: i32 = 3
    pub var notes: i32 = 4
}

pub fn till() -> Till {
    return Till{}
}

pub fn lend() -> Purse {
    return Purse()
}
"""
MAIN = """import left::Purse
import right::lend

fn main() -> i32 {
    var p = lend()
    return p.count() - 1
}
"""



def session(args, asks):
    root = os.path.realpath(tempfile.mkdtemp(prefix="kals-cycle-"))
    try:
        files = {"left.k": LEFT % "", "right.k": RIGHT, "main.k": MAIN,
                 "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": [%s] } ] }\n' % args}
        for name, text in files.items():
            with open(os.path.join(root, name), "w") as f:
                f.write(text)
        c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1", "KAIRO_LIVE_DEBUG": "1"})
        # The diagnostics of each edit are a check of the whole cycle too: not
        # until well after the list they would be counted with.
        c.start(options={"indexCompletion": False, "debounceMs": 5000})
        c.open("main.k")
        c.open("left.k")
        print("settled:", "yes" if c.settle() else "no")
        lines = files["left.k"].split("\n")
        line = lines.index("    pub fn count(self) -> i32 {") + 1
        for k, (what, typed, want) in enumerate(asks):
            lines[line] = typed
            c.change("left.k", k + 2, "\n".join(lines))
            start, seen = len(c.notes), len(c.stderr)
            r = c.request("textDocument/completion", c.at("left.k", line, len(typed)), timeout=300)
            c.pump(0.3)
            how = [n["params"].get("how") for n in c.notes[start:] if n["method"] == "$/kals/completed"]
            cycle = any(re.search(r"one step of \d+ files", x) for x in c.stderr[seen:])
            labels = {i["label"] for i in (r if isinstance(r, list) else r["items"])}
            print(what, "how:", how, "whole cycle:", "yes" if cycle else "no", "has:", sorted(labels & want))
        print("clean shutdown:", "yes" if c.stop() == 0 else "no")
    finally:
        shutil.rmtree(root, ignore_errors=True)


OTHER = ("other file's value", "        till().", {"drawer", "notes"})
OWN = ("own type", "        self.", {"coins", "label", "count"})
# lend()'s type is the Purse right.k was checked against, not the one of the
# text being completed: its private member is this class's own.
THROUGH = ("own type through the cycle", "        lend().", {"coins", "label", "count"})
session('"-A", "R058W"', [OTHER, OWN, THROUGH])
# The warning about the cycle is no reason to compile the graph for a list.
session("", [OTHER, OWN])
