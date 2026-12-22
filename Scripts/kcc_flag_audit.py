#!/usr/bin/env python3
"""Walk clang's driver option table and run kcc on every option in it.

The table is read from clang's Options.td (Lib/llvm-runtimes, the sources the
bundled clang is built from), so it is current after an LLVM bump. Each option
is compiled and linked alone, on a one-line input in its own directory, by kcc
and by the bundled clang. kcc's verdict for it:

  rejected  nonzero exit (timeout: it ran past --timeout)
  warned    exit 0 with a warning
  passed    exit 0, and the words stay clang's (kairo --print-from-clang)
  accepted  exit 0, and kairo has its own spelling for the words

A joined or separate value is the option's first listed one, else "1", so many
options are refused by both compilers for the value alone: the rows to read
are those where the two disagree (--differ).

    python3 Scripts/kcc_flag_audit.py --bin <tree>/bin > table.txt
"""

import argparse
import collections
import concurrent.futures
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def spellings(prefix, name, kind, value, num_args):
    """The command-line words that give one option its value."""
    opt = prefix + name
    if kind in ("KIND_FLAG", "KIND_REMAINING_ARGS", "KIND_REMAINING_ARGS_JOINED"):
        return [opt]
    if kind in ("KIND_JOINED", "KIND_JOINED_OR_SEPARATE", "KIND_COMMAJOINED"):
        return [opt + value]
    if kind == "KIND_SEPARATE":
        return [opt, value]
    if kind == "KIND_JOINED_AND_SEPARATE":
        return [opt + value, value]
    if kind == "KIND_MULTIARG":
        return [opt] + [value] * num_args
    raise ValueError(f"unknown option kind {kind}")


def self_check():
    assert spellings("-", "fPIC", "KIND_FLAG", "1", 0) == ["-fPIC"]
    assert spellings("-", "Wl,", "KIND_COMMAJOINED", "x", 0) == ["-Wl,x"]
    assert spellings("-", "x", "KIND_SEPARATE", "c", 0) == ["-x", "c"]
    assert spellings("-", "sectalign", "KIND_MULTIARG", "1", 3) == ["-sectalign", "1", "1", "1"]
    assert verdict(1, "warning: x", True) == "rejected"
    assert verdict(0, "warning [C1W]: x", True) == "warned"
    assert verdict(0, "", True) == "passed"
    assert verdict(0, "", False) == "accepted"


def driver_options(tblgen, llvm_src):
    """[(spelling, words)] for every option the plain clang driver takes."""
    options_dir = os.path.join(llvm_src, "clang/include/clang/Options")
    out = subprocess.run(
        [tblgen, "--dump-json", "-I", os.path.join(llvm_src, "llvm/include"),
         "-I", options_dir, os.path.join(options_dir, "Options.td")],
        check=True, capture_output=True, text=True).stdout
    records = json.loads(out)
    found = {}
    for key in records["!instanceof"]["Option"]:
        r = records[key]
        kind = r["Kind"]["def"]
        if kind in ("KIND_INPUT", "KIND_UNKNOWN") or r["Name"] == "-":
            continue
        visible = [v["def"] for v in r["Visibility"]]
        group = r["Group"]
        while group:
            visible += [v["def"] for v in records[group["def"]].get("Visibility", [])]
            group = records[group["def"]].get("Group")
        # DefaultVis is clang::options::ClangOption; clang-cl's are not walked.
        if "DefaultVis" not in visible:
            continue
        prefix = next((p for p in r["Prefixes"] if p.startswith("-")), None)
        if prefix is None:
            continue
        value = (r["Values"] or "1").split(",")[0]
        found[prefix + r["Name"]] = spellings(prefix, r["Name"], kind, value, r["NumArgs"])
    return sorted(found.items())


def run(cmd, cwd, env, timeout):
    """(exit status or None on a timeout, stdout and stderr)."""
    try:
        p = subprocess.run(cmd, cwd=cwd, env=env, timeout=timeout,
                           stdin=subprocess.DEVNULL, capture_output=True)
    except subprocess.TimeoutExpired:
        return None, ""
    return p.returncode, (p.stdout + p.stderr).decode("utf-8", "replace")


def verdict(status, text, passed):
    if status is None:
        return "timeout"
    if status != 0:
        return "rejected"
    if re.search(r"\bwarning\b", text):
        return "warned"
    return "passed" if passed else "accepted"


