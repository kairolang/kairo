"""Driver for name_list_cap.k: the list at a bare name in a file that imports
more names than one list sends.

    python3 name_list_cap.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

MANY = "".join("pub fn item_%d() -> i32 { return %d }\n" % (k, k) for k in range(700)) + "pub fn zeta_last() -> i32 { return 0 }\n"
MAIN = """import many::*

fn own_name() -> i32 {
    return 1
}

fn main() -> i32 {
    var local_name = own_name()
%s
    return local_name
}
"""

root = os.path.realpath(tempfile.mkdtemp(prefix="kals-names-"))
try:
    for name, text in (("many.k", MANY), ("main.k", MAIN % ""),
                       ("kairo_compile.json", '{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n')):
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    c = Client(sys.argv[2], root)
    c.start()
    c.open("main.k", MAIN % "")
    print("settled:", "yes" if c.settle() else "no")
    row = MAIN.split("\n").index("%s")
    for k, typed in enumerate(["", "z", "ZL", "item_69"]):
        c.change("main.k", k + 2, MAIN % ("    " + typed))
        r = c.request("textDocument/completion", c.at("main.k", row, 4 + len(typed)))
        labels = [i["label"] for i in r["items"]]
        print("'%s':" % typed, "cut" if r["isIncomplete"] else "whole", "over 500" if len(labels) > 500 else "at most 500",
              "own:", "local_name" in labels and "own_name" in labels,
              "zeta_last:", "zeta_last" in labels,
              "item_69*:", sum(x.startswith("item_69") for x in labels))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
