"""The sys generator: turn the sys library's source files, whose functions are signatures under `//@` directive
lines, into the Kairo the compiler builds.

    python3 Scripts/gen.py sys gen --out DIR        write the generated tree (a mirror of the sys tree) and line maps
    python3 Scripts/gen.py sys check                every static check, nothing written
    python3 Scripts/gen.py sys explain [MODULE::]FN the function with every default filled in, per target
    python3 Scripts/gen.py sys matrix               function by target: os call, stand-in, hand; fails on a hole
    python3 Scripts/gen.py sys lock                 rewrite api.lock, the signatures of the os functions sys calls
    python3 Scripts/gen.py sys fixtures [--check]   regenerate (or compare) the golden outputs under Tests/sys/gen
    python3 Scripts/gen.py sys selftest             the generator's own tests

Inputs, all under --sys (default Lib/sys) and --os (default Lib/os):

  <os>/<family>/api.txt     what the family exports. A function's area is the file of the family that declares it.
  <os>/<family>/api.attrs   facts about C functions: `<function> @attribute ...`, `[default [area]] @attribute ...`.
                            `[pointer] <type> ...` names the family's typedefs that are pointers, so a
                            value of one is held as a raw pointer and its null is `&null`.
                            Captures (how failure shows): @neg @errno @ret @bool @invalid @null @sentinel(X) @status
                            @efi @wsa @opt @nofail. Others: @clear, @eintr(retry|done|hand), @since(V),
                            @probe(enosys[, eperm]), @sized(needed|full|code(C)|efi), @maxlen([target:] N), @cost(N).
  <sys>/standin/            a family of Kairo stand-ins, with its own api.txt, searched after a target's os families.
  <sys>/TIERS               `backend <name> <tier> <guard>`: a target, its tier and the `eval if` condition that
                            selects it (`else` for the one target with none), in chain order.
                            `lost <module> <tier>[, <tier>]: <reason>`: the module does not exist on the tier; its
                            generated file fails the build there with the reason.
  <sys>/FLOORS              `<backend>[/<arch>] <version>`: the oldest OS version a target runs on. A function whose
                            @since is newer is called behind a run-time probe, after which an older candidate runs.
  <sys>/**/*.k              the sources. A file with no directive is copied as it is.
  <sys>/**/*.k.in           lane templates (`//@ lanes`), expanded to the `.k` of the same name.

Function directives sit between a function's doc comment and its signature, which has no body:

    //@ <backends>: [cost] call(args) [=> expr] | ... [; on CODES => result]...     a `//@+` line continues one
    //@ [<backends>:] on CODES | would_block | any => expr | check call | crash | raise
    //@ <backends>: if <condition> => <expr> | nop | raise <code>
    //@ once | notrap | pair <name> [oom] | cpu <arch>: <level> [[cost]] [name] | ... | below <n>: <name>

An `on` line gives its expression as the result, in place of the trap and the raise; `check call` (with CODES) makes
the call and goes on to them where it returns, so a function that returns nothing can have one.

Backends: linux darwin freebsd netbsd, posix (those four), windows wasip2 wasi uefi legacy16 legacy freestanding,
else. The most specific line that names a target wins; a `wasi` line covers wasip2 and a `legacy` line legacy16
below their own lines. An `if` line runs before the call on each target it names, as an `on` line reaches them: where
the condition holds the function returns the expression (one that returns nothing runs it and returns), returns
(`nop`, for a function that returns nothing), or raises `code` through cold's `fail_<group>` (`raise`), so a handle
that names a stand-in's object (a pipe end) leaves before the OS call, which keeps its own line. A function with `cpu` lines calls the cheapest variant at or below the
build's CPU level (sys::cpu's BASELINE_LEVEL), chosen at compile time; `[n]` is a variant's cost (lower wins; by
default 10 for an architecture's top level, 10 more per level below, 100 for `base`), and `below <n>` sends inputs
shorter than n to the named function first. A variant above the build's level that is built at its own level (in a
file with a `@set_file_target` line, or with `@target`) and cheaper than that is the run-time set: where the build
dispatches (sys::cpu's DISPATCH, the compiler's --cpu-dispatch) the call goes through a slot that starts as a
resolver and is filled at init priority 301 from sys::cpu's detected level; a call through it is one load and one
indirect call. The function, and each variant, takes no vector wider than 128 bits.

A source named `<name>_levels.k` (or `.k.in`) is a kernel written once: it is stamped into `<name>_<level>.k` for each level a `cpu`
line names one of its functions at (`<function>_<level>`), every function it declares renamed with that suffix and the
level's `@set_file_target` line first. A source named `<name>_<level>.k` is a per-level file: with a target line it is
built at its level on its architecture; without one it exists only in a build at or above that level, and calls only
functions it defines whose names end in `_<level>`, lane forms, and intrinsics reached through a path with an `arch`
segment.

`//@ lanes <selector>` above a declaration with a body, or above one line, repeats it once per lane vector type the
selector names (Scripts/gen/sys_gen_model.py's lane templates give the selector words and the placeholders V, L, M, N, B, $v ...).
Its placeholders are not Kairo, so it stands only in a `<name>.k.in` file, which becomes `<name>.k` in the tree: every
`.k` file of the sys tree stays one kfmt and the language server read. A `cpu` line's variants for an architecture
exist only where the build has that architecture's vector state (SSE2, NEON): x86-64 --kernel-mode takes `else`. A candidate is a call by bare name or `area::name`, `=> expr`, `hand` (the
file defines `<function>_<backend>` with the same signature), `nop`, or `unavailable "reason"` (alone on its line: the
target has no such function, and the generated file declares it `@unavailable("reason")` there). An argument is a parameter (converted by its
type's `raw`, `to` or `flags` line), `out`, `out name`, `out name = expr`, `out name[]` with `cap` (a buffer sized
by the function's @sized protocol), or an expression.

Type directives: `raw <backends>: <C type> = <to C> <- <from C>` (a `<to C>` of the form `Type(args).method()`
keeps the `Type` value in a local for the call, and a function with a panic set raises when its `invalid()` holds), `enum <T> from <backends>: <value>: CONST => .V,
..., _ => .V`, `flags <backends> [name]: <condition> => CONST, ...` (with a `_` arm: the first that holds),
`from <backends> <C struct>: field = expr, ...`, `to <backends> <C struct>: field = expr, ...` and
`translate <backends>: CODE | CODE => Type, CODE => kind .Kind, _ => kind .Other`.

Hand-written code names a target's condition as `backend!(<name>[, <name>])`, which the generator replaces by the
TIERS guards of those targets: the condition that selects a target is written in TIERS alone.

Generated code calls the hand-written `cold` module of the sys tree: ERR_MIN, `<group>_<capture>[_trap][_intr]`
(raise; `_trap` stops on a misused handle; `_intr` returns when the call was interrupted), `interrupted_<capture>`,
`fail_<group>`, `trap_misuse`, `would_block`, `libc_code`, `win_code`, `nt_code`, `efi_code`, `wsa_code`,
`clamp_<int>`, `clamp_max`, `invalid_input`, `probe_enosys`, `probe_eperm`, `probe_blocked` and `oom`. A translate line's output
is one `match` on the code, and uses `Translated`, `Cond`, `ErrorKind`, `cond_of` and `kind_of` of the file it is in; an arm may
name a constant the file declares, a code sys raises itself where no OS has one. A `match` takes no two labels of one value, so
a name whose value repeats an earlier name's on a target is left out there (SAME_VALUE in Scripts/gen/sys_gen_emit.py); an `enum` line is
a `match` on its value the same way.
"""

