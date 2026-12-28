"""Driver for macro_completion_before_check.k: a macro's name typed before an
invocation that is there, completed while the file's first check has not
landed. Each session asks right after didOpen, inside the debounce, and
KALS_DEBUG_LAUNCH_FAIL refuses every check after it, so only the
completion's own run can answer.

    python3 macro_completion_before_check.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

BASE = "pub macro mbc_deep!() { 1 }\npriv macro mbc_hidden!() { 2 }\n"
HEAD = "import self::base::*\n\nmacro mbc_own!() { 3 }\n\n"

# name -> the text; the cursor sits after `mbc_` of the `mbc_!` in it
CASES = {
    "call": HEAD + "fn main() -> i32 {\n    mbc_!()\n    return 0\n}\n",
    "nested": HEAD + "fn main() -> i32 {\n    return 1 + mbc_!(a => b, +)\n}\n",
    "lines": HEAD + "fn main() -> i32 {\n    mbc_!{\n        a b\n    }\n    return 0\n}\n",
    "no arguments": HEAD + "fn main() -> i32 {\n    mbc_!\n    return 0\n}\n",
    "file level": HEAD + "mbc_!{ a b }\n\nfn main() -> i32 { return 0 }\n",
}


def session(root, name, text):
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "0", "KALS_DEBUG_LAUNCH_FAIL": "index=1000"})
    c.start(options={"indexCompletion": False, "debounceMs": 5000})
    c.open("use.k", text)
    before = text[:text.index("mbc_!") + len("mbc_")]
    line, col = before.count("\n"), len(before) - before.rfind("\n") - 1
    r = c.request("textDocument/completion", c.at("use.k", line, col), timeout=120)
    c.pump(0.2)
    items = r if isinstance(r, list) else (r or {}).get("items", [])
    how = [n["params"].get("how") for n in c.notes if n["method"] == "$/kals/completed"]
    checked = any(n["method"] == "$/kals/analysed" for n in c.notes)
    labels = {i["label"] for i in items}
    own = next((i for i in items if i["label"] == "mbc_own!"), {}).get("textEdit", {})
    end = own.get("range", {}).get("end", {}).get("character", 0)
    print(name, "answered by:", how, "checked:", "yes" if checked else "no")
    print(name, "macros:", sorted(x for x in labels if x.startswith("mbc_")))
    print(name, "functions:", "yes" if "main" in labels else "no")
    print(name, "inserts:", own.get("newText"), "over the !:", "yes" if end == col + 1 else "no")
    print(name, "clean shutdown:", "yes" if c.stop() == 0 else "no")


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-mbc-"))
try:
    with open(os.path.join(root, "base.k"), "w") as f:
        f.write(BASE)
    with open(os.path.join(root, "kairo_compile.json"), "w") as f:
        f.write('{ "version": 1, "entries": [ { "entry": "use.k", "args": [] } ] }\n')
    for name, text in CASES.items():
        with open(os.path.join(root, "use.k"), "w") as f:
            f.write(text)
        session(root, name, text)
finally:
    shutil.rmtree(root, ignore_errors=True)