def first_message(text):
    lines = [l for l in text.splitlines() if re.search(r"\b(error|warning)\b", l)]
    return (lines or [""])[0].strip()[:140]


class Audit:
    def __init__(self, args, work):
        self.args = args
        self.work = work
        exe = lambda n: os.path.join(args.bin, n)
        self.kcc, self.clang, self.kairo = exe("kcc"), exe("clang"), exe("kairo")
        # Reproducers, module caches and library caches stay in the work dir.
        self.env = dict(os.environ, TMPDIR=work, XDG_CACHE_HOME=os.path.join(work, "cache"))
        self.source = "t.cc" if args.lang == "c++" else "t.c"
        self.triple = run([self.kcc, "-dumpmachine"], work, self.env, args.timeout)[1].strip()

    def one(self, item):
        name, words = item
        d = tempfile.mkdtemp(dir=self.work)
        with open(os.path.join(d, self.source), "w") as f:
            f.write("int main(void) { return 0; }\n")
        line = words + [self.source, "-o", "t.out"]
        status, text = run([self.kcc] + line, d, self.env, self.args.timeout)
        ref = run([self.clang, "--target=" + self.triple] + line, d, self.env, self.args.timeout)
        shown = run([self.kairo, "--print-from-clang", "--"] + words, d, self.env, self.args.timeout)[1]
        passed = re.search(r"^clang-only: \S", shown, re.M) is not None
        row = (name, verdict(status, text, passed), "yes" if passed else "no",
               verdict(ref[0], ref[1], False), first_message(text))
        shutil.rmtree(d, ignore_errors=True)
        return row


def differs(row):
    kcc, clang = row[1], row[3]
    return ("accepted" if kcc == "passed" else kcc) != clang


def newest_bin():
    found = glob.glob(os.path.join(ROOT, "build/*/release/bin/kcc"))
    return os.path.dirname(max(found, key=os.path.getmtime)) if found else None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bin", default=newest_bin(), help="directory of kcc, clang and kairo")
    ap.add_argument("--llvm-src", default=os.path.join(ROOT, "Lib/llvm-runtimes"))
    ap.add_argument("--tblgen", default=None, help="llvm-tblgen (default: build/cross-llvm's)")
    ap.add_argument("--lang", choices=["c", "c++"], default="c")
    ap.add_argument("--only", default="", help="regex over option spellings")
    ap.add_argument("--differ", action="store_true", help="only the rows where kcc and clang disagree")
    ap.add_argument("-j", "--jobs", type=int, default=4)
    ap.add_argument("--timeout", type=int, default=60, help="seconds per run")
    args = ap.parse_args()
    self_check()
    if not args.bin:
        sys.exit("no kcc under build/*/release/bin; name one with --bin")
    args.bin = os.path.abspath(args.bin)
    if not args.tblgen:
        found = glob.glob(os.path.join(ROOT, "build/cross-llvm/*/llvm/bin/llvm-tblgen"))
        args.tblgen = found[0] if found else "llvm-tblgen"

    options = [o for o in driver_options(args.tblgen, args.llvm_src) if re.search(args.only, o[0])]
    scratch = os.path.join(ROOT, "build/kcc-flag-audit")
    os.makedirs(scratch, exist_ok=True)
    work = tempfile.mkdtemp(dir=scratch)
    try:
        audit = Audit(args, work)
        base = audit.one(("(no option)", []))
        if base[1] != "accepted" or base[3] != "accepted":
            sys.exit(f"the line with no option already fails: kcc {base[1]}, clang {base[3]}: {base[4]}")
        with concurrent.futures.ThreadPoolExecutor(args.jobs) as pool:
            rows = list(pool.map(audit.one, options))
    finally:
        shutil.rmtree(work, ignore_errors=True)

    shown = [r for r in rows if differs(r)] if args.differ else rows
    width = max([len(r[0]) for r in shown] + [6])
    print(f"{'option':<{width}}  {'kcc':<8}  {'clang-only':<10}  {'clang':<8}  kcc message")
    for r in shown:
        print(f"{r[0]:<{width}}  {r[1]:<8}  {r[2]:<10}  {r[3]:<8}  {r[4]}".rstrip())
    total = collections.Counter(r[1] for r in rows)
    print(f"\n{len(rows)} options: " + ", ".join(f"{total[k]} {k}" for k in sorted(total))
          + f"; {sum(map(differs, rows))} differ from clang")


if __name__ == "__main__":
    main()
