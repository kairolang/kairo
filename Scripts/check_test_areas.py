#!/usr/bin/env python3
"""Checks Tests/areas.toml (the test areas) and Tests/areas.tsv (each test's areas).

    check_test_areas.py            full check of the tree
    check_test_areas.py --staged   only what the staged change can break (pre-commit)
    check_test_areas.py --sort     sort Tests/areas.tsv by path, in place

An area names the sources that implement a feature, the diagnostic codes it owns and its
neighbours; areas.tsv gives every lit test one primary area and up to four secondary ones.
The check fails when:
  - a lit test has no row in areas.tsv, or a row names a file that is not a lit test
  - areas.tsv does not start with its header row, or its rows are not sorted by path
    (--sort fixes both)
  - a row or a neighbour names an unknown area id
  - a source file under the checked roots matches no area's `sources`
  - a diagnostic code in Compiler/Diagnostic/TableGen is owned by no area, or by two
With --staged, each check runs only when the staged paths can affect it, so a commit that
touches neither tests, sources nor diagnostics costs nothing.
"""

import glob
import os
import re
import shutil
import subprocess
import sys
import tomllib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(ROOT, "Tests", "areas.toml")
TAGS = os.path.join(ROOT, "Tests", "areas.tsv")
# areas.tsv's first line; a plain header row, so GitHub renders the file as a table
TAGS_HEADER = "test\tprimary\tsecondary"
SOURCE_ROOTS = ("Compiler/", "Analyzer/", "Linker/", "Extras/", "Lib/builtin/", "Lib/std/", "Lib/rt/")
SOURCE_EXTS = (".k", ".h", ".hh", ".cpp", ".c", ".toml")
# vendored trees under Lib/rt, nothing of ours to map
SOURCE_SKIP = ("Lib/rt/mimalloc/",)
DIAG_DIR = "Compiler/Diagnostic/TableGen/"
CODE_RE = re.compile(r"[A-Z]{1,3}\d{3}")


def glob_re(g):
    # `*` stays inside one path segment, `**` crosses them, `?` is one non-slash byte
    out, i = [], 0
    while i < len(g):
        if g.startswith("**", i):
            out.append(".*")
            i += 2
        elif g[i] == "*":
            out.append("[^/]*")
            i += 1
        elif g[i] == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(g[i]))
            i += 1
    return re.compile("^" + "".join(out) + "$")


def git(*args):
    # a linked worktree has its submodules as symlinks to the main checkout's; git then prints
    # "expected submodule path ... not to be a symbolic link" but still answers, so submodule
    # recursion is off. A nonzero exit is a real failure: say so instead of reading it as "no change"
    out = subprocess.run(["git", "-C", ROOT, "-c", "submodule.recurse=false", *args], capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"{os.path.basename(sys.argv[0])}: git {' '.join(args)} failed: {out.stderr.strip()}")
    return out.stdout


def changed_files(base):
    """Paths that differ between `base` (to the merge base with HEAD, so commits the branch is
    behind do not count) and the working tree, plus untracked files. Submodules are ignored."""
    mb = git("merge-base", base, "HEAD").strip() or base
    tracked = git("diff", "--name-only", "--ignore-submodules=all", mb).splitlines()
    return sorted(set(tracked) | set(git("ls-files", "--others", "--exclude-standard").splitlines()))


def load_table():
    with open(TABLE, "rb") as f:
        areas = tomllib.load(f)["area"]
    for a in areas:
        a["_src"] = [glob_re(g) for g in a.get("sources", [])]
    return areas


def owners(path, areas):
    """The areas whose `sources` name PATH, a repository path."""
    return [a for a in areas if any(r.fullmatch(path) for r in a["_src"])]


def load_tags():
    rows = {}
    if not os.path.exists(TAGS):
        return rows
    with open(TAGS) as f:
        for n, line in enumerate(f, 1):
            if not line.strip() or line.startswith("#") or line.rstrip("\n") == TAGS_HEADER:
                continue
            cols = line.rstrip("\n").split("\t")
            sec = [] if len(cols) < 3 or cols[2].strip() in ("", "-") else [s.strip() for s in cols[2].split(",")]
            rows[cols[0]] = (n, cols[1].strip() if len(cols) > 1 else "", sec)
    return rows


