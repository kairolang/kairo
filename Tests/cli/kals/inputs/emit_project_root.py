"""Driver for emit_project_root.k: what kals knows of a module a file imports by its
short name, with a project folder nested in another
project opened as the workspace.

    python3 emit_project_root.py <Analyzer/Dev> <kals> <folder>
"""
import os
import sys

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

c = Client(sys.argv[2], os.path.realpath(sys.argv[3]))
c.start({"debounceMs": 50})
c.open("main.k")
c.settle()
# The "middle" of `middle::one()`
hover = c.request("textDocument/hover", c.at("main.k", 3, 12))
value = ((hover or {}).get("contents") or {}).get("value", "")
print("middle:", "module middle" if "module middle" in value.splitlines() else "not found")
print("clean shutdown:", "yes" if c.stop() == 0 else "no")
