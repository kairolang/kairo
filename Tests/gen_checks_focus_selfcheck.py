#!/usr/bin/env python3
"""Self-check of gen_checks.py --focus on a hand-made dump: a name that only a
template parameter carries keeps no chunk, and a dropped namespace chunk that the
kept namespace's glob check would match first is kept.
Run: python3 Tests/gen_checks_focus_selfcheck.py"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_checks as g


class N:  # minimal Norm
    real = "t.k"

    def line(self, s):
        return s

    def tail(self, s):
        return s


def run(dump, focus):
    o = g.BlockOpts(mode="cxx", prefix="CXX", focus=focus).normalized()
    return "\n".join(g.build_cxx(o, dump, N(), Path("t.k")))


dump = """// ============ CODEGEN C++: t.k ============
template<class A> struct Helper { A v; };
struct Keep { int x; };
// ============"""
text = run(dump, ["A", "Keep"])
failed = False
if "Keep" in text and "Helper" not in text:
    print("template parameter name keeps no helper")
else:
    failed = True
    print(text, file=sys.stderr)

dump = """// ============ CODEGEN C++: t.k ============
namespace std {
int a;
}
namespace t {
struct Vault { int x; };
}
// ============"""
text = run(dump, ["Vault"])
if "Vault" in text and "namespace std" in text:
    print("dropped namespace before a kept one is kept")
else:
    failed = True
    print(text, file=sys.stderr)
sys.exit(failed)