import argparse
import sys
from pathlib import Path

from common import ROOT
from gen.sys_gen_emit import Gen
from gen.sys_gen_model import GenError, split_top

FIXTURES = ROOT / "Tests" / "sys" / "gen"


def render(lines):
    """(text of a generated file, text of its line map: `<generated line> <source line>` per mapped line)."""
    text = "\n".join(ln for ln, _ in lines) + "\n"
    return text, "".join(f"{n} {src}\n" for n, (_, src) in enumerate(lines, 1) if src)


def tree_files(sys_dir: Path, os_dir: Path, init_priority=True):
    """({relative path: text} of the generated tree with its line maps, the Gen that made it)."""
    g = Gen(Path(sys_dir), Path(os_dir), init_priority)
    files = {}
    for rel, lines in g.tree().items():
        files[rel], files[rel + ".map"] = render(lines)
    return files, g


def generate_tree(sys_dir, os_dir, out_dir, init_priority=True, maps=True):
    """Write the generated tree into `out_dir`; a file whose text did not change is left alone, and a file the
    tree no longer has is removed. Returns the paths of the tree. This is the prebuild step's entry point.
    Without `maps` the line maps (`*.k.map`, read by no tool of the toolchain) are not written, as in a staged tree.
    Without `init_priority` a `once` value's global has no `@init_priority(300)`, for a compiler that lacks
    the attribute (the CI seed); it then initializes at the libraries' default priority."""
    files, _ = tree_files(sys_dir, os_dir, init_priority)
    if not maps:
        files = {rel: text for rel, text in files.items() if not rel.endswith(".k.map")}
    return write_tree(files, out_dir)