def _checkouts():
    # this checkout first, then the main one when this is a linked worktree
    out = [ROOT]
    common = git("rev-parse", "--path-format=absolute", "--git-common-dir").strip()
    if common and os.path.dirname(common) != ROOT:
        out.append(os.path.dirname(common))
    return out


def lit_tests():
    # lit decides what a test is (config.excludes, lit.local.cfg); naming one file would list it
    # even when its directory excludes it, so discovery runs over the whole tree
    lits = [os.path.join(c, "build", "llvm", "bin", "llvm-lit") for c in _checkouts()]
    lit = next((p for p in lits if os.path.exists(p)), None) or shutil.which("llvm-lit") or shutil.which("lit")
    if not lit:
        print("check_test_areas: no llvm-lit or lit found, test rows not checked", file=sys.stderr)
        return None
    # lit.cfg.py needs a compiler to load even for discovery; a worktree often has none built,
    # so take the newest one under either checkout unless KAIRO_BIN names one
    env = dict(os.environ)
    if "KAIRO_BIN" not in env:
        found = [p for c in _checkouts() for p in glob.glob(os.path.join(c, "build", "*", "*", "bin", "kairo"))
                 if os.path.basename(os.path.dirname(os.path.dirname(p))) in ("debug", "release")]
        # lit.cfg.py refuses to load without a compiler path, and --show-tests never runs it:
        # with no build (a CI runner) any path does
        env["KAIRO_BIN"] = max(found, key=os.path.getmtime) if found else os.path.join(ROOT, "build", "none", "kairo")
    # nor does it run FileCheck, which a runner with no LLVM does not have
    params = ["--param", "filecheck=" + os.path.join(ROOT, "build", "none", "FileCheck")]
    run = subprocess.run([lit, "--show-tests", *params, os.path.join(ROOT, "Tests")], capture_output=True, text=True, env=env)
    tests = {ln.split(" :: ", 1)[1].strip() for ln in run.stdout.splitlines() if " :: " in ln}
    # lit scans the disk: an ignored leftover is not part of the tree, a new untracked test is
    known = {f[len("Tests/"):] for f in git("ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "Tests").split("\0")}
    tests &= known
    if not tests:
        why = (run.stderr.strip().splitlines() or ["no output"])[-1]
        print(f"check_test_areas: lit found no tests, test rows not checked ({why})", file=sys.stderr)
        return None
    return tests


def check_tags(areas, rows, errors, only=None):
    # only: the Tests/-relative paths a staged change touches; None checks every test and row
    ids = {a["id"] for a in areas}
    tests = lit_tests()
    if tests is None:
        # the full check is what CI runs: there, no test list is a failure, not a skip
        if only is None:
            errors.append("Tests/: lit listed no tests, so no test row was checked (pip install lit)")
        return
    scope = (lambda s: s) if only is None else (lambda s: s & only)
    for t in sorted(scope(tests - rows.keys())):
        errors.append(f"Tests/{t}: no row in Tests/areas.tsv (add `{t}<TAB>primary<TAB>secondaries`)")
    for t in sorted(scope(rows.keys() - tests)):
        errors.append(f"Tests/areas.tsv:{rows[t][0]}: {t} is not a lit test (renamed or removed?)")
    for t in sorted(scope(set(rows))):
        n, primary, sec = rows[t]
        for a in [primary, *sec]:
            if a not in ids:
                errors.append(f"Tests/areas.tsv:{n}: unknown area `{a}` for {t}")


def split_tags():
    """(header, rows) of areas.tsv: the lines before the first row, then every row line."""
    with open(TAGS) as f:
        lines = [ln.rstrip("\n") for ln in f]
    n = 0
    while n < len(lines) and (lines[n].startswith("#") or lines[n] == TAGS_HEADER):
        n += 1
    return lines[:n], [ln for ln in lines[n:] if ln.strip()]


def sorted_rows(rows):
    return sorted(rows, key=lambda ln: ln.split("\t", 1)[0])


def sort_tags():
    header, rows = split_tags()
    if header == [TAGS_HEADER] and rows == sorted_rows(rows):
        return False
    with open(TAGS, "w", newline="\n") as f:
        f.write("\n".join([TAGS_HEADER] + sorted_rows(rows)) + "\n")
    return True


def check_sorted(errors):
    header, rows = split_tags()
    if header != [TAGS_HEADER]:
        errors.append(f"Tests/areas.tsv: the first line must be the header row `{TAGS_HEADER.replace(chr(9), '<TAB>')}` "
                      "and nothing else may come before the rows (python3 Scripts/check_test_areas.py --sort)")
    for a, b in zip(rows, sorted_rows(rows)):
        if a != b:
            errors.append(f"Tests/areas.tsv: rows not sorted by path, from `{a.split(chr(9), 1)[0]}` on "
                          "(python3 Scripts/check_test_areas.py --sort)")
            return


def check_table(areas, errors):
    ids = [a["id"] for a in areas]
    for d in sorted({i for i in ids if ids.count(i) > 1}):
        errors.append(f"Tests/areas.toml: area id `{d}` declared twice")
    known = set(ids)
    for a in areas:
        for nb in a.get("neighbours", []):
            if nb not in known:
                errors.append(f"Tests/areas.toml: `{a['id']}` names unknown neighbour `{nb}`")


def source_files(paths=None):
    files = paths if paths is not None else git("ls-files", *SOURCE_ROOTS).split()
    return [f for f in files if f.startswith(SOURCE_ROOTS) and f.endswith(SOURCE_EXTS) and not f.startswith(SOURCE_SKIP)]


def check_sources(areas, files, errors):
    for f in files:
        if not owners(f, areas):
            errors.append(f"{f}: no area in Tests/areas.toml lists it in `sources`")


def check_codes(areas, errors):
    # ownership is per code number: SC265E, SC265N and SC265W are one diagnostic with one owner.
    # The generated clang tables are owned through one `C*` entry.
    owners = {}
    for a in areas:
        for c in a.get("codes", []):
            if "*" not in c:
                owners.setdefault(re.sub(r"[FEWRNIVD]$", "", c), set()).add(a["id"])
    for name in sorted(os.listdir(os.path.join(ROOT, DIAG_DIR))):
        if not name.endswith(".diag.toml") or name.startswith("Clang"):
            continue
        with open(os.path.join(ROOT, DIAG_DIR, name), "rb") as f:
            table = tomllib.load(f)
        for base in sorted(k for k, v in table.items() if CODE_RE.fullmatch(k) and isinstance(v, dict)):
            found = sorted(owners.get(base, ()))
            if len(found) > 1:
                errors.append(f"{DIAG_DIR}{name}: {base} is owned by {', '.join(found)}")
            elif not found:
                errors.append(f"{DIAG_DIR}{name}: {base} is owned by no area in Tests/areas.toml")


def main():
    if "--sort" in sys.argv[1:]:
        print("Tests/areas.tsv: sorted" if sort_tags() else "Tests/areas.tsv: already sorted")
        return 0
    staged = "--staged" in sys.argv[1:]
    errors = []
    areas = load_table()
    if staged:
        changed = git("diff", "--cached", "--name-status", "-M").splitlines()
        paths = [ln.split("\t")[-1] for ln in changed]
        added = [ln.split("\t")[-1] for ln in changed if ln[:1] in ("A", "R", "C")]
        table_changed = "Tests/areas.toml" in paths
        # the tests this change adds, renames or removes, and the rows it writes
        touched = {p[len("Tests/"):] for p in added if p.startswith("Tests/")}
        touched |= {ln.split("\t")[1][len("Tests/"):] for ln in changed
                    if ln[:1] in ("D", "R") and ln.split("\t")[1].startswith("Tests/")}
        touched |= {ln[1:].split("\t")[0] for ln in git("diff", "--cached", "-U0", "--", "Tests/areas.tsv").splitlines()
                    if ln.startswith("+") and not ln.startswith("+++") and not ln.startswith("+#")}
        if touched:
            check_tags(areas, load_tags(), errors, only=touched)
        if "Tests/areas.tsv" in paths:
            check_sorted(errors)
        check_sources(areas, source_files() if table_changed else source_files(added), errors)
        if table_changed or any(p.startswith(DIAG_DIR) for p in paths):
            check_codes(areas, errors)
        if table_changed:
            check_table(areas, errors)
    else:
        check_table(areas, errors)
        check_tags(areas, load_tags(), errors)
        check_sorted(errors)
        check_sources(areas, source_files(), errors)
        check_codes(areas, errors)
    for e in errors:
        print(e)
    if errors:
        print(f"check_test_areas: {len(errors)} problem(s); Tests/areas.toml and Tests/areas.tsv must cover the change")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
