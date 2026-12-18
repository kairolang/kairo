#!/usr/bin/env python3
"""Self-check of gen_checks.py: a cxx block keeps its RUN line's dump flag and a
--focus block keeps the global main thunk. Run: python3 Tests/gen_checks_selfcheck.py"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_checks as g

body = [
    "// BEGIN-GENERATED-CHECKS(CXX) mode=cxx focus=Vault -- regenerate with Tests/gen_checks.py, do not hand-edit",
    "// REQUIRES: clang",
    "// RUN: rm -rf %t.cxx.d",
    "// RUN: { %kairo %s -c --cache-dir %t.cxx.d --print-ir-no-deps 2>/dev/null || true; } | %FileCheck %s --check-prefix=CXX",
    "// CXX: x",
    "// END-GENERATED-CHECKS(CXX)",
]
(b,) = g.find_blocks(body, "t.k")
o = b.opts.normalized()
assert o.dump == "--print-ir-no-deps", o.dump
print("dump flag read from the RUN line")
assert "dump=--print-ir-no-deps" in o.encode(), o.encode()
assert g.dump_flag(o) == ["--print-ir-no-deps"]
assert "--print-ir-no-deps" in g.pipeline(o, "%s")
print("dump flag kept in the RUN line")
# a recorded flag round-trips, and the default stays unrecorded
(b2,) = g.find_blocks([o.encode().join(["// BEGIN-GENERATED-CHECKS(CXX) ", ""])] + body[1:], "t.k")
assert b2.opts.dump == "--print-ir-no-deps"
assert "dump=" not in g.BlockOpts(mode="cxx", prefix="CXX").normalized().encode()
print("dump flag recorded on the BEGIN line")

dump = """// ============ CODEGEN C++: t.k ============
struct Vault { int peek(); };
struct Other { int x; };
int main() {
  return 0;
}
// ============"""
t = Path("/dev/null")
class N:  # minimal Norm
    real = "t.k"
    def line(self, s): return s
    def tail(self, s): return s
out = g.build_cxx(g.BlockOpts(mode="cxx", prefix="CXX", focus=["Vault"]).normalized(), dump, N(), Path("t.k"))
text = "\n".join(out)
assert "Vault" in text and "int main()" in text and "Other" not in text, text
print("focus keeps the main thunk")