def write_tree(files, out_dir):
    """The writing half of generate_tree, for `files` as tree_files gives them."""
    out_dir = Path(out_dir)
    for rel, text in files.items():
        p = out_dir / rel
        if not p.is_file() or p.read_text() != text:
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text)
    for p in list(out_dir.rglob("*.k")) + list(out_dir.rglob("*.k.map")):
        if p.relative_to(out_dir).as_posix() not in files:
            p.unlink()
    return [out_dir / rel for rel in files]


def lock_text(g):
    return "# generated by Scripts/gen.py sys lock; the os functions sys calls, as api.txt and api.attrs give them.\n" \
        + "".join(f.sig() + "\n" for _, f in sorted(g.used.items()))


def unmapped(g):
    """Every errno constant a translate line's targets define and the line does not name: [(target, [names])]."""
    out = []
    for owner in g.directives.get("translate", {}).values():
        for t in g.tiers.backends:
            d = g.pick([d for _, d in owner], t, "")
            if d is None:
                continue
            named = {c for left, _ in d.arms for c in split_top(left, "|")}
            missing = sorted({n for fam in g.fams(t) for n, (area, _) in fam.consts.items() if area == "errno"} - named)
            if missing:
                out.append((t, missing))
    return out


def cmd_check(a):
    files, g = tree_files(a.sys, a.os)
    lock = Path(a.sys) / "api.lock"
    if not lock.is_file():
        sys.exit(f"{lock}: missing; run `gen.py sys lock`")
    if lock.read_text() != lock_text(g):
        old, new = set(lock.read_text().splitlines()[1:]), set(lock_text(g).splitlines()[1:])
        for ln in sorted(old - new):
            print(f"{lock}: was  {ln}")
        for ln in sorted(new - old):
            print(f"{lock}: now  {ln}")
        sys.exit("sys_gen check: an os function sys calls changed; review each call, then run `gen.py sys lock`")
    for t, names in unmapped(g):
        print(f"note: translate on {t} does not name: {', '.join(names)}")
    print(f"sys_gen check: ok ({len(g.info)} functions, {len(g.tiers.backends)} targets, {len(g.used)} os functions)")


def cell(entry):
    return "|".join(("standin:" if c["kind"] == "stand-in" else "") + c["call"].split("::")[-1].replace("hand ", "hand:")
                    + ("?" if c["probe"] else "") for c in entry["cands"])


