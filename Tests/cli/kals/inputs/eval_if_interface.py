"""Driver for eval_if_interface.k: kals sees the requirements an `eval if`
in an interface body keeps. A conformer missing the taken branch's
requirement gets SC162E, one that has it gets nothing, and the interface's
hover lists the taken requirement and not the untaken one.

    python3 eval_if_interface.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

HEAD = ("interface Named {\n"
        "    fn id(self) -> i32\n"
        "    eval if true {\n"
        "        fn name(self) -> i32\n"
        "    } else {\n"
        "        fn gone(self) -> i32\n"
        "    }\n"
        "}\n"
        "\n")
MISSING = HEAD + ("class C impl Named {\n"
                  "    fn id(self) -> i32 { return 1 }\n"
                  "}\n")
FITS = HEAD + ("class C impl Named {\n"
               "    fn id(self) -> i32 { return 1 }\n"
               "    fn name(self) -> i32 { return 2 }\n"
               "}\n")


def codes(c):
    return sorted(str(d.get("code", "")) for d in (c.diagnostics("iface.k") or []))


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-evalif-"))
try:
    with open(os.path.join(root, "iface.k"), "w") as f:
        f.write(MISSING)
    c = Client(sys.argv[2], root)
    c.start()
    c.open("iface.k", MISSING)
    print("analysed:", "yes" if c.settle() else "no")
    print("missing:", codes(c))
    c.change("iface.k", 2, FITS)
    print("analysed again:", "yes" if c.settle() else "no")
    print("fits:", codes(c))
    h = c.request("textDocument/hover", c.at("iface.k", 0, 12))
    v = (h or {}).get("contents", {})
    v = v.get("value", "") if isinstance(v, dict) else str(v)
    print("hover:", " | ".join(x.strip() for x in v.splitlines() if x.strip() and x.strip() != "```kairo"
                                and x.strip() != "```"))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