def cmd_matrix(a):
    _, g = tree_files(a.sys, a.os)
    targets = list(g.tiers.backends)
    rows = [["function"] + targets]
    for (module, fn), per in sorted(g.info.items()):
        rows.append([f"{module}::{fn}"] + [cell(per[t]) if t in per else "lost" for t in targets])
    widths = [max(len(r[i]) for r in rows) for i in range(len(targets) + 1)]
    for r in rows:
        print("  ".join(c.ljust(w) for c, w in zip(r, widths)).rstrip())


def cmd_explain(a):
    _, g = tree_files(a.sys, a.os)
    hits = [(k, v) for k, v in sorted(g.info.items()) if a.fn in (k[1], "::".join(k))]
    if not hits:
        sys.exit(f"sys_gen explain: no generated function named '{a.fn}'")
    for (module, name), per in hits:
        fn = next(f for s in g.sources for f in s.functions if (f.module, f.name) == (module, name))
        print(f"{module}::{name}\n  {fn.signature()}")
        for t, entry in per.items():
            print(f"  {t} (line {entry['line']})")
            for ln in entry.get("firsts", []):
                print(f"    first     {ln}")
            for c in entry["cands"]:
                facts = [f"cost {c['cost']}"] + [f"{k} {c[k]}" for k in ("capture", "eintr", "since") if c.get(k)]
                print(f"    {'probe' if c['probe'] else 'call '}     {c['call']}   {'   '.join(facts)}")
                for label in ("args", "outcomes"):
                    for n, ln in enumerate(c.get(label, [])):
                        print(f"    {label if n == 0 else '':<9} {ln}")
                if c.get("result"):
                    print(f"    result    {c['result']}")


def cmd_fixtures(a):
    # no @init_priority: the golden tree is type-checked as a program's own files, whose range starts at 401
    files, g = tree_files(FIXTURES / "sys", FIXTURES / "os", init_priority=False)
    gold = FIXTURES / "golden"
    if a.check:
        have = {p.relative_to(gold).as_posix(): p.read_text() for p in gold.rglob("*") if p.is_file()}
        bad = sorted(k for k in set(files) | set(have) if files.get(k) != have.get(k))
        if bad:
            sys.exit("sys_gen fixtures: the golden outputs differ: " + ", ".join(bad)
                     + "\nrun `python3 Scripts/gen.py sys fixtures` and review the diff")
        print(f"sys_gen fixtures: ok ({len(files)} files)")
        return
    for p in [p for p in gold.rglob("*") if p.is_file()] if gold.is_dir() else []:
        p.unlink()
    for rel, text in files.items():
        (gold / rel).parent.mkdir(parents=True, exist_ok=True)
        (gold / rel).write_text(text)
    print(f"sys_gen fixtures: wrote {len(files)} files to {gold.relative_to(ROOT)}")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--sys", default=ROOT / "Lib" / "sys", type=Path, help="the sys source tree")
    ap.add_argument("--os", default=ROOT / "Lib" / "os", type=Path, help="the os library tree")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("gen")
    p.add_argument("--out", required=True, type=Path)
    p.add_argument("--no-init-priority", action="store_true",
                   help="leave @init_priority(300) off the `once` globals, for a compiler without the attribute")
    sub.add_parser("check")
    sub.add_parser("explain").add_argument("fn")
    sub.add_parser("matrix")
    sub.add_parser("lock")
    sub.add_parser("fixtures").add_argument("--check", action="store_true")
    sub.add_parser("selftest")
    a = ap.parse_args()
    try:
        if a.cmd == "gen":
            print(f"sys_gen: {len(generate_tree(a.sys, a.os, a.out, not a.no_init_priority))} files in {a.out}")
        elif a.cmd == "lock":
            _, g = tree_files(a.sys, a.os)
            (a.sys / "api.lock").write_text(lock_text(g))
            print(f"sys_gen lock: {len(g.used)} os functions")
        elif a.cmd == "selftest":
            from gen import sys_gen_test
            sys_gen_test.run(FIXTURES)
        else:
            {"check": cmd_check, "matrix": cmd_matrix, "explain": cmd_explain, "fixtures": cmd_fixtures}[a.cmd](a)
    except GenError as e:
        sys.exit(f"error: {e}")
