#!/usr/bin/env python3
"""Out-of-process fuzzer for everything after the parser: name and type
resolution, the checks, lowering and C++ emission.

Each input is a .k file. It goes through `kairo --type-check-only` and, when
that is clean, through the cheapest command that runs lowering, C++ emission
and clang's front end on the input alone:

    kairo FILE -c --emit-scope=inputs --cache-dir=DIR

(about 0.15 s for a small file; `--emit-scope=graph` would rebuild builtin and
the runtime on every run, about 2 s). Every run gets its own --cache-dir, so
no run reuses another's objects. The compiler finds its own builtin and std
beside the binary, so the library is always the one the binary ships with.

Oracles, most valuable first (`--oracles` picks a subset):

  accept     accepted-then-rejected: --type-check-only reports no error, but
             the compile through C++ does (clang rejected the generated C++,
             CL001E and friends, or a late C/CL/I/SC error). Every hit is a
             compiler bug: Sema should have rejected the program with its own
             diagnostic, or codegen emitted wrong C++.
  crash      exit by signal, or an exit code that is neither 0 nor 1, under
             either command
  hang       either command ran past --timeout
  ice        an I-category diagnostic whose text says "compiler bug"
  nondet     --sema-threads=1 and --sema-threads=4 disagree on the
             diagnostics (as sorted sets of one-line diagnostics)
  invariant  the exit status disagrees with whether an error was reported;
             a location outside its file (line or column 0, past EOF); a
             location in a file that is neither the input, a file beside the
             seed or in a directory the flags name, a library file nor a
             header; one error printed twice at one location
  kals       the language server's diagnostics for a file differ from
             --type-check-only's (opt-in: one server process per worker)

Seeds are the .k files under Tests/ that have RUN: lines or are fixtures
(a file under an inputs/ directory). Compiler/ and Lib/
are never seeds. A test's own RUN: line is read for the flags that change
what the program means (-f..., --target, -I, -D, --no-*, ...); a flag whose
value names a lit temp path makes the seed a counted skip. Every input runs
in a private directory under its seed's own file name, with -I naming the
seed's directory, so sibling imports resolve.

Mutations are small and keep the program mostly well-formed, so it lands in
Sema and codegen instead of dying in the parser (that is parser_fuzz.py's
job). Each is token-aware and grammar-light:

  param_name   drop or add a parameter name, mostly in a bodiless signature
               (an interface requirement, a forward declaration)
  modifier     add, drop or swap const, pub, priv, static, inline, unsafe,
               @move, @copy, @inout
  type_swap    swap a type for another named in the file; T -> *T, T?, [T];
               *T -> unsafe *T or T
  binder       swap a for-loop binder: x, *x, const x, const *x, unsafe *x
  operator     swap a binary operator for another of the same family
  expr         replace a use with a literal, another name, or a call
  member       duplicate or delete a member of a class, struct, interface
  clause       drop or duplicate an impl / derives entry or a requires clause
  generic      make a function or a type generic, or strip its generics
  splice       insert a top-level declaration taken from another seed
  rename       rename one use of an identifier to another in the file

Seeds whose --type-check-only is clean are drawn four times as often as the
rest: they are what the accept oracle can chew on. XFAIL seeds are not drawn
(their mutants rediscover the failure the XFAIL records), and a hit on an
XFAIL seed, or one whose code or text the seed's own test (or the test that
uses a fixture) checks for, is counted as expected rather than filed. The draw is deterministic
under --seed N (given the same corpus and the same cached seed results).

A finding is kept only when it reproduces three times in a row. It lands in
<out>/<oracle>/<hash of signature>/ with orig.k, min.k (ddmin over lines,
then tokens, keeping the oracle and its signature), out.txt, repro.sh (the
exact commands; exit 1 when the finding reproduces), README (one line),
signature.txt, and up to three more inputs with the same signature under
samples/. Signatures carry no source positions or names, so one bug is one
directory.

Seeds already clean under the same binary (its mtime and size) are not run
again by --seeds-only; --no-cache runs them anyway.

Usage:
  Scripts/sema_fuzz.py --out DIR               # run until ^C
  Scripts/sema_fuzz.py --out DIR --time 1800 -j 8
  Scripts/sema_fuzz.py --out DIR --seeds-only
  Scripts/sema_fuzz.py --repro FILE [--as NAME] [-I DIR] [-- FLAGS]
  Scripts/sema_fuzz.py --out DIR --mutations param_name --filter interface
  Scripts/sema_fuzz.py --out DIR --cross --seed N --iterations COUNT   # feature-crossing programs
  Scripts/sema_fuzz.py --out DIR --cross --no-build --iterations COUNT   # type-check only: fast
  Scripts/sema_fuzz.py --out DIR --cross --known known.txt --time 1800   # scheduled: exit 1 only for a new bucket
  Scripts/sema_fuzz.py --cross-emit DIR --seed N --iterations COUNT   # write them, run nothing
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import dataclasses
import fnmatch
import glob
import hashlib
import json
import os
import random
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from parser_fuzz import _crash_sig, _norm, _SANITIZER, ICE_CODES, significant, tokenize  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
ALL_ORACLES = ["accept", "crash", "hang", "ice", "nondet", "invariant", "kals"]
DEFAULT_ORACLES = [o for o in ALL_ORACLES if o != "kals"]

# --- Seeds -------------------------------------------------------------------


@dataclasses.dataclass
class Seed:
    path: Path            # the file in Tests/
    rel: str              # path relative to the corpus root
    text: str
    flags: list[str]      # semantic flags from the test's RUN: line
    inputs: list[Path]    # further inputs that RUN: line compiles with it
    xfail: bool
    duck: bool            # -fduck-generics: C++ checks generic bodies by design
    skip: str | None      # why this seed is not run, or None

    _expects: set[str] | None = None

    def expects(self) -> set[str]:
        """Diagnostic codes this file's test checks for: its own CHECK lines,
        or those of a sibling test that names this file (a fixture)."""
        if self._expects is None:
            texts = [self.text]
            try:
                for q in self.dir.parent.glob("*.k") if self.dir.name == "inputs" else self.dir.glob("*.k"):
                    if q != self.path:
                        t = q.read_text(encoding="utf-8", errors="replace")
                        if self.path.stem in t:
                            texts.append(t)
            except OSError:
                pass
            # Positive check lines only: a CHECK-NOT or --implicit-check-not
            # naming a code says the opposite.
            checks = [m.group(2).strip() for t in texts
                      for m in re.finditer(r"^\s*//\s*([A-Z][A-Z0-9_-]*):(.*)$", t, re.M)
                      if "NOT" not in m.group(1) and m.group(1) not in ("RUN", "REQUIRES", "XFAIL", "UNSUPPORTED")]
            self._expects = {c for line in checks for c in re.findall(r"\b([A-Z]+\d+[EFW])\b", line)}
            self._checks = [c for c in checks if len(c) >= 12]
        return self._expects

    _checks: list[str] | None = None

    def expected(self, f: "Finding", out: str) -> bool:
        """The test this seed belongs to checks for what the finding saw:
        its first error's code or text (accept), or a code in the output of
        an ICE or crash (a test that pins an ICE on purpose)."""
        codes = self.expects()
        if f.oracle == "accept":
            line = f.detail
            return f.signature.split()[1] in codes or any(c in line for c in self._checks or [])
        if f.oracle in ("ice", "crash"):
            # Only an internal-error code the test checks: a mutant of an
            # expected-error test that also ICEs is still a finding.
            return any(c in codes and c[:-1] in ICE_CODES
                       for c in re.findall(r"\[([A-Z]+\d+[EFW])\]", out))
        return False

    @property
    def name(self) -> str:
        return self.path.name

    @property
    def dir(self) -> Path:
        return self.path.parent


_RUN = re.compile(r"^\s*//\s*RUN:(.*)$", re.M)
_XFAIL = re.compile(r"^\s*//\s*XFAIL:", re.M)

# Flags that change what a program means. Anything else on a RUN: line (dump
# flags, output paths, stop-after flags) is about the test, not the program.
_FLAG_VALUE = {"-I", "--include", "--ffi-include", "--cxx-include", "--cxx-define",
               "--cxx-undefine", "--macro-search-path", "--force-include", "--target",
               "-D", "-A", "-W", "-E", "-F", "--std-dir", "--builtins-dir", "--prelude",
               "--cxx-std", "--unmatched", "--fdefault-visibility", "--test-panic-id-bits"}
_FLAG_BARE = re.compile(
    r"^(-f(no-)?[a-z][a-z0-9-]*|--no-(unsafe|ffi|cxx|yield|modules|fp|prelude|builtins|stdlib)"
    r"|--freestanding|--test-panic-type|--signed-wrap|--Werror|-w|--m32|--m64)$")
_FLAG_JOINED = re.compile(
    r"^(-I|-D|-A|-W|-E|-F)(?=.)|^(--(include|ffi-include|cxx-include|cxx-define|cxx-undefine|"
    r"macro-search-path|force-include|target|std-dir|builtins-dir|prelude|cxx-std|unmatched|"
    r"fdefault-visibility|test-panic-id-bits))=")
# -f words that are not language flags (clang's, or output shape).
_F_NOT_SEMANTIC = {"-fsyntax-only"}


def _run_commands(text: str) -> list[str]:
    lines, cur = [], ""
    for m in _RUN.finditer(text):
        part = m.group(1).rstrip()
        if part.endswith("\\"):
            cur += part[:-1] + " "
            continue
        lines.append(cur + part)
        cur = ""
    if cur:
        lines.append(cur)
    cmds = []
    for line in lines:
        for seg in re.split(r"\|\||&&|\||;", line):
            if re.search(r"%kairo(?![_\w])", seg):
                cmds.append(seg)
    return cmds


def _subst(word: str, seed_path: Path) -> str | None:
    w = word.replace("%s", str(seed_path)).replace("%S", str(seed_path.parent)).replace(
        "%p", str(seed_path.parent))
    return None if "%" in w else w


def parse_run(text: str, seed_path: Path) -> tuple[list[str], list[Path], str | None]:
    """(flags, extra inputs, skip reason) from the RUN: line that compiles this file."""
    best = None
    for cmd in _run_commands(text):
        try:
            words = shlex.split(cmd)
        except ValueError:
            continue
        try:
            words = words[words.index(next(w for w in words if re.fullmatch(r"%kairo", w))) + 1:]
        except StopIteration:
            continue
        if "%s" not in words:
            continue
        # Prefer a run that type-checks or compiles over one that only dumps.
        rank = 0 if "--type-check-only" in words else (2 if "--syntax-only" in words else 1)
        if best is None or rank < best[0]:
            best = (rank, words)
    if best is None:
        return [], [], None
    words = best[1]
    flags: list[str] = []
    inputs: list[Path] = []
    i = 0
    while i < len(words):
        w = words[i]
        if w in _FLAG_VALUE and i + 1 < len(words):
            v = _subst(words[i + 1], seed_path)
            if v is None:
                return [], [], f"RUN flag {w} names a lit temp path"
            flags += [w, v]
            i += 2
            continue
        if _FLAG_JOINED.match(w) or (_FLAG_BARE.match(w) and w not in _F_NOT_SEMANTIC):
            v = _subst(w, seed_path)
            if v is None:
                return [], [], f"RUN flag {w.split('=')[0]} names a lit temp path"
            flags.append(v)
        elif w == "--":
            break
        elif not w.startswith("-") and w != "%s" and w.endswith(".k"):
            v = _subst(w, seed_path)
            if v is None:
                return [], [], "RUN line compiles a lit temp file with it"
            inputs.append(Path(v))
        elif w in ("-o", "--cache-dir", "--emit-headers", "--stats-file", "--time-trace",
                   "--dump-interface", "--dump-deps", "--dump-import-uses", "--incr-replay",
                   "--incr-replay-dump", "--emit-ast-bin", "-x", "--language", "--error-format",
                   "--threads", "--sema-threads", "--codegen-threads", "--emit", "-O",
                   "--profile", "-l", "-L", "--link", "--lib-dir", "--sysroot"):
            i += 1  # its value, if given separately
        i += 1
    return flags, inputs, None


def _is_fixture(rel: Path) -> bool:
    parts = rel.parts[:-1]
    return "inputs" in parts


# Trees that are not suites (Tests/README): oracle material for clang, hand-run
# scratch, self-checking programs run by their own scripts, the bug reproducers.
_NOT_SUITES = ("clang", "manual", "numeric_conformance")


def _is_suite(rel: Path) -> bool:
    return rel.parts[0] not in _NOT_SUITES and rel.parts[:2] != ("bugs", "triage")


def load_seeds(corpus: Path, filt: str | None, grep: str | None = None) -> tuple[list[Seed], dict[str, int]]:
    seeds: list[Seed] = []
    skipped: dict[str, int] = {}
    seen: set[bytes] = set()

    def skip(why: str) -> None:
        skipped[why] = skipped.get(why, 0) + 1

    for p in sorted(corpus.rglob("*.k")):
        rel = p.relative_to(corpus)
        if filt and not (re.search(filt, str(rel)) or fnmatch.fnmatch(str(rel), filt)):
            continue
        try:
            text = p.read_text(encoding="utf-8", errors="surrogateescape")
        except OSError:
            skip("unreadable")
            continue
        if grep and not re.search(grep, text, re.M):
            continue
        if not _is_suite(rel):
            skip("not in a suite")
            continue
        has_run = bool(_RUN.search(text))
        if not has_run and not _is_fixture(rel):
            skip("no RUN line and not a fixture")
            continue
        if not text.strip():
            skip("empty")
            continue
        h = hashlib.sha1(text.encode("utf-8", "surrogateescape")).digest()
        if h in seen:
            skip("duplicate text")
            continue
        seen.add(h)
        flags, inputs, why = parse_run(text, p) if has_run else ([], [], None)
        seeds.append(Seed(p, str(rel), text, flags, inputs, bool(_XFAIL.search(text)),
                          "-fduck-generics" in flags, why))
    return seeds, skipped


# --- Running the compiler ----------------------------------------------------

# One-line diagnostics as --error-format=basic prints them; an unlocated one
# (a driver error) has no file:line:col.
_DIAG = re.compile(
    r"^(?:(?P<file>[^\n]*?):(?P<line>\d+):(?P<col>\d+): )?"
    r"(?P<sev>fatal error|error|warning|note|remark|fatal) \[(?P<code>[A-Z]+\d+[A-Z])\]: (?P<msg>[^\n]*)$",
    re.M)
_ICE_CODE = re.compile(r"\[(" + "|".join(sorted(ICE_CODES)) + r")[A-Z]\]")
_ERROR_SEVS = ("error", "fatal error", "fatal")


@dataclasses.dataclass
class Result:
    rc: int | None  # None = timeout
    out: str
    secs: float

    def diags(self) -> list[re.Match]:
        return list(_DIAG.finditer(self.out))

    def errors(self) -> list[re.Match]:
        return [m for m in self.diags() if m["sev"] in _ERROR_SEVS]

    def has_error(self) -> bool:
        return bool(self.errors())

    def clean(self) -> bool:
        return self.rc == 0 and not self.has_error()


@dataclasses.dataclass
class Finding:
    oracle: str
    signature: str
    detail: str


class Runner:
    def __init__(self, kairo: Path, timeout: float, work: Path, extra: list[str]):
        self.kairo = kairo
        self.timeout = timeout
        self.work = work
        self.extra = extra
        # Diagnostics are compared as sets, so every one must be printed:
        # the default cap of 20 cuts a different 20 depending on order.
        self.base = [str(kairo), "--error-format=basic", "--threads=2", "--cmax-errors=0"]
        self.tool_root = kairo.resolve().parent.parent

    def tc_cmd(self, seed: Seed) -> list[str]:
        return self.base + ["--type-check-only"] + self._common(seed)

    def cg_cmd(self, seed: Seed, cache: str) -> list[str]:
        return self.base + ["-c", "--emit-scope=inputs", f"--cache-dir={cache}"] + self._common(seed)

    def _common(self, seed: Seed) -> list[str]:
        inc = ["-I", str(seed.dir)] if seed.dir.is_dir() else []
        return inc + seed.flags + self.extra + [seed.name] + [str(p) for p in seed.inputs]

    def run(self, cmd: list[str], d: str, timeout: float | None = None) -> Result:
        t0 = time.monotonic()
        # A session of its own, so a timeout kills clang and any other child
        # with the driver, not just the driver.
        p = subprocess.Popen(cmd, cwd=d, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, start_new_session=True)
        try:
            out, _ = p.communicate(timeout=timeout or self.timeout)
            rc = p.returncode
        except subprocess.TimeoutExpired:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            out, _ = p.communicate()
            rc = None
        return Result(rc, self._scrub(out, d), time.monotonic() - t0)

    @staticmethod
    def _scrub(raw: bytes, d: str) -> str:
        # Each run has its own directory; left in, no two outputs compare equal.
        # A program built for Windows ends its lines in CRLF, and the patterns
        # here anchor at "\n".
        out = raw.decode("utf-8", "replace").replace("\r\n", "\n")
        for p in {os.path.realpath(d), d}:
            out = out.replace(p + os.sep, "")
        return out

    def workdir(self, text: str, seed: Seed) -> str:
        self.work.mkdir(parents=True, exist_ok=True)
        d = tempfile.mkdtemp(prefix="ksf-", dir=self.work)
        Path(d, seed.name).write_text(text, encoding="utf-8", errors="surrogateescape")
        return d


# --- Classification ----------------------------------------------------------

_line_counts: dict[str, list[int] | None] = {}
_lc_lock = threading.Lock()


def _file_lines(path: str) -> list[int] | None:
    with _lc_lock:
        if path in _line_counts:
            return _line_counts[path]
    try:
        data = Path(path).read_bytes().split(b"\n")
        got = [len(l) for l in data]
    except OSError:
        got = None
    with _lc_lock:
        _line_counts[path] = got
    return got


_HEADER_EXT = (".h", ".hh", ".hpp", ".hxx", ".inc", ".def", ".ipp", ".tcc")


def _loc_check(r: Result, text: str, seed: Seed, runner: Runner, phase: str) -> list[Finding]:
    f: list[Finding] = []
    own = [len(l.encode("utf-8", "surrogateescape")) for l in text.split("\n")]
    for m in r.diags():
        if m["file"] is None:
            continue
        fn, ln, col = m["file"], int(m["line"]), int(m["col"])
        if fn == seed.name:
            lines = own
        else:
            ap = os.path.realpath(fn)
            is_header = fn.endswith(_HEADER_EXT) or "/include/" in fn or "/c++/" in fn
            # the seed's directory and every directory the flags name (-I of the test's RUN: line)
            roots = [str(seed.dir)] + [re.sub(r"^(-I|--include=)", "", w) for w in seed.flags + runner.extra]
            known = (any(os.path.isdir(r) and ap.startswith(os.path.realpath(r) + os.sep) for r in roots)
                     or ap.startswith(str(runner.tool_root) + os.sep)
                     or any(ap == str(p.resolve()) for p in seed.inputs)
                     or is_header or fn.startswith("<"))
            if not known:
                f.append(Finding("invariant", f"{phase} foreign-file {m['code']}",
                                 f"{m.group(0)}  (not the input, a seed sibling, the library or a header)"))
                break
            if is_header or fn.startswith("<"):
                continue
            lines = _file_lines(ap)
            if lines is None:
                f.append(Finding("invariant", f"{phase} missing-file {m['code']}", m.group(0)))
                break
        # Line and column are 1-based; one past the last character is a valid
        # caret (EOF, a missing token), hence +2.
        bad = ln < 1 or col < 1 or ln > len(lines) + 1
        if not bad and ln <= len(lines):
            bad = col > lines[ln - 1] + 2
        if bad:
            where = "input" if fn == seed.name else "library"
            f.append(Finding("invariant", f"{phase} loc-out-of-range {where} {m['code']}",
                             f"{m.group(0)}  (file has {len(lines)} lines)"))
            break
    seen: set[tuple] = set()
    for m in r.errors():
        if m["file"] is None:
            continue
        key = (m["file"], m["line"], m["col"], m["code"], m["msg"])
        if key in seen:
            f.append(Finding("invariant", f"{phase} duplicate-error {m['code']} {_norm(m['msg'])}",
                             f"printed twice: {m.group(0)}"))
            break
        seen.add(key)
    return f


_ICE_LINE = re.compile(r"^Kairo Internal Compiler Error: (.*?)(?:, at \S+:\d+:\d+)?$", re.M)


def _ice_message(out: str) -> str:
    """The compiler's own ICE line: an abort with no backtrace is otherwise
    keyed on the boilerplate under it, which every ICE prints alike."""
    m = _ICE_LINE.search(out)
    return _norm(m.group(1)) + "\n" if m else ""


def _basic_checks(r: Result, phase: str, oracles: set[str]) -> list[Finding]:
    if r.rc is None:
        return [Finding("hang", f"{phase} timeout", f"{phase}: no exit after {r.secs:.1f}s")] \
            if "hang" in oracles else []
    if r.rc < 0 or r.rc not in (0, 1) or _SANITIZER.search(r.out):
        return [Finding("crash", f"{phase} rc={r.rc}\n" + _ice_message(r.out) + _crash_sig(r.out),
                        f"{phase}: exit {r.rc}")] if "crash" in oracles else []
    f: list[Finding] = []
    ices = sorted(set(_ICE_CODE.findall(r.out)))
    if ices and "ice" in oracles:
        line = next(l for l in r.out.splitlines() if _ICE_CODE.search(l))
        f.append(Finding("ice", f"{phase} {','.join(ices)} {_norm(line.split(']:', 1)[-1])}", line.strip()))
    if "invariant" in oracles and (r.rc == 1) != r.has_error():
        f.append(Finding("invariant", f"{phase} rc={r.rc} has_error={r.has_error()}",
                         f"{phase}: exit status disagrees with reported errors"))
    return f


def _diag_set(r: Result) -> list[str]:
    return sorted(m.group(0) for m in r.diags())


def _snorm(s: str) -> str:
    """_norm, but a quoted run of punctuation is kept: `expected ')'` and
    `expected ';'` are different clang complaints, `'x'` and `'y'` are not."""
    s = re.sub(r"0x[0-9a-fA-F]+", "0x", s)
    s = re.sub(r"'[^'\n]*[A-Za-z0-9_][^'\n]*'", "'_'", s)
    s = re.sub(r"\d+", "N", s)
    return s.strip()


def _code_family(code: str) -> str:
    m = re.match(r"[A-Z]+", code)
    fam = m.group(0) if m else code
    # C0001.. are clang's own warning groups; CL001 is clang's unnamed errors.
    return "C" if re.fullmatch(r"C\d{4}[A-Z]", code) else fam


def accept_signature(cg: Result) -> tuple[str, str]:
    """Keyed on the first error only: later ones are usually its cascade."""
    errs = cg.errors()
    if not errs:
        return f"rc={cg.rc} no-error-line", "compile failed without an error line"
    e = errs[0]
    where = "header" if (e["file"] or "").endswith(_HEADER_EXT) else "kairo"
    return f"{_code_family(e['code'])} {e['code']} {_snorm(e['msg'])} @{where}", e.group(0)


@dataclasses.dataclass
class Outcome:
    findings: list[Finding]
    tc: Result | None = None
    tc_alt: Result | None = None
    cg: Result | None = None
    tc_clean: bool = False
    notes: list[str] = dataclasses.field(default_factory=list)

    def transcript(self) -> str:
        parts = []
        for name, r in (("type-check-only", self.tc), ("type-check-only --sema-threads=1", self.tc_alt),
                        ("compile (-c --emit-scope=inputs)", self.cg)):
            if r is not None:
                parts.append(f"===== {name}: rc={r.rc} {r.secs:.2f}s\n{r.out}")
        return "\n".join(parts)


def evaluate(runner: Runner, text: str, seed: Seed, oracles: set[str], nondet: bool,
             kals: "KalsPool | None" = None, keep: bool = False) -> Outcome:
    d = runner.workdir(text, seed)
    try:
        o = Outcome([])
        tc = runner.run(runner.tc_cmd(seed), d)
        o.tc = tc
        o.findings += _basic_checks(tc, "tc", oracles)
        if tc.rc not in (0, 1):
            return o
        if "invariant" in oracles:
            o.findings += _loc_check(tc, text, seed, runner, "tc")
        if nondet and "nondet" in oracles:
            # 4 against 1, not the run's own 2: more threads, more orders.
            a = runner.run(runner.tc_cmd(seed) + ["--sema-threads=4"], d)
            b = runner.run(runner.tc_cmd(seed) + ["--sema-threads=1"], d)
            o.tc_alt = b
            if a.rc in (0, 1) and b.rc in (0, 1) and (a.rc != b.rc or _diag_set(a) != _diag_set(b)):
                only_a = sorted(set(_diag_set(a)) - set(_diag_set(b)))
                only_b = sorted(set(_diag_set(b)) - set(_diag_set(a)))
                o.findings.append(Finding(
                    "nondet", f"rc {a.rc}/{b.rc} " + _norm(" ".join(
                        m.split("]:")[0].rsplit("[", 1)[-1] for m in (only_a + only_b)[:3])),
                    f"--sema-threads=4 only: {only_a[:3]}  --sema-threads=1 only: {only_b[:3]}"))
        if kals is not None and "kals" in oracles and KalsPool.comparable(seed, text):
            o.findings += kals.compare(Path(d, seed.name), tc, seed)
        o.tc_clean = tc.clean()
        if not o.tc_clean:
            return o
        if not ({"accept", "crash", "hang", "ice", "invariant"} & oracles):
            return o
        cache = os.path.join(d, "cache")
        cg = runner.run(runner.cg_cmd(seed, cache), d)
        o.cg = cg
        o.findings += _basic_checks(cg, "cg", oracles)
        if cg.rc in (0, 1):
            if "invariant" in oracles:
                o.findings += _loc_check(cg, text, seed, runner, "cg")
            if "accept" in oracles and not cg.clean():
                sig, detail = accept_signature(cg)
                if seed.duck and _code_family(sig.split()[0]) in ("CL", "C"):
                    o.notes.append("duck-generics: C++ checks generic bodies by design")
                else:
                    o.findings.append(Finding("accept", sig, detail))
        return o
    finally:
        if not keep:
            shutil.rmtree(d, ignore_errors=True)


# --- kals oracle -------------------------------------------------------------


class KalsPool:
    """One language server per worker thread, reused across files.

    Each file is opened in a fresh workspace folder of its own, the server's
    published diagnostics are compared with --type-check-only's as sets of
    (line, code). Messages are not compared: the server may word a note
    differently, and the location and code are what an editor shows.
    """

    def __init__(self, kals: Path, timeout: float, work: Path):
        sys.path.insert(0, str(ROOT / "Analyzer" / "Dev"))
        import lsp_client  # noqa: F401  (fail early when it is missing)
        self.kals = kals
        self.timeout = timeout
        self.work = work
        self.local = threading.local()
        self.all: list = []
        self.lock = threading.Lock()

    def _client(self):
        from lsp_client import Client
        c = getattr(self.local, "c", None)
        if c is None:
            # Every run's directory is under the work root, so one server
            # (workspace = that root) checks every file a worker hands it.
            self.work.mkdir(parents=True, exist_ok=True)
            c = Client(str(self.kals), str(self.work))
            c.start()
            self.local.c = c
            with self.lock:
                self.all.append(c)
        return c

    @staticmethod
    def comparable(seed: Seed, text: str) -> bool:
        """kals takes no command line: a seed whose meaning needs RUN flags,
        further inputs or a sibling module (-I) would differ for that alone."""
        if seed.flags or seed.inputs:
            return False
        roots = re.findall(r"^\s*(?:pub\s+)?import\s+([A-Za-z_]\w*)", text, re.M)
        headers = re.findall(r'^\s*ffi\s+"[^"]*"\s+import\s+"([^"]+)"', text, re.M)
        return (all(r in ("std", "builtin", "cxx") for r in roots)
                and not any((seed.dir / h).exists() for h in headers))

    def compare(self, path: Path, tc: Result, seed: Seed) -> list[Finding]:
        rel = str(path.relative_to(self.work))
        try:
            c = self._client()
            c.notes.clear()
            c.open(rel, path.read_text(encoding="utf-8", errors="surrogateescape"))
            # Lsp_client's settle() takes any entry's `$/kals/analysed`; a late
            # one for the previous file would end the wait before this one's.
            settled, end = False, time.time() + self.timeout
            while not settled and time.time() < end:
                settled = any(n["method"] == "$/kals/analysed" and n["params"].get("entry") == str(path)
                              and n["params"]["revision"] >= n["params"]["current"]
                              and n["params"].get("pending", 0) == 0 for n in c.notes)
                if not settled:
                    c.pump(0.05)
            diags = c.diagnostics(rel)
            c.notify("textDocument/didClose", {"textDocument": {"uri": c.uri(rel)}})
        except Exception as e:  # a dead server is a finding of its own
            self.local.c = None
            return [Finding("kals", f"kals-error {type(e).__name__}", repr(e)[:300])]
        if not settled or diags is None:
            return [Finding("kals", "kals-timeout", f"no analysed answer in {self.timeout}s")]
        want = {(int(m["line"]), m["code"]) for m in tc.diags()
                if m["file"] == seed.name and m["sev"] != "note"}
        got = {(d["range"]["start"]["line"] + 1, str(d.get("code", ""))) for d in diags
               if d.get("severity", 1) != 4}
        if want != got:
            miss, extra = sorted(want - got), sorted(got - want)
            codes = sorted({c for _, c in miss} | {c for _, c in extra})
            return [Finding("kals", "kals-differs " + " ".join(codes[:4]),
                            f"kairo only: {miss[:5]}  kals only: {extra[:5]}")]
        return []

    def shutdown(self) -> None:
        for c in self.all:
            try:
                c.stop()
            except Exception:
                c.p.kill()


# --- Mutator -----------------------------------------------------------------

KEYWORDS = set("""fn var let const if else for in while loop return class struct enum interface
union impl derives requires self Self true false null pub priv prot static inline unsafe match case
break continue import ffi as is type extend op eval yield async await try catch finally throw panic
defer sizeof alignof where macro module default delete thread extern""".split())
PRIMS = ["i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "isize", "usize", "f32", "f64",
         "bool", "char", "string"]
MODIFIERS = ["const", "pub", "priv", "static", "inline", "unsafe", "@move", "@copy", "@inout"]
OP_FAMILIES = [["+", "-", "*", "/", "%"], ["&", "|", "^", "<<", ">>"],
               ["==", "!=", "<", ">", "<=", ">="], ["&&", "||"],
               ["+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="]]
LITERALS = ["0", "1", "-1", "true", "false", "null", '"s"', "1.5", "'c'", "255", "0u8"]
_IDENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*$")
DECL_KW = {"class", "struct", "enum", "interface", "union", "type"}


def _is_ident(t: str) -> bool:
    return bool(_IDENT.match(t)) and t not in KEYWORDS


def _match(toks: list[str], i: int) -> int | None:
    """Index of the bracket closing the one at toks[i], or None."""
    pairs = {"(": ")", "[": "]", "{": "}", "<": ">"}
    o = toks[i]
    c = pairs[o]
    depth = 0
    for j in range(i, len(toks)):
        if toks[j] == o:
            depth += 1
        elif toks[j] == c:
            depth -= 1
            if depth == 0:
                return j
        elif o == "<" and toks[j] in ("{", ";", "=") :
            return None
    return None


def _ffi_mask(toks: list[str]) -> list[bool]:
    """True for tokens inside an ffi block: C++ owns that grammar."""
    mask = [False] * len(toks)
    sig = significant(toks)
    for k, i in enumerate(sig):
        if toks[i] == "ffi":
            for j in sig[k + 1:k + 4]:
                if toks[j] == "{":
                    e = _match(toks, j)
                    if e:
                        for x in range(i, e + 1):
                            mask[x] = True
                    break
    return mask


class Mutator:
    def __init__(self, seeds: list[Seed], rng_seed: int):
        self.seeds = seeds
        self.rng_seed = rng_seed
        self._decls: dict[int, list[str]] = {}
        self.ops = {
            "param_name": self.m_param_name, "modifier": self.m_modifier,
            "type_swap": self.m_type_swap, "binder": self.m_binder,
            "operator": self.m_operator, "expr": self.m_expr, "member": self.m_member,
            "clause": self.m_clause, "generic": self.m_generic, "splice": self.m_splice,
            "rename": self.m_rename,
        }

    # Each op takes (rng, toks) and returns new tokens, or None when the file
    # has nowhere to apply it.

    def _sig(self, toks):
        mask = _ffi_mask(toks)
        return [i for i in significant(toks) if not mask[i]]

    def _names(self, toks, sig):
        return sorted({toks[i] for i in sig if _is_ident(toks[i])})

    def _types(self, toks, sig):
        names = set()
        for k, i in enumerate(sig[:-1]):
            if toks[i] in DECL_KW and _is_ident(toks[sig[k + 1]]):
                names.add(toks[sig[k + 1]])
            if toks[i] in (":", "->") and _is_ident(toks[sig[k + 1]]):
                names.add(toks[sig[k + 1]])
        return sorted(names) + PRIMS

    def _fn_params(self, toks, sig):
        """(open paren, close paren, bodiless) for each fn signature."""
        out = []
        for k, i in enumerate(sig):
            if toks[i] != "fn":
                continue
            for j in sig[k + 1:k + 12]:
                if toks[j] == "(":
                    e = _match(toks, j)
                    if e is None:
                        break
                    rest = [x for x in sig if x > e]
                    bodiless = True
                    for x in rest:
                        if toks[x] == "{":
                            bodiless = False
                            break
                        if toks[x] in ("}", ";", "fn", "=") or "\n" in "".join(toks[e:x]):
                            break
                    out.append((j, e, bodiless))
                    break
                if toks[j] in ("{", ";"):
                    break
        return out

    def _split_params(self, toks, a, b):
        """Token index ranges of each top-level parameter between a and b."""
        parts, start, depth = [], a + 1, 0
        for x in range(a + 1, b):
            t = toks[x]
            if t in "([{<":
                depth += 1
            elif t in ")]}>":
                depth -= 1
            elif t == "," and depth == 0:
                parts.append((start, x))
                start = x + 1
        parts.append((start, b))
        return [(s, e) for s, e in parts if any(toks[y].strip() for y in range(s, e))]

    def m_param_name(self, rng, toks):
        sig = self._sig(toks)
        fns = self._fn_params(toks, sig)
        if not fns:
            return None
        bodiless = [f for f in fns if f[2]]
        a, b, _ = rng.choice(bodiless if bodiless and rng.random() < 0.75 else fns)
        params = self._split_params(toks, a, b)
        if not params:
            return None
        s, e = rng.choice(params)
        ps = [y for y in range(s, e) if toks[y].strip() and not toks[y].startswith(("//", "/*"))]
        words = [toks[y] for y in ps]
        if words and words[-1] in ("self",) or "self" in words[:3]:
            return None
        colon = next((k for k, y in enumerate(ps) if toks[y] == ":"), None)
        toks = list(toks)
        if colon is not None and colon >= 1 and _is_ident(toks[ps[colon - 1]]):
            # Drop the name: `x: T` -> `T`, modifiers kept.
            del toks[ps[colon - 1]:ps[colon] + 1]
            if toks[ps[colon - 1]: ps[colon - 1] + 1] == [" "]:
                del toks[ps[colon - 1]]
        else:
            # Add a name before the type, after any modifiers.
            k = 0
            while k < len(ps) and (toks[ps[k]] in MODIFIERS or toks[ps[k]] == "@"
                                   or (k and toks[ps[k - 1]] == "@")):
                k += 1
            if k >= len(ps):
                return None
            toks[ps[k]:ps[k]] = [rng.choice(["p", "other", "x", "rhs"]), ":", " "]
        return toks

    def m_modifier(self, rng, toks):
        sig = self._sig(toks)
        toks = list(toks)
        mods = [i for i in sig if toks[i] in ("const", "pub", "priv", "static", "inline", "unsafe")
                or (toks[i] in ("move", "copy", "inout") and i and toks[i - 1] == "@")]
        r = rng.random()
        if mods and r < 0.35:
            i = rng.choice(mods)
            lo = i - 1 if toks[i - 1] == "@" else i
            del toks[lo:i + 1]
            return toks
        if mods and r < 0.6:
            i = rng.choice(mods)
            lo = i - 1 if toks[i - 1] == "@" else i
            toks[lo:i + 1] = [rng.choice(MODIFIERS)]
            return toks
        spots = [i for k, i in enumerate(sig) if toks[i] in ("fn", "var", "let", "class", "struct", "self")
                 or (_is_ident(toks[i]) and k + 1 < len(sig) and toks[sig[k + 1]] == ":")]
        if not spots:
            return None
        i = rng.choice(spots)
        toks[i:i] = [rng.choice(MODIFIERS), " "]
        return toks

    def m_type_swap(self, rng, toks):
        sig = self._sig(toks)
        pos = [sig[k + 1] for k, i in enumerate(sig[:-1])
               if toks[i] in (":", "->", "<", ",") and _is_ident(toks[sig[k + 1]])
               and (toks[i] != "," or toks[i - 1:i] != [" "])
               and (toks[sig[k + 1]] in PRIMS or toks[sig[k + 1]][:1].isupper())]
        if not pos:
            return None
        i = rng.choice(pos)
        toks = list(toks)
        t = toks[i]
        r = rng.random()
        if r < 0.4:
            toks[i] = rng.choice([x for x in self._types(toks, sig) if x != t] or PRIMS)
        elif r < 0.55:
            toks[i] = "*" + t
        elif r < 0.7:
            toks[i] = t + "?"
        elif r < 0.8:
            toks[i] = "[" + t + "]"
        elif r < 0.9 and toks[i - 1] == "*":
            toks[i - 1] = "unsafe *"
        elif toks[i - 1] == "*":
            toks[i - 1] = ""
        else:
            toks[i] = "[" + t + "; 4]"
        return toks

    def m_binder(self, rng, toks):
        sig = self._sig(toks)
        spots = []
        for k, i in enumerate(sig):
            if toks[i] != "for":
                continue
            j = next((m for m in range(k + 1, min(k + 5, len(sig))) if toks[sig[m]] == "in"), None)
            if j is None:
                continue
            words = [toks[sig[m]] for m in range(k + 1, j)]
            name = next((w for w in words if _is_ident(w)), None)
            if name and set(words) <= {name, "*", "const", "unsafe"}:
                spots.append((sig[k + 1], sig[j - 1], name))
        if not spots:
            return None
        a, b, name = rng.choice(spots)
        toks = list(toks)
        toks[a:b + 1] = [rng.choice([name, "*" + name, "const " + name, "const *" + name,
                                     "unsafe *" + name])]
        return toks

    def m_operator(self, rng, toks):
        sig = self._sig(toks)
        spots = []
        for k in range(1, len(sig) - 1):
            i = sig[k]
            t = toks[i]
            fam = next((f for f in OP_FAMILIES if t in f), None)
            if fam is None:
                continue
            # Binary context only: spaced on both sides, and an operand
            # before it (keeps pointer `*`, address `&` and generics `<>` out).
            if not (toks[i - 1].isspace() and toks[i + 1].isspace()):
                continue
            prev = toks[sig[k - 1]]
            if not (_IDENT.match(prev) or prev[:1].isdigit() or prev in (")", "]", '"') or prev.endswith('"')):
                continue
            if prev in ("op", "fn"):
                continue
            spots.append((i, fam))
        if not spots:
            return None
        i, fam = rng.choice(spots)
        toks = list(toks)
        pool = fam if rng.random() < 0.85 else [o for f in OP_FAMILIES[:4] for o in f]
        toks[i] = rng.choice([o for o in pool if o != toks[i]])
        return toks

    def _uses(self, toks, sig):
        out = []
        for k in range(1, len(sig) - 1):
            i = sig[k]
            if not _is_ident(toks[i]):
                continue
            prev, nxt = toks[sig[k - 1]], toks[sig[k + 1]]
            if prev in (".", "::", "fn", "var", "let", "const", "class", "struct", "enum",
                        "interface", "import", ":", "->", "type", "union", "@", "for") or nxt in (":", "::", "{"):
                continue
            if prev in ("=", "(", ",", "return", "[", "+", "-", "*", "/", "==", "!=", "<", ">",
                        "&&", "||", "+=", "-=", "!"):
                out.append((k, i))
        return out

    def m_expr(self, rng, toks):
        sig = self._sig(toks)
        uses = self._uses(toks, sig)
        if not uses:
            return None
        k, i = rng.choice(uses)
        toks = list(toks)
        names = [n for n in self._names(toks, sig) if n != toks[i]]
        fns = sorted({toks[sig[m + 1]] for m, x in enumerate(sig[:-1])
                      if toks[x] == "fn" and _is_ident(toks[sig[m + 1]])})
        r = rng.random()
        if r < 0.5:
            toks[i] = rng.choice(LITERALS)
        elif r < 0.75 and fns:
            toks[i] = rng.choice(fns) + "()"
        elif names:
            toks[i] = rng.choice(names)
        else:
            return None
        return toks

    def _items(self, lines: list[str], top: bool) -> list[tuple[int, int]]:
        """Line spans of declarations: at depth 0 (top) or inside a body."""
        spans, depth = [], 0
        decl = re.compile(r"^\s*((pub|priv|prot|static|const|inline|unsafe|eval|@\w+(\([^)]*\))?)\s+)*"
                          r"(fn|var|let|const|static|class|struct|enum|interface|union|extend|type|case)\b"
                          r"|^\s*[A-Za-z_]\w*\s*:")
        i = 0
        while i < len(lines):
            line = lines[i]
            code = re.sub(r'"(\\.|[^"\\])*"|//.*', "", line)
            want = depth == 0 if top else depth >= 1
            if want and decl.match(code) and not line.lstrip().startswith("//"):
                d, j = 0, i
                while j < len(lines):
                    c = re.sub(r'"(\\.|[^"\\])*"|//.*', "", lines[j])
                    d += c.count("{") - c.count("}")
                    if d <= 0 and (j > i or "{" not in c or d == 0):
                        break
                    j += 1
                if j < len(lines) and d <= 0:
                    spans.append((i, j))
            depth += code.count("{") - code.count("}")
            i += 1
        return spans

    def m_member(self, rng, toks):
        lines = "".join(toks).split("\n")
        spans = self._items(lines, top=False)
        if not spans:
            return None
        a, b = rng.choice(spans)
        if rng.random() < 0.5:
            lines[b + 1:b + 1] = lines[a:b + 1]
        else:
            del lines[a:b + 1]
        return tokenize("\n".join(lines))

    def m_clause(self, rng, toks):
        sig = self._sig(toks)
        spots = [k for k, i in enumerate(sig) if toks[i] in ("impl", "derives", "requires")]
        if not spots:
            return None
        k = rng.choice(spots)
        i = sig[k]
        toks = list(toks)
        # The clause runs to the next `{`, `>`, newline or `,` at depth 0.
        end, depth = k + 1, 0
        while end < len(sig):
            t = toks[sig[end]]
            if t in "([":
                depth += 1
            elif t in ")]":
                if depth == 0:
                    break
                depth -= 1
            elif depth == 0 and (t in ("{", ">", ";", "where") or (t == "," and toks[i] != "requires")
                                 or "\n" in "".join(toks[sig[end - 1]:sig[end]])):
                break
            end += 1
        if end == k + 1:
            return None
        names = [m for m in range(k + 1, end) if _is_ident(toks[sig[m]])]
        r = rng.random()
        if r < 0.4 or not names:
            del toks[i:sig[end - 1] + 1]           # drop the whole clause
        elif r < 0.7:
            m = rng.choice(names)                 # duplicate one entry
            toks[sig[m] + 1:sig[m] + 1] = [", ", toks[sig[m]]]
        else:
            m = rng.choice(names)                 # point it at another name
            ifaces = [toks[sig[x + 1]] for x, y in enumerate(sig[:-1])
                      if toks[y] in ("interface", "class", "struct") and _is_ident(toks[sig[x + 1]])]
            toks[sig[m]] = rng.choice(ifaces or PRIMS)
        return toks

    def m_generic(self, rng, toks):
        sig = self._sig(toks)
        spots = []
        for k in range(len(sig) - 2):
            i = sig[k]
            if toks[i] in ("fn", "class", "struct") and _is_ident(toks[sig[k + 1]]):
                spots.append((k, "name"))
            if toks[i] in ("fn", "class", "struct", "interface") and toks[sig[k + 1]] == "<":
                spots.append((k, "pre"))
            if toks[i] in ("class", "struct", "interface", "fn") and _is_ident(toks[sig[k + 1]]) \
                    and toks[sig[k + 2]] == "<":
                spots.append((k + 1, "post"))
        if not spots:
            return None
        k, kind = rng.choice(spots)
        toks = list(toks)
        i = sig[k + 1]
        if kind == "name":
            # Make it generic: `fn <T> f(` (the spec's form) or `class C<T>`.
            if toks[sig[k]] == "fn":
                toks[i:i] = [rng.choice(["<T> ", "<T impl Copy> ", "<T, U> "])]
            else:
                toks[i + 1:i + 1] = [rng.choice(["<T>", "<T, U>"])]
            return toks
        if toks[i] != "<":
            return None
        e = _match(toks, i)
        if e is None:
            return None
        if rng.random() < 0.7:
            del toks[i:e + 1]                     # strip the generics
        else:
            toks[e:e] = [", Extra"]              # one more parameter
        return toks

    def _top_decls(self, idx: int) -> list[str]:
        if idx not in self._decls:
            lines = self.seeds[idx].text.split("\n")
            self._decls[idx] = ["\n".join(lines[a:b + 1]) for a, b in self._items(lines, top=True)
                                if b - a < 60 and not lines[a].lstrip().startswith(("import", "ffi"))]
        return self._decls[idx]

    def m_splice(self, rng, toks):
        for _ in range(8):
            decls = self._top_decls(rng.randrange(len(self.seeds)))
            if decls:
                break
        else:
            return None
        piece = rng.choice(decls)
        lines = "".join(toks).split("\n")
        tops = self._items(lines, top=True)
        at = rng.choice([b + 1 for _, b in tops] or [len(lines)])
        lines[at:at] = [piece]
        return tokenize("\n".join(lines))

    def m_rename(self, rng, toks):
        sig = self._sig(toks)
        idents = [i for i in sig if _is_ident(toks[i]) and toks[i] not in PRIMS]
        names = self._names(toks, sig)
        if not idents or len(names) < 2:
            return None
        i = rng.choice(idents)
        toks = list(toks)
        toks[i] = rng.choice([n for n in names if n != toks[i]])
        return toks

    def mutate(self, rng: random.Random, text: str, allowed: list[str]) -> tuple[str, list[str]] | None:
        toks = tokenize(text)
        applied = []
        for _ in range(rng.choice([1, 1, 1, 2])):
            for _attempt in range(6):
                name = rng.choice(allowed)
                got = self.ops[name](rng, toks)
                if got is not None and got != toks:
                    toks = got
                    applied.append(name)
                    break
        if not applied:
            return None
        return "".join(toks), applied


# --- Minimizer ---------------------------------------------------------------


def ddmin_text(still, text: str) -> str:
    """ddmin over lines, then over tokens. `still(candidate)` says the finding is kept; it also
    owns the evaluation budget (False once spent), so the loops end when it runs out."""

    def ddmin(units: list[str], join) -> list[str]:
        n = 2
        while len(units) >= 2:
            chunk = max(1, len(units) // n)
            progressed = False
            for i in range(0, len(units), chunk):
                cand = units[:i] + units[i + chunk:]
                if cand and still(join(cand)):
                    units, n, progressed = cand, max(n - 1, 2), True
                    break
            if not progressed:
                if chunk == 1:
                    break
                n = min(len(units), n * 2)
        return units

    lines = ddmin(text.split("\n"), "\n".join)
    text = "\n".join(lines)
    # Each unit is a token with the whitespace after it, so joining them
    # gives back the text exactly; a cut that fuses two neighbours is just a
    # candidate the predicate rejects. (Re-spacing every token would return
    # a text never tested when no cut succeeds: `op []=` is not `op [ ] =`.)
    units: list[str] = []
    for t in tokenize(text):
        if units and not (t.strip() and not t.startswith(("//", "/*"))):
            units[-1] += t
        else:
            units.append(t)
    units = ddmin(units, "".join)
    return "".join(units).rstrip() + "\n"


def minimize(runner: Runner, text: str, seed: Seed, want: Finding, oracles: set[str], budget: int) -> str:
    """Keeps the oracle AND its signature.

    Matching the signature stops a finding from being minimized into a
    different, shallower one; for accept the predicate also needs
    --type-check-only to stay clean, which evaluate() requires anyway.
    """
    nondet = want.oracle == "nondet"

    def still(cand: str) -> bool:
        nonlocal budget
        if budget <= 0 or not cand.strip():
            return False
        budget -= 1
        got = evaluate(runner, cand, seed, oracles, nondet)
        return any(g.oracle == want.oracle and g.signature == want.signature for g in got.findings)

    return ddmin_text(still, text)


# --- Findings store ----------------------------------------------------------


class Store:
    def __init__(self, out: Path):
        self.out = out
        self.lock = threading.Lock()
        self.seen: dict[tuple[str, str], int] = {}
        self.pending: set[tuple[str, str]] = set()
        self.failed: dict[tuple[str, str], int] = {}
        self.dropped = 0
        for p in glob.glob(str(out / "*" / "*" / "signature.txt")):
            sp = Path(p)
            self.seen[(sp.parent.parent.name, sp.read_text())] = 0

    def dirof(self, f: Finding) -> Path:
        return self.out / f.oracle / hashlib.sha1(f.signature.encode()).hexdigest()[:10]

    def claim(self, f: Finding) -> str:
        """'new' the first time, 'sample' for a later hit, 'skip' otherwise."""
        key = (f.oracle, f.signature)
        with self.lock:
            if key in self.pending or self.failed.get(key, 0) >= 3:
                return "skip"
            if key in self.seen:
                self.seen[key] += 1
                return "sample" if self.seen[key] <= 3 else "skip"
            self.pending.add(key)
            return "new"

    def settle(self, f: Finding, confirmed: bool) -> Path | None:
        key = (f.oracle, f.signature)
        with self.lock:
            self.pending.discard(key)
            if not confirmed:
                self.failed[key] = self.failed.get(key, 0) + 1
                self.dropped += 1
                return None
            self.seen[key] = 0
            d = self.dirof(f)
            d.mkdir(parents=True, exist_ok=True)
            (d / "signature.txt").write_text(f.signature)
            return d


def confirm(runner: Runner, text: str, seed: Seed, f: Finding, oracles: set[str]) -> bool:
    """Three in a row. A nondet hit needs a disagreement in each of three
    rounds of up to four tries: a race that shows once is the line-index
    race class, not a finding until it shows again."""
    for _ in range(3):
        tries = 4 if f.oracle == "nondet" else 1
        if not any(any(g.oracle == f.oracle and g.signature == f.signature
                       for g in evaluate(runner, text, seed, oracles, f.oracle == "nondet").findings)
                   for _ in range(tries)):
            return False
    return True


_README = {
    "accept": "--type-check-only accepts this program, but compiling it through C++ fails",
    "crash": "the compiler dies by a signal or an unexpected exit code",
    "hang": "the compiler does not finish within the timeout",
    "ice": "the compiler reports an internal compiler error",
    "nondet": "--sema-threads=1 and --sema-threads=4 report different diagnostics",
    "invariant": "a diagnostic contract breaks (exit status, location or a repeated error)",
    "kals": "the language server and --type-check-only disagree on the diagnostics",
}


def write_repro(d: Path, runner: Runner, seed: Seed, f: Finding) -> None:
    q = shlex.quote
    tc = '"$KAIRO" ' + " ".join(q(w) for w in runner.tc_cmd(seed)[1:])
    cg = '"$KAIRO" ' + " ".join(q(w) for w in runner.cg_cmd(seed, '"$t/cache"')[1:]).replace(
        q('--cache-dir="$t/cache"'), '--cache-dir="$t/cache"')
    name = q(seed.name)
    body = [
        "#!/bin/sh",
        f"# {f.oracle}: {_README[f.oracle]}.",
        "# Usage: ./repro.sh [file.k]   (default min.k; exit 1 when the finding reproduces)",
        "# The input is compiled under its seed's file name, in a directory of its own.",
        "# KAIRO=/path/to/kairo ./repro.sh checks another compiler.",
        f"KAIRO=${{KAIRO:-{q(str(runner.kairo))}}}",
        'here=$(cd "$(dirname "$0")" && pwd)',
        'src=$(cd "$(dirname "${1:-$here/min.k}")" && pwd)/$(basename "${1:-min.k}")',
        't=$(mktemp -d)',
        "trap 'rm -rf \"$t\"' EXIT",
        f'cp "$src" "$t"/{name}',
        'cd "$t"',
        f"{tc} > tc.txt 2>&1; tc=$?",
        "cat tc.txt",
    ]
    if f.oracle == "nondet":
        body += [
            "i=0; while [ $i -lt 8 ]; do i=$((i+1))",
            f"  {tc} --sema-threads=4 2>&1 | sort > a.txt",
            f"  {tc} --sema-threads=1 2>&1 | sort > b.txt",
            '  if ! cmp -s a.txt b.txt; then diff a.txt b.txt; echo "REPRODUCED (try $i)"; exit 1; fi',
            "done",
            'echo "not reproduced in 8 tries"; exit 0',
        ]
    elif f.oracle != "accept":
        body += [
            f"# Signature: {f.signature.splitlines()[0]}",
            'case $tc in 0|1) ;; *) echo "REPRODUCED: type-check-only exit $tc"; exit 1;; esac',
            "grep -qE '\\[(I002|I003|I011|I102)[A-Z]\\]' tc.txt && { echo 'REPRODUCED: ICE in type-check-only'; exit 1; }",
        ]
        if f.signature.startswith("cg "):
            body += [
                f"{cg} > cg.txt 2>&1; cg=$?",
                "cat cg.txt",
                'case $cg in 0|1) ;; *) echo "REPRODUCED: compile exit $cg"; exit 1;; esac',
                "grep -qE '\\[(I002|I003|I011|I102)[A-Z]\\]' cg.txt && { echo 'REPRODUCED: ICE in the compile'; exit 1; }",
            ]
        body += ['echo "not reproduced (an invariant or kals finding: compare the output with out.txt)"; exit 0']
    else:
        body += [
            "if grep -qE ' (error|fatal error|fatal) \\[' tc.txt; then echo 'type-check-only reports an error: not reproduced'; exit 0; fi",
            f"{cg} > cg.txt 2>&1; cg=$?",
            "cat cg.txt",
            'case $cg in 0) echo "compile clean: not reproduced"; exit 0;; 1) ;; *) echo "REPRODUCED: compile exit $cg"; exit 1;; esac',
            "grep -qE ' (error|fatal error|fatal) \\[' cg.txt && { echo 'REPRODUCED: type-check-only is clean, the compile fails'; exit 1; }",
            'echo "exit 1 without an error line: REPRODUCED"; exit 1',
        ]
    (d / "repro.sh").write_text("\n".join(body) + "\n")
    os.chmod(d / "repro.sh", 0o755)


def save(d: Path, runner: Runner, text: str, seed: Seed, o: Outcome, f: Finding, oracles: set[str],
         min_budget: int, mutations: list[str]) -> None:
    (d / "orig.k").write_text(text, encoding="utf-8", errors="surrogateescape")
    (d / "out.txt").write_text(f"detail: {f.detail}\nseed: {seed.rel}\nflags: {' '.join(seed.flags)}\n"
                               f"mutations: {', '.join(mutations) or 'none (the seed itself)'}\n\n"
                               + o.transcript())
    write_repro(d, runner, seed, f)
    m = minimize(runner, text, seed, f, oracles, min_budget) if min_budget > 0 else text
    (d / "min.k").write_text(m, encoding="utf-8", errors="surrogateescape")
    (d / "README").write_text(f"{_README[f.oracle]}: {f.signature.splitlines()[0]} "
                              f"(seed {seed.rel}{', mutated: ' + '+'.join(mutations) if mutations else ''})\n")
    (d / "seed.json").write_text(json.dumps({"seed": seed.rel, "name": seed.name, "dir": str(seed.dir),
                                             "flags": seed.flags, "inputs": [str(p) for p in seed.inputs],
                                             "mutations": mutations}, indent=1))


def save_sample(d: Path, text: str, seed: Seed, mutations: list[str]) -> None:
    s = d / "samples"
    s.mkdir(exist_ok=True)
    n = len(list(s.glob("*.k"))) + 1
    if n > 3:
        return
    (s / f"sample{n}.k").write_text(f"// seed: {seed.rel} mutations: {'+'.join(mutations) or 'none'}\n" + text,
                                    encoding="utf-8", errors="surrogateescape")


# --- Main loop ---------------------------------------------------------------


def find_kairo(arg: str | None) -> Path:
    if arg:
        return Path(arg).resolve()
    if os.environ.get("KAIRO_BIN"):
        return Path(os.environ["KAIRO_BIN"]).resolve()
    # Release by default, as lit; a worktree has none, so also the main
    # checkout's (the git common dir's parent).
    roots = [ROOT]
    try:
        common = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--git-common-dir"],
                                capture_output=True, text=True).stdout.strip()
        if common:
            roots.append((ROOT / common).resolve().parent)
    except OSError:
        pass
    hits = [h for r in roots for h in sorted(glob.glob(str(r / "build" / "*" / "release" / "bin" / "kairo")))]
    # Cross builds sit beside the host's; only one of this machine's arch runs.
    import platform
    host = f"{platform.machine()}-{sys.platform.rstrip('0123456789')}"
    hits = [h for h in hits if f"/build/{host}-" in h.replace(os.sep, "/")] or hits
    if not hits:
        sys.exit("sema_fuzz: no build/<triple>/release/bin/kairo; pass --kairo or KAIRO_BIN")
    return Path(max(hits, key=os.path.getmtime))  # the newest, as lit picks


def bin_key(p: Path) -> str:
    st = p.stat()
    return hashlib.sha1(f"{p.resolve()}|{st.st_mtime_ns}|{st.st_size}".encode()).hexdigest()[:16]


class SeedCache:
    """Per-binary record of seed outcomes: clean ones are not run again."""

    def __init__(self, out: Path, kairo: Path, oracles: set[str], enabled: bool):
        self.path = out / ".cache" / f"seeds-{bin_key(kairo)}.json"
        self.lock = threading.Lock()
        self.data: dict[str, dict] = {}
        self.enabled = enabled
        self.oracles = ",".join(sorted(oracles))
        if self.path.is_file():
            try:
                self.data = json.loads(self.path.read_text())
            except ValueError:
                self.data = {}

    def key(self, seed: Seed) -> str:
        return hashlib.sha1((seed.text + "\0" + " ".join(seed.flags) + "\0" + self.oracles)
                            .encode("utf-8", "surrogateescape")).hexdigest()

    def get(self, seed: Seed) -> dict | None:
        return self.data.get(self.key(seed)) if self.enabled else None

    def tc_clean(self, seed: Seed) -> bool | None:
        got = self.data.get(self.key(seed))
        return None if got is None else got.get("tc_clean")

    def put(self, seed: Seed, rec: dict) -> None:
        with self.lock:
            self.data[self.key(seed)] = rec

    def flush(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.lock:
            tmp = self.path.with_suffix(".tmp")
            tmp.write_text(json.dumps(self.data))
            tmp.replace(self.path)


# --- Feature-crossing generator ------------------------------------------------
#
# --cross writes small valid programs that combine two to four features each:
# generic functions and classes, `extend` blocks, `impl` bounds, f-strings,
# `T?` with narrowing, `??` and `unwrap!`, move-only values, `fn op finally`,
# `eval` value parameters, closures, tuples, slices, fixed arrays, `panic`
# functions, enums, vectors, maps, associated types, and a class and a template
# from a C++ header. Every generic call is written twice, in two programs that
# must behave alike: arguments inferred (`f(x)`) and arguments written
# (`f<T>(x)`). A program returns an exit code the generator computes while it
# writes it.
#
# Oracles, per program pair:
#   crash      a signal, an exit code other than 0 or 1 from the compiler, or an I-code
#   backend    --type-check-only is clean, the build is not (a CL or C code, or clang)
#   verdict    one form type-checks and the other does not
#   reject     both forms fail to type-check (the generator writes only valid programs,
#              so this is a compiler bug or a generator bug)
#   twin-exit  the two forms build and exit differently
#   wrong-exit both forms exit with another code than the generator computed
#   hang       the compiler ran past --timeout
#
# Findings are bucketed by oracle and by the first error's code and message with
# names and numbers removed; a bucket keeps its smallest program. At the end of a run each
# crash, ice, backend and reject bucket is reduced (ddmin over lines, then tokens, keeping the
# oracle and the signature) to min.k with a repro.sh, within --min-budget evaluations; verdict,
# twin-exit and wrong-exit findings need both forms and keep the generated pair. Every run, in
# either mode, ends by writing SUMMARY.md and summary.json under --out: one row per bucket, NEW
# unless --known lists its id.


@dataclasses.dataclass
class XType:
    name: str
    mk: "callable"  # (k, written) -> expression building a fresh value
    val: "callable"  # k -> what sc() returns for mk(k)
    copy: bool
    ext: str | None  # body of `fn sc(const self) -> i32`; None: not an `impl Sc`
    pre: tuple = ()  # prelude declarations this type needs
    ordered: bool = False  # has `<`
    eq: bool = False  # has `==`
    key: bool = False  # a Copyable map key
    add: bool = False  # impl Add
    shown: int | None = None  # length of f"{x}" for mk(k) when it has no k-dependence


_VEC = "fn mkv(k: i32) -> [i32] { var v: [i32] = [k, 1]; return v }\n"
_PT = ("class Pt {\n    pub var x: i32\n    pub var y: i32\n"
       "    pub fn Pt(self, x: i32, y: i32) { self.x = x; self.y = y }\n}\n")
_OWN = ("class Own {\n    pub var id: i32\n    pub fn Own(self, id: i32) { self.id = id }\n"
        "    @move\n    pub fn Own(self, other: Self) { self.id = other.id; other.id = -1 }\n}\n")
_PLAIN = "class Plain { pub fn Plain(self) { } }\n"
_V2 = ("class V2 {\n    pub var x: i32\n    pub fn V2(self, x: i32) { self.x = x }\n"
       "    pub fn op + (const self, const o: Self) -> Self { return V2(self.x + o.x) }\n}\n"
       "extend V2 impl Add { }\n")
_WRAP = ("class <U> W {\n    pub var v: U\n    pub fn W(self, v: U) { self.v = v }\n}\n"
         "extend <U impl Sc> W<U> impl Sc { fn sc(const self) -> i32 { return self.v.sc() + 1 } }\n")
_CXX_H = """#pragma once
class CxxBox {
public:
    int v;
    CxxBox(int v) : v(v) {}
    int get() const { return v; }
};
template <class T> struct CxxW {
    T v;
    CxxW(T v) : v(v) {}
    T get() const { return v; }
};
"""
_CXX_IMPORT = 'ffi "c++" import "cross_cxx.h"\n'

XTYPES = [
    XType("i32", lambda k, w: str(k), lambda k: k, True, "self", ordered=True, eq=True, key=True, add=True),
    XType("i64", lambda k, w: f"{k} as i64", lambda k: k, True, "self as i32", ordered=True, eq=True, key=True, add=True),
    XType("u8", lambda k, w: f"{k} as u8", lambda k: k, True, "self", ordered=True, eq=True, key=True),
    XType("bool", lambda k, w: "true" if k % 2 else "false", lambda k: k % 2, True,
          "if self { return 1 }\n    return 0", eq=True),
    XType("f64", lambda k, w: f"{k}.0", lambda k: k, True, "self as i32", ordered=True, eq=True, add=True),
    XType("V2", lambda k, w: f"V2({k})", lambda k: k, True, "self.x", (_V2,), add=True),
    XType("string", lambda k, w: '"' + "a" * k + '"', lambda k: k, False, "self.size() as i32", ordered=True, eq=True),
    XType("[i32]", lambda k, w: f"mkv({k})", lambda k: k, False, "self[0]", (_VEC,), eq=True),
    XType("Pt", lambda k, w: f"Pt({k}, 1)", lambda k: k, True, "self.x", (_PT,)),
    XType("Own", lambda k, w: f"Own({k})", lambda k: k, False, "self.id", (_OWN,)),
    XType("CxxBox", lambda k, w: f"CxxBox({k})", lambda k: k, True, "self.get()", (_CXX_IMPORT,)),
    XType("CxxW<i32>", lambda k, w: f"CxxW<i32>({k})", lambda k: k, True, "self.get()", (_CXX_IMPORT,)),
]
_WEIGHT = [4, 2, 2, 1, 2, 2, 4, 3, 3, 4, 2, 2]
# Takes no `impl Sc`: only a template that tests the bound picks it.
PLAIN_TYPE = XType("Plain", lambda k, w: "Plain()", lambda k: 40, True, None, (_PLAIN,))


def wrapped(t: XType) -> XType:
    """W<t>: a generic class whose `impl Sc` comes from a generic `extend`."""
    return XType(f"W<{t.name}>", lambda k, w: f"W<{t.name}>({t.mk(k, w)})" if w else f"W({t.mk(k, w)})",
                 lambda k: t.val(k) + 1, t.copy, None, t.pre + (_WRAP,))


class Gen:
    """One program: the types and declarations it needs and its snippets."""

    def __init__(self, rng: random.Random):
        self.rng = rng
        self.used: dict[str, XType] = {}

    def ty(self, plain: bool = False, want=None) -> XType:
        if plain:
            t = PLAIN_TYPE
        else:
            pool = [(t, w) for t, w in zip(XTYPES, _WEIGHT) if want is None or want(t)]
            t = self.rng.choices([t for t, _ in pool], [w for _, w in pool])[0]
            if want is None:
                for _ in range(2):
                    if self.rng.random() < 0.2:
                        self.used[t.name] = t
                        t = wrapped(t)
        self.used[t.name] = t
        return t

    def k(self) -> int:
        return self.rng.randint(1, 9)

    def pick(self, *opts):
        return self.rng.choice(opts)


def _call(name: str, targs: list[str], args: str, w: bool, partial: bool = False) -> str:
    if partial and len(targs) > 1:
        targs = targs[:1]  # the rest is inferred
    return f"{name}<{', '.join(targs)}>({args})" if w and targs else f"{name}({args})"


# A snippet is (declarations, body(written) -> lines of a function returning i32, value).


def s_bound(g: Gen, n: int):
    t, k, c = g.ty(), g.k(), g.k()
    form = g.pick("fstr", "fspec", "plain")
    if form == "fstr":
        decls = f'fn <U impl Sc> run{n}(const x: U) -> i32 {{ var s = f"{{x.sc()}}-{c}"; return s.size() as i32 }}\n'
        val = len(str(t.val(k))) + 1 + len(str(c))
    elif form == "fspec":
        decls = f'fn <U impl Sc> run{n}(const x: U) -> i32 {{ var s = f"[{{x.sc():>5}}]"; return s.size() as i32 }}\n'
        val = 7
    else:
        decls = f"fn <U impl Sc> run{n}(const x: U) -> i32 {{ return x.sc() + {c} }}\n"
        val = t.val(k) + c
    if g.pick(0, 1):
        return decls, lambda w: [f"var a{n} = {t.mk(k, w)}", f"v += {_call(f'run{n}', [t.name], f'a{n}', w)}"], val
    return decls, lambda w: [f"v += {_call(f'run{n}', [t.name], t.mk(k, w), w)}"], val


def s_consume(g: Gen, n: int):
    t, k, c = g.ty(), g.k(), g.k()
    decls = f"fn <U impl Sc> eat{n}(x: U) -> i32 {{ var y = x; return y.sc() + {c} }}\n"
    return decls, lambda w: [f"v += {_call(f'eat{n}', [t.name], t.mk(k, w), w)}"], t.val(k) + c


def s_nullable(g: Gen, n: int):
    t, k1, k2 = g.ty(), g.k(), g.k()
    some = g.pick(True, False)
    form = g.pick("narrow", "coalesce", "early", "unwrap")
    if form == "narrow":
        decls = f"fn <U impl Sc> nn{n}(p: U?, d: U) -> i32 {{ if p? {{ return p.sc() }}\n    return d.sc() + 50 }}\n"
    elif form == "coalesce":
        decls = f"fn <U impl Sc> nn{n}(p: U?, d: U) -> i32 {{ var r = p ?? d\n    return r.sc() }}\n"
    elif form == "early":
        decls = f"fn <U impl Sc> nn{n}(p: U?, d: U) -> i32 {{ if p == null {{ return d.sc() + 50 }}\n    return p.sc() }}\n"
    else:
        some = True
        decls = f"fn <U impl Sc> nn{n}(p: U?, d: U) -> i32 {{ return unwrap!(p).sc() }}\n"
    val = t.val(k1) if some else t.val(k2) + (0 if form == "coalesce" else 50)
    return decls, lambda w: [f"var p{n}: {t.name}? = {t.mk(k1, w) if some else 'null'}",
                             f"v += {_call(f'nn{n}', [t.name], f'p{n}, {t.mk(k2, w)}', w)}"], val


def s_gclass(g: Gen, n: int):
    t, k, c = g.ty(), g.k(), g.k()
    decls = (f"class <U> Box{n} {{\n    pub var v: U\n    pub fn Box{n}(self, v: U) {{ self.v = v }}\n}}\n"
             f"extend <U impl Sc> Box{n}<U> {{ pub fn total(const self) -> i32 = self.v.sc() + {c} }}\n"
             f"fn <U impl Sc> tot{n}(const b: Box{n}<U>) -> i32 {{ return b.total() }}\n")
    return decls, lambda w: [f"var b{n} = {_call(f'Box{n}', [t.name], t.mk(k, w), w)}",
                             f"v += b{n}.total() + {_call(f'tot{n}', [t.name], f'b{n}', w)}"], 2 * (t.val(k) + c)


def s_pair(g: Gen, n: int):
    a, b, k1, k2 = g.ty(), g.ty(), g.k(), g.k()
    decls = (f"class <A, B> Pair{n} {{\n    pub var a: A\n    pub var b: B\n"
             f"    pub fn Pair{n}(self, a: A, b: B) {{ self.a = a; self.b = b }}\n}}\n"
             f"fn <A impl Sc, B impl Sc> psum{n}(const p: Pair{n}<A, B>) -> i32 {{ return p.a.sc() + p.b.sc() }}\n")
    return decls, lambda w: [f"var q{n} = {_call(f'Pair{n}', [a.name, b.name], f'{a.mk(k1, w)}, {b.mk(k2, w)}', w)}",
                             f"v += {_call(f'psum{n}', [a.name, b.name], f'q{n}', w)}"], a.val(k1) + b.val(k2)


def s_finally(g: Gen, n: int):
    t1, t2, k1, k2, c = g.ty(), g.ty(), g.k(), g.k(), g.k()
    f1, f2 = g.pick(True, False), g.pick(True, False)
    decls = (f"var fin{n}: i32 = 0\n"
             f"class G{n} {{\n    pub fn G{n}(self) {{ }}\n    @move fn G{n}(self, other: Self) = default\n"
             f"    fn op finally(self) {{ fin{n} += 1 }}\n}}\n"
             f"class E{n} {{\n    pub var code: i32\n    pub fn E{n}(self, code: i32) {{ self.code = code }}\n}}\n"
             f"fn <U impl Sc> may{n}(x: U, fail: bool) panic(E{n}) -> i32 {{\n    var g = G{n}()\n"
             f"    if fail {{ panic E{n}({c}) }}\n    return x.sc()\n}}\n")

    def body(w):
        lines = []
        for t, k, f in ((t1, k1, f1), (t2, k2, f2)):
            lines.append(f"try {{ v += {_call(f'may{n}', [t.name], f'{t.mk(k, w)}, {str(f).lower()}', w)} }} "
                         f"catch e: E{n} {{ v += e.code }}")
        lines.append(f"v += fin{n}")
        return lines
    val = (c if f1 else t1.val(k1)) + (c if f2 else t2.val(k2)) + 2
    return decls, body, val


def s_array(g: Gen, n: int):
    t, m = g.ty(), g.pick(2, 3, 4)
    ks = [g.k() for _ in range(m)]
    decls = (f"fn <U impl Sc, eval M: usize> sum{n}(const a: [U; M]) -> i32 {{\n    var t = 0\n"
             f"    for i in 0..M {{ t += a[i].sc() }}\n    return t\n}}\n")
    rep = t.copy and g.pick(0, 1)
    val = m * t.val(ks[0]) if rep else sum(t.val(k) for k in ks)

    def body(w):
        lit = f"[{t.mk(ks[0], w)}; {m}]" if rep else "[" + ", ".join(t.mk(k, w) for k in ks) + "]"
        return [f"var a{n} = {lit}", f"v += {_call(f'sum{n}', [t.name, str(m)], f'a{n}', w)}"]
    return decls, body, val


def s_closure(g: Gen, n: int):
    t, k, c = g.ty(), g.k(), g.k()
    decls = f"fn <U> app{n}(x: U, f: fn(U) -> i32) -> i32 {{ return f(x) }}\n"
    cl = f"fn (z: {t.name}) -> i32 {{ return z.sc() + cap{n} }}"
    return decls, lambda w: [f"var cap{n} = {c}", f"v += {_call(f'app{n}', [t.name], f'{t.mk(k, w)}, {cl}', w)}"], t.val(k) + c


def s_tuple(g: Gen, n: int):
    a, b, k1, k2 = g.ty(), g.ty(), g.k(), g.k()
    decls = f"fn <A impl Sc, B impl Sc> sw{n}(t: (A, B)) -> (B, A) {{ return (t.1, t.0) }}\n"
    return decls, lambda w: [f"var r{n} = {_call(f'sw{n}', [a.name, b.name], f'({a.mk(k1, w)}, {b.mk(k2, w)})', w)}",
                             f"v += r{n}.0.sc() * 2 + r{n}.1.sc()"], b.val(k2) * 2 + a.val(k1)


def s_slice(g: Gen, n: int):
    t, k1, k2 = g.ty(), g.k(), g.k()
    decls = f"fn <U impl Sc> head{n}(xs: [U;]) -> i32 {{ return xs[0].sc() + xs.size() as i32 }}\n"
    return decls, lambda w: [f"var s{n} = [{t.mk(k1, w)}, {t.mk(k2, w)}]",
                             f"v += {_call(f'head{n}', [t.name], f's{n}', w)}"], t.val(k1) + 2


def s_select(g: Gen, n: int):
    plain = g.pick(True, False)
    t, k, c, d = g.ty(plain), g.k(), g.k(), g.k()
    decls = (f"fn <U> say{n}(const x: U) -> i32 requires U impl Sc {{ return x.sc() + {c} }}\n"
             f"fn <U> say{n}(const x: U) -> i32 requires !(U impl Sc) {{ return {d} }}\n")
    return decls, lambda w: [f"v += {_call(f'say{n}', [t.name], t.mk(k, w), w)}"], d if plain else t.val(k) + c


def s_spec(g: Gen, n: int):
    t, k, c, d = g.ty(), g.k(), g.k(), g.k()
    st = g.ty(want=lambda x: x.name != "i32" or g.rng.random() < 0.1)
    decls = (f"fn <U> sp{n}(const x: U) -> i32 {{ return {c} }}\n//MAIN\n"
             f"fn <> sp{n}<{st.name}>(const x: {st.name}) -> i32 {{ return {d} }}\n")
    return decls, lambda w: [f"v += {_call(f'sp{n}', [t.name], t.mk(k, w), w)}"], d if t.name == st.name else c


def s_holder(g: Gen, n: int):
    t, k = g.ty(), g.k()
    decls = (f"var cnt{n}: i32 = 0\nclass <U> Holder{n} {{\n    pub var v: U\n"
             f"    pub fn Holder{n}(self, v: U) {{ self.v = v }}\n"
             f"    @move fn Holder{n}(self, other: Self) = default\n    fn op finally(self) {{ cnt{n} += 1 }}\n}}\n"
             f"fn <U impl Sc> hold{n}(x: U) -> i32 {{\n    var h = Holder{n}<U>(x)\n    return h.v.sc()\n}}\n")
    return decls, lambda w: [f"v += {_call(f'hold{n}', [t.name], t.mk(k, w), w)} + cnt{n}"], t.val(k) + 1


def s_cxxgen(g: Gen, n: int):
    inner = g.pick(("i32", "{}"), ("i64", "{} as i64"), ("u8", "{} as u8"))
    k, c = g.k(), g.k()
    g.used["CxxW<i32>"] = next(t for t in XTYPES if t.name == "CxxW<i32>")  # brings the header import
    for t in XTYPES:
        if t.name == inner[0]:
            g.used[t.name] = t
    decls = f"fn <U impl Sc> cw{n}(const w: CxxW<U>) -> i32 {{ return w.get().sc() + {c} }}\n"
    return decls, lambda w: [f"var w{n} = CxxW<{inner[0]}>({inner[1].format(k)})",
                             f"v += {_call(f'cw{n}', [inner[0]], f'w{n}', w)}"], k + c


def s_enum(g: Gen, n: int):
    t, k, some = g.ty(), g.k(), g.pick(True, False)
    decls = (f"enum <U> Opt{n} {{ Has {{ v: U }}, Empty }}\n"
             f"fn <U impl Sc> en{n}(x: U, some: bool) -> i32 {{\n    var o = Opt{n}<U>::Empty\n"
             f"    if some {{ o = Opt{n}<U>::Has {{ v: x }} }}\n    return match o {{\n"
             f"        case .Has(const v) => v.sc()\n        case .Empty => 9\n    }}\n}}\n")
    return decls, lambda w: [f"v += {_call(f'en{n}', [t.name], f'{t.mk(k, w)}, {str(some).lower()}', w)}"], \
        t.val(k) if some else 9


def s_vec(g: Gen, n: int):
    t, k1, k2 = g.ty(), g.k(), g.k()
    decls = (f"fn <U impl Sc> gather{n}(a: U, b: U) -> [U] {{\n    var r: [U] = []\n    r.push(a)\n    r.push(b)\n"
             f"    return r\n}}\n")
    return decls, lambda w: [f"var g{n} = {_call(f'gather{n}', [t.name], f'{t.mk(k1, w)}, {t.mk(k2, w)}', w)}",
                             f"var t{n} = 0", f"for x in g{n} {{ t{n} += x.sc() }}",
                             f"v += t{n} + g{n}[1].sc() + g{n}.size() as i32"], t.val(k1) + 2 * t.val(k2) + 2


def s_map(g: Gen, n: int):
    kt = g.ty(want=lambda x: x.key or x.name == "string")
    vt, kk, kv = g.ty(), g.k(), g.k()
    decls = (f"fn <K impl Hash, V impl Sc> tbl{n}(k: K, v: V) -> i32 {{\n"
             f"    var m: {{K: V}}\n    m.insert_new(k, v)\n    var s = 0\n"
             f"    for (kk, vv) in m {{ s += vv.sc() }}\n    return s + m.size() as i32\n}}\n")
    return decls, lambda w: [f"v += {_call(f'tbl{n}', [kt.name, vt.name], f'{kt.mk(kk, w)}, {vt.mk(kv, w)}', w)}"], \
        1 + vt.val(kv)


def s_order(g: Gen, n: int):
    t, k1, k2 = g.ty(want=lambda x: x.ordered), g.k(), g.k()
    decls = (f"fn <U impl Ord> mx{n}(a: U, b: U) -> U requires U impl Sc {{\n    if a < b {{ return b }}\n"
             f"    return a\n}}\n")
    return decls, lambda w: [f"v += {_call(f'mx{n}', [t.name], f'{t.mk(k1, w)}, {t.mk(k2, w)}', w)}.sc()"], \
        max(t.val(k1), t.val(k2))


def s_equal(g: Gen, n: int):
    t, k1, k2 = g.ty(want=lambda x: x.eq), g.k(), g.k()
    decls = f"fn <U impl Eq> same{n}(const a: U, const b: U) -> i32 {{\n    if a == b {{ return 1 }}\n    return 0\n}}\n"
    return decls, lambda w: [f"v += {_call(f'same{n}', [t.name], f'{t.mk(k1, w)}, {t.mk(k2, w)}', w)}"], \
        1 if t.val(k1) == t.val(k2) else 0


def s_pointer(g: Gen, n: int):
    t, k = g.ty(), g.k()
    decls = f"fn <U impl Sc> via{n}(p: *U) -> i32 {{ return p->sc() }}\n"
    return decls, lambda w: [f"var o{n} = {t.mk(k, w)}", f"v += {_call(f'via{n}', [t.name], f'&o{n}', w)}"], t.val(k)


def s_method(g: Gen, n: int):
    t, k, c = g.ty(), g.k(), g.k()
    form = g.pick("prim", "class", "static")
    if form == "prim":
        decls = f"extend i32 {{ fn <U impl Sc> add{n}(const self, const u: U) -> i32 {{ return self + u.sc() }} }}\n"
        return decls, lambda w: [f"var r{n}: i32 = {c}",
                                 f"v += r{n}.{_call(f'add{n}', [t.name], t.mk(k, w), w)}"], c + t.val(k)
    if form == "class":
        decls = (f"class Acc{n} {{\n    pub var t: i32\n    pub fn Acc{n}(self) {{ self.t = 0 }}\n"
                 f"    pub fn <U impl Sc> feed(self, const u: U) {{ self.t += u.sc() }}\n}}\n")
        return decls, lambda w: [f"var ac{n} = Acc{n}()", f"ac{n}.{_call('feed', [t.name], t.mk(k, w), w)}",
                                 f"ac{n}.{_call('feed', [t.name], t.mk(k, w), w)}", f"v += ac{n}.t"], 2 * t.val(k)
    decls = f"class <A> K{n} {{ pub static fn <V impl Sc> make(const u: V) -> i32 {{ return u.sc() + {c} }} }}\n"
    return decls, lambda w: [f"v += {_call(f'K{n}<i32>::make', [t.name], t.mk(k, w), w)}"], t.val(k) + c


def s_assoc(g: Gen, n: int):
    t, k, cnt = g.ty(), g.k(), g.pick(0, 1, 3)
    decls = (f"interface Src{n} {{ type Item\n    fn next(self) -> Self::Item? }}\n"
             f"class Tk{n} {{\n    var left: i32\n    pub fn Tk{n}(self, n: i32) {{ self.left = n }}\n}}\n"
             f"extend Tk{n} impl Src{n} {{ type Item = {t.name}\n    fn next(self) -> {t.name}? {{\n"
             f"        if self.left == 0 {{ return null }}\n        self.left -= 1\n        return {t.mk(k, False)}\n    }}\n}}\n"
             f"fn <J impl Src{n}> drain{n}(it: J) -> i32 requires J::Item impl Sc {{\n    var s = 0\n"
             f"    var x = it.next()\n    while x? {{ s += x.sc(); x = it.next() }}\n    return s\n}}\n")
    return decls, lambda w: [f"v += {_call(f'drain{n}', [f'Tk{n}'], f'Tk{n}({cnt})', w)}"], cnt * t.val(k)


def s_two(g: Gen, n: int):
    a, b, k1, k2, c = g.ty(), g.ty(), g.k(), g.k(), g.k()
    part, form = g.pick(False, True), g.pick("plain", "default", "named")
    if form == "plain":
        decls = f"fn <A impl Sc, B impl Sc> two{n}(a: A, b: B) -> i32 {{ return a.sc() * 2 + b.sc() }}\n"
        args, val = (lambda w: f"{a.mk(k1, w)}, {b.mk(k2, w)}"), a.val(k1) * 2 + b.val(k2)
    elif form == "default":
        decls = (f"fn <A impl Sc, B impl Sc> two{n}(a: A, b: B, c: i32 = {c}) -> i32 "
                 f"{{ return a.sc() * 2 + b.sc() + c }}\n")
        args, val = (lambda w: f"{a.mk(k1, w)}, {b.mk(k2, w)}"), a.val(k1) * 2 + b.val(k2) + c
    else:
        decls = f"fn <A impl Sc, B impl Sc> two{n}(a: A, b: B) -> i32 {{ return a.sc() * 2 + b.sc() }}\n"
        args, val = (lambda w: f"b: {b.mk(k2, w)}, a: {a.mk(k1, w)}"), a.val(k1) * 2 + b.val(k2)
    return decls, lambda w: [f"v += {_call(f'two{n}', [a.name, b.name], args(w), w, part)}"], val


def s_operator(g: Gen, n: int):
    t, k1, k2 = g.ty(want=lambda x: x.add), g.k(), g.k()
    decls = f"fn <T impl Add> plus{n}(a: T, b: T) -> T {{ return a + b }}\n"
    return decls, lambda w: [f"v += {_call(f'plus{n}', [t.name], f'{t.mk(k1, w)}, {t.mk(k2, w)}', w)}.sc()"], \
        t.val(k1) + t.val(k2)


def s_generator(g: Gen, n: int):
    t, k1, k2 = g.ty(), g.k(), g.k()
    decls = f"fn <U impl Sc> gen{n}(a: U, b: U) -> yield i32 {{ yield a.sc(); yield b.sc() }}\n"
    return decls, lambda w: [f"for x in {_call(f'gen{n}', [t.name], f'{t.mk(k1, w)}, {t.mk(k2, w)}', w)} {{ v += x }}"], \
        t.val(k1) + t.val(k2)


def s_scope(g: Gen, n: int):
    t, k = g.ty(), g.k()
    skip, stop = g.pick(0, 1, 2), g.pick(3, 4, 9)
    decls = (f"var fin{n}: i32 = 0\nclass G{n} {{\n    pub fn G{n}(self) {{ }}\n"
             f"    @move fn G{n}(self, other: Self) = default\n    fn op finally(self) {{ fin{n} += 1 }}\n}}\n"
             f"fn <U impl Sc> loop{n}(a: U) -> i32 {{\n    var t = 0\n    for i in 0..5 {{\n        var g = G{n}()\n"
             f"        if i == {skip} {{ continue }}\n        if i == {stop} {{ break }}\n        t += a.sc()\n    }}\n"
             f"    return t\n}}\n")
    ran = min(stop, 5)
    guards = ran + 1 if stop < 5 else 5
    return decls, lambda w: [f"v += {_call(f'loop{n}', [t.name], t.mk(k, w), w)}", f"v += fin{n}"], \
        t.val(k) * (ran - (1 if skip < ran else 0)) + guards


def s_safe(g: Gen, n: int):
    t, k, d, some = g.ty(), g.k(), g.k(), g.pick(True, False)
    decls = f"fn <U impl Sc> opt{n}(p: U?) -> i32 {{ return p?.sc() ?? {d} }}\n"
    return decls, lambda w: [f"var o{n}: {t.name}? = {t.mk(k, w) if some else 'null'}",
                             f"v += {_call(f'opt{n}', [t.name], f'o{n}', w)}"], t.val(k) if some else d


def s_branch(g: Gen, n: int):
    t, k, f = g.ty(), g.k(), g.pick(True, False)
    decls = (f"fn <U impl Sc> cond{n}(a: U, f: bool) -> i32 {{\n    var r = 0\n"
             f"    if f {{ var b = a\n        r = b.sc() }} else {{ r = 1 }}\n    return r\n}}\n")
    return decls, lambda w: [f"v += {_call(f'cond{n}', [t.name], f'{t.mk(k, w)}, {str(f).lower()}', w)}"], \
        t.val(k) if f else 1


def s_pack(g: Gen, n: int):
    ts, ks = [g.ty() for _ in range(g.pick(1, 2, 3))], [g.k() for _ in range(3)]
    decls = (f"fn <...T impl Sc> total{n}(...xs: T) -> i32 {{\n    var s = 0\n    for x in xs {{ s += x.sc() }}\n    return s\n}}\n"
             f"fn <...T impl Sc> fwd{n}(...xs: T) -> i32 = total{n}(xs...)\n")
    return decls, lambda w: [f"v += {_call(f'fwd{n}', [t.name for t in ts], ', '.join(t.mk(k, w) for t, k in zip(ts, ks)), w)}"], \
        sum(t.val(k) for t, k in zip(ts, ks))


def s_init(g: Gen, n: int):
    t, k, c = g.ty(), g.k(), g.k()
    decls = f"struct <T> Cell{n} {{ var a: T\n    var n: i32 }}\n"
    return decls, lambda w: [f"var c{n} = Cell{n}{'<' + t.name + '>' if w else ''} {{ n: {c}, a: {t.mk(k, w)} }}",
                             f"v += c{n}.n + c{n}.a.sc()"], c + t.val(k)


def s_partial(g: Gen, n: int):
    t = g.ty()
    cs = [g.k() for _ in range(4)]
    decls = (f"class <T> Info{n} {{ pub fn Info{n}(self) {{ }}\n    pub fn v(self) -> i32 {{ return {cs[0]} }} }}\n"
             f"class <P> Info{n}<*P> {{ pub fn Info{n}(self) {{ }}\n    pub fn v(self) -> i32 {{ return {cs[1]} }} }}\n"
             f"class <P> Info{n}<[P]> {{ pub fn Info{n}(self) {{ }}\n    pub fn v(self) -> i32 {{ return {cs[2]} }} }}\n"
             f"class <P> Info{n}<(P, P)> {{ pub fn Info{n}(self) {{ }}\n    pub fn v(self) -> i32 {{ return {cs[3]} }} }}\n")
    return decls, lambda w: [f"v += Info{n}<{t.name}>().v() + Info{n}<*{t.name}>().v() + Info{n}<[{t.name}]>().v()"
                             f" + Info{n}<({t.name}, {t.name})>().v()"], sum(cs) - (cs[0] - cs[2] if t.name == "[i32]" else 0)


def s_format(g: Gen, n: int):
    t, k = g.ty(want=lambda x: x.name in ("i32", "i64", "u8", "bool", "string")), g.k()
    shown = {"i32": 1, "i64": 1, "u8": 1, "bool": 4 if k % 2 else 5, "string": k}[t.name]
    decls = f'fn <U impl Sc> show{n}(const x: U) -> i32 {{ var s = f"<{{x}}>"; return s.size() as i32 }}\n'
    return decls, lambda w: [f"v += {_call(f'show{n}', [t.name], t.mk(k, w), w)}"], shown + 2


def s_nested(g: Gen, n: int):
    t, k, c = g.ty(), g.k(), g.k()
    decls = (f"fn <U impl Sc> inner{n}(const x: U) -> i32 {{ return x.sc() + {c} }}\n"
             f"fn <U impl Sc> outer{n}(const x: U, w: bool) -> i32 {{\n"
             f"    return inner{n}(x) + inner{n}<U>(x)\n}}\n")
    # the body of `outer` is the same in both forms; only the call from the test differs
    return decls, lambda w: [f"var x{n} = {t.mk(k, w)}", f"v += {_call(f'outer{n}', [t.name], f'x{n}, true', w)}"], \
        2 * (t.val(k) + c)


def s_inout(g: Gen, n: int):
    t, k1, k2 = g.ty(want=lambda x: x.copy), g.k(), g.k()
    decls = f"fn <U impl Sc> swap{n}(@inout a: U, @inout b: U) {{ var t = a; a = b; b = t }}\n"
    return decls, lambda w: [f"var a{n} = {t.mk(k1, w)}", f"var b{n} = {t.mk(k2, w)}",
                             f"{_call(f'swap{n}', [t.name], f'&a{n}, &b{n}', w)}",
                             f"v += a{n}.sc() * 2 + b{n}.sc()"], t.val(k2) * 2 + t.val(k1)


def s_derives(g: Gen, n: int):
    c1, c2, c3 = g.k(), g.k(), g.k()
    leaf = g.pick(True, False)
    decls = (f"class Base{n} {{\n    pub fn Base{n}(self) {{ }}\n    pub virtual fn val(const self) -> i32 {{ return {c1} }}\n}}\n"
             f"class Der{n} derives Base{n} {{\n    pub fn Der{n}(self) {{ }}\n    override fn val(const self) -> i32 {{ return {c2} }}\n}}\n"
             f"class Odd{n} {{ pub fn Odd{n}(self) {{ }} }}\n"
             f"fn <U> kind{n}(const x: U) -> i32 requires U derives Base{n} {{ return {c3} + x.val() }}\n"
             f"fn <U> kind{n}(const x: U) -> i32 requires !(U derives Base{n}) {{ return 1 }}\n")
    ty = g.pick(f"Base{n}", f"Der{n}", f"Odd{n}")
    val = {f"Base{n}": c3 + c1, f"Der{n}": c3 + c2, f"Odd{n}": 1}[ty]
    return decls, lambda w: [f"var d{n} = {ty}()", f"v += {_call(f'kind{n}', [ty], f'd{n}', w)}"], val


def s_expected(g: Gen, n: int):
    # A literal that alone decides a generic construction's or call's type argument takes the
    # type the call is expected to have: `var b: Box<i64> = Box(6)` is a Box<i64>.
    ty, size = g.pick(("i64", 8), ("i32", 4), ("u8", 1), ("i16", 2), ("f32", 4), ("f64", 8))
    k = g.k()
    where = g.pick("decl", "call", "arg", "push", "insert", "fnarg", "alt", "nest", "assign")
    b = f"ExBox{n}"
    decls = (f"class <U> {b} {{\n    pub var v: U\n    pub fn {b}(self, v: U) {{ self.v = v }}\n}}\n"
             f"fn <U> exmk{n}(x: U) -> {b}<U> {{ return {b}<U>(x) }}\n"
             f"fn <U> exw{n}(const b: {b}<U>) -> usize = sizeof U\n"
             f"fn exarg{n}(b: {b}<{ty}>) -> i32 {{ return (exw{n}(b) as i32) + (b.v as i32) }}\n")
    show = lambda x, inner=ty: f"(exw{n}({x}) as i32) + ({x}.v as i32)"
    if where == "decl":
        body = lambda w: [f"var e{n}: {b}<{ty}> = {_call(b, [ty], str(k), w)}", f"v += {show(f'e{n}')}"]
    elif where == "call":
        body = lambda w: [f"var e{n}: {b}<{ty}> = {_call(f'exmk{n}', [ty], str(k), w)}", f"v += {show(f'e{n}')}"]
    elif where == "assign":
        body = lambda w: [f"var e{n}: {b}<{ty}> = {_call(b, [ty], '0', w)}", f"e{n} = {_call(f'exmk{n}', [ty], str(k), w)}",
                          f"v += {show(f'e{n}')}"]
    elif where == "arg":
        body = lambda w: [f"v += exarg{n}({_call(b, [ty], str(k), w)})"]
    elif where == "push":
        body = lambda w: [f"var bs{n}: [{b}<{ty}>]", f"bs{n}.push({_call(b, [ty], str(k), w)})", f"v += {show(f'bs{n}[0]')}"]
    elif where == "insert":
        body = lambda w: [f"var bs{n}: [{b}<{ty}>]", f"bs{n}.insert(0, {_call(b, [ty], str(k), w)})", f"v += {show(f'bs{n}[0]')}"]
    elif where == "fnarg":
        body = lambda w: [f"v += exarg{n}({_call(f'exmk{n}', [ty], str(k), w)})"]
    elif where == "alt":
        # candidates that disagree at the argument: the call is tried at each one's type
        decls += f"fn exalt{n}(b: {b}<i64>) -> i32 {{ return 1 }}\nfn exalt{n}(b: {b}<f32>) -> i32 {{ return 8 }}\n"
        head = g.pick(b, f"exmk{n}")
        body = lambda w: [f"v += exalt{n}({_call(head, ['f32'], f'{k}.5', w)})"]
        return decls, body, 8
    else:
        inner = lambda w: _call(b, [ty], str(k), w)
        body = lambda w: [f"var e{n}: {b}<{b}<{ty}>> = {_call(b, [f'{b}<{ty}>'], inner(w), w)}",
                          f"v += (exw{n}(e{n}.v) as i32) + (e{n}.v.v as i32)"]
    return decls, body, size + k


def s_eqclass(g: Gen, n: int):
    t, k1, k2 = g.ty(want=lambda x: x.eq), g.k(), g.k()
    decls = (f"class <T> Cell{n} {{\n    pub var v: T\n    pub fn Cell{n}(self, v: T) {{ self.v = v }}\n}}\n"
             f"extend <T impl Eq> Cell{n}<T> impl Eq {{\n    fn op == (const self, const o: Self) -> bool {{ return self.v == o.v }}\n}}\n"
             f"fn <T impl Eq> same{n}(const a: T, const b: T) -> i32 {{\n    if a == b {{ return 1 }}\n    return 0\n}}\n")
    return decls, lambda w: [f"var a{n} = {_call(f'Cell{n}', [t.name], t.mk(k1, w), w)}",
                             f"var b{n} = {_call(f'Cell{n}', [t.name], t.mk(k2, w), w)}",
                             f"v += {_call(f'same{n}', [f'Cell{n}<{t.name}>'], f'a{n}, b{n}', w)}"], \
        1 if t.val(k1) == t.val(k2) else 0


SNIPPETS = [s_bound, s_consume, s_nullable, s_gclass, s_pair, s_finally, s_array, s_closure, s_tuple, s_slice,
            s_select, s_spec, s_holder, s_cxxgen, s_enum, s_vec, s_map, s_order, s_equal, s_pointer, s_method,
            s_assoc, s_two, s_operator, s_generator, s_scope, s_safe, s_branch, s_pack, s_init, s_partial, s_format, s_nested, s_inout, s_derives, s_eqclass, s_expected]


@dataclasses.dataclass
class XProg:
    names: list[str]
    inferred: str
    written: str
    expected: int
    lib: str = ""  # declarations kept in module cross_lib, when the program has one


def gen_program(seed: int, only: list[str] | None = None) -> XProg:
    rng = random.Random(seed)
    g = Gen(rng)
    pool = [f for f in SNIPPETS if not only or f.__name__[2:] in only]
    snips, names = [], []
    for n in range(rng.choice((2, 2, 3, 3, 4))):
        f = rng.choice(pool)
        names.append(f.__name__[2:])
        snips.append(f(g, n))
    # the header import first; the wrapper class after the interface its `extend` names
    seen: list[str] = []
    for t in sorted(g.used.values(), key=lambda t: t.name.count("<")):
        seen += [d for d in t.pre if d not in seen]
    pre = "".join(d for d in seen if d not in (_WRAP, _CXX_IMPORT))
    if _CXX_IMPORT in seen:
        pre = _CXX_IMPORT + pre
    sc = "interface Sc { fn sc(const self) -> i32 }\n"
    exts = "".join(f"extend {t.name} impl Sc {{ fn sc(const self) -> i32 {{ {t.ext if 'return' in t.ext else 'return ' + t.ext} }} }}\n"
                   for t in g.used.values() if t.ext)
    head = pre + sc + (_WRAP if _WRAP in seen else "")
    after = [rng.random() < 0.3 for _ in snips]  # declared below the code that uses them
    # a quarter of the programs keep their declarations in a module of their own
    lib = ""
    if rng.random() < 0.4:
        # the module keeps the declarations; its importer may bring the `impl Sc` extensions and a
        # specialization of a generic function of the module
        mine = rng.random() < 0.5
        parts = [d.split("//MAIN\n") + [""] for d, _, _ in snips]
        lib = re.sub(r"^(fn|class|struct|enum|interface|var) ", r"pub \1 ",
                     head + ("" if mine else exts) + "".join(p[0] for p in parts), flags=re.M)
        after = [True] * len(snips)
        head = ("ffi \"c++\" import \"cross_cxx.h\"\n" if _CXX_IMPORT in seen else "") + "import cross_lib::*\n"
        head += exts if mine else ""
        snips = [(p[1], b, v) for p, (_, b, v) in zip(parts, snips)]
    else:
        head += exts
        snips = [(d.replace("//MAIN\n", ""), b, v) for d, b, v in snips]
    out = []
    for w in (False, True):
        text = head + "".join(d for (d, _, _), late in zip(snips, after) if not late)
        for i, (_, body, _) in enumerate(snips):
            text += f"fn t{i}() -> i32 {{\n    var v = 0\n" + "".join(f"    {l}\n" for l in body(w)) + "    return v\n}\n"
        text += "".join(d for (d, _, _), late in zip(snips, after) if late)
        text += "fn main() -> i32 { return " + " + ".join(f"t{i}()" for i in range(len(snips))) + " }\n"
        out.append(text)
    return XProg(names, out[0], out[1], sum(v for _, _, v in snips) % 256, lib)


def cross_header(p: XProg) -> bool:
    return _CXX_IMPORT in p.inferred or _CXX_IMPORT in p.lib


def cross_base(runner: Runner) -> list[str]:
    return [str(runner.kairo), "--error-format=basic", "--threads=1", "--cmax-errors=0"] + runner.extra


def build_findings(r: Result) -> list[Finding]:
    """What a build of a program that type-checked clean says about the compiler."""
    fs = _basic_checks(r, "build", {"crash", "hang", "ice"})
    if not fs and not r.clean():
        sig, detail = accept_signature(r)
        fs.append(Finding("backend", sig, detail))
    return fs


def probe_form(runner: Runner, d: str, name: str, cache: str, build: bool) -> list[Finding]:
    """One form of a program alone: the findings classify_pair reports for it, minus the twin
    comparisons. The minimizer's predicate."""
    base = cross_base(runner)
    tc = runner.run(base + ["--type-check-only", name], d)
    fs = _basic_checks(tc, "tc", {"crash", "hang", "ice"})
    if fs:
        return fs
    if not tc.clean():
        sig, detail = accept_signature(tc)
        return [Finding("reject", sig, detail)]
    return build_findings(runner.run(base + [name, "-o", name + ".exe", f"--cache-dir={cache}"], d)) if build else []


def classify_pair(runner: Runner, p: XProg, d: str, cache: str, build: bool = True) -> tuple[list[Finding], dict]:
    """Type-check, build and run both forms of a program in directory d."""
    d_ = Path(d)
    (d_ / "inferred.k").write_text(p.inferred)
    (d_ / "written.k").write_text(p.written)
    if cross_header(p):
        (d_ / "cross_cxx.h").write_text(_CXX_H)
    if p.lib:
        (d_ / "cross_lib.k").write_text(p.lib)
    base = cross_base(runner)
    forms = ("inferred", "written")
    fs: list[Finding] = []
    st = {"tc_clean": 0, "built": 0, "ran": 0}
    tcs = {f: runner.run(base + ["--type-check-only", f"{f}.k"], d) for f in forms}
    for f in forms:
        fs += _basic_checks(tcs[f], "tc", {"crash", "hang", "ice"})
    if fs or any(tcs[f].rc not in (0, 1) for f in forms):
        return fs, st
    ok = {f: tcs[f].clean() for f in forms}
    if ok["inferred"] != ok["written"]:
        bad = tcs["written" if ok["inferred"] else "inferred"]
        sig, detail = accept_signature(bad)
        fs.append(Finding("verdict", f"only {'written' if ok['inferred'] else 'inferred'} fails: {sig}", detail))
        return fs, st
    if not all(ok.values()):
        sigs = sorted({accept_signature(tcs[f])[0] for f in forms})
        fs.append(Finding("reject", " | ".join(sigs), accept_signature(tcs["inferred"])[1]))
        return fs, st
    st["tc_clean"] = 1
    if not build:
        return fs, st
    builds = {f: runner.run(base + [f"{f}.k", "-o", f"{f}.exe", f"--cache-dir={cache}"], d) for f in forms}
    for f in forms:
        fs += build_findings(builds[f])
    if fs:
        return fs, st
    st["built"] = 1
    runs = {f: runner.run([str(d_ / f"{f}.exe")], d) for f in forms}
    st["ran"] = 1
    rcs = {f: runs[f].rc for f in forms}
    if rcs["inferred"] != rcs["written"]:
        fs.append(Finding("twin-exit", f"inferred={rcs['inferred']} written={rcs['written']}",
                          f"inferred exits {rcs['inferred']}, written exits {rcs['written']}, expected {p.expected}"))
    elif rcs["inferred"] != p.expected:
        fs.append(Finding("wrong-exit", f"exit {rcs['inferred']} for features {'+'.join(sorted(p.names))}",
                          f"both exit {rcs['inferred']}, expected {p.expected}"))
    return fs, st


_MIN_ORACLES = ("crash", "ice", "backend", "reject")  # findings one form of a program shows alone


def minimize_bucket(runner: Runner, bd: Path, oracle: str, signature: str, budget: int) -> str | None:
    """ddmin the bucket's program, keeping the oracle and signature. Writes min.k and repro.sh next
    to it; returns the form it reduced, or None when neither form reproduces alone."""
    sigs = set(signature.split(" | "))  # a reject bucket can name the signatures of both forms
    build = oracle == "backend" or signature.startswith("build")
    runner.work.mkdir(parents=True, exist_ok=True)
    d = tempfile.mkdtemp(prefix="min-", dir=runner.work)
    cache = str(Path(d) / ".cache")
    for aux in ("cross_lib.k", "cross_cxx.h"):
        if (bd / aux).is_file():
            shutil.copy(bd / aux, Path(d) / aux)

    def still_for(name: str):
        left = [budget]

        def still(cand: str) -> bool:
            if left[0] <= 0 or not cand.strip():
                return False
            left[0] -= 1
            (Path(d) / name).write_text(cand)
            return any(g.oracle == oracle and g.signature in sigs for g in probe_form(runner, d, name, cache, build))
        return still

    try:
        for form in ("inferred", "written"):
            text = (bd / f"{form}.k").read_text()
            still = still_for(f"{form}.k")
            if still(text):
                (bd / "min.k").write_text(ddmin_text(still, text))
                break
        else:
            return None
    finally:
        shutil.rmtree(d, ignore_errors=True)
    kairo = shlex.quote(str(runner.kairo))
    steps = [f'"$KAIRO" {" ".join(map(shlex.quote, cross_base(runner)[1:]))} --type-check-only min.k; t=$?']
    if build:
        steps += ['[ $t -eq 0 ] || { echo "does not type-check: not reproduced"; exit 0; }',
                  f'"$KAIRO" {" ".join(map(shlex.quote, cross_base(runner)[1:]))} min.k -o min.exe --cache-dir=.cache; t=$?',
                  "rm -rf .cache min.exe"]
    steps += ['[ $t -ne 0 ] && { echo "REPRODUCED: exit $t"; exit 1; }', 'echo "not reproduced"; exit 0']
    (bd / "repro.sh").write_text("\n".join(
        ["#!/bin/sh", f"# {oracle}: exit 1 when min.k (reduced from the {form} form) reproduces; KAIRO=/path/to/kairo checks another compiler",
         f"KAIRO=${{KAIRO:-{kairo}}}", 'cd "$(dirname "$0")" || exit 2'] + steps) + "\n")
    os.chmod(bd / "repro.sh", 0o755)
    return form


def write_summary(out: Path, known: dict[str, str]) -> list[dict]:
    """SUMMARY.md and summary.json under out: one row per finding directory, both layouts (the
    mutation run's out/<oracle>/<hash> and --cross's out/cross/<oracle>/<hash>). A row is new
    unless known (id -> comment) has it. Returns the rows."""
    rows = []
    for sp in sorted(out.glob("*/*/signature.txt")) + sorted(out.glob("cross/*/*/signature.txt")):
        d = sp.parent
        rid = d.relative_to(out).as_posix()
        readme = (d / "README").read_text().splitlines() if (d / "README").is_file() else []
        cnt = (d / "count").read_text().strip() if (d / "count").is_file() else ""
        rows.append({"id": rid, "oracle": d.parent.name, "signature": sp.read_text().splitlines()[0][:160],
                     "count": cnt, "minimized": (d / "min.k").is_file(), "known": known.get(rid),
                     "what": readme[0][:200] if readme else ""})
    new = [r for r in rows if r["known"] is None]
    lines = ["# Sema fuzz findings", "", f"{len(rows)} bucket(s), {len(new)} not in the known list.", ""]
    if rows:
        lines += ["| Bucket | Oracle | Signature | Hits | Min | Known |", "|---|---|---|---|---|---|"]
        lines += [f"| {r['id']} | {r['oracle']} | {r['signature'].replace('|', '/')} | {r['count']} | "
                  f"{'yes' if r['minimized'] else 'no'} | {r['known'] or 'NEW'} |" for r in rows]
    (out / "SUMMARY.md").write_text("\n".join(lines) + "\n")
    (out / "summary.json").write_text(json.dumps(rows, indent=1))
    return rows


def load_known(path: str | None) -> dict[str, str]:
    """A known-bucket file: one `id  # comment` per line (ids as SUMMARY.md prints them)."""
    known: dict[str, str] = {}
    for line in Path(path).read_text().splitlines() if path else []:
        rid, _, note = line.partition("#")
        if rid.strip():
            known[rid.strip()] = note.strip() or "known"
    return known


def run_cross(a, runner: Runner, out: Path, only: list[str]) -> int:
    root = out / "cross"
    root.mkdir(parents=True, exist_ok=True)
    count = a.iterations or (100_000 if a.time else 100)  # --time alone: the clock ends the run
    base_seed = a.seed if a.seed is not None else random.randrange(1 << 30)
    print(f"kairo   {runner.kairo}\ncross   {count} programs from --seed {base_seed}\nout     {root}\n"
          f"jobs    {a.jobs}", flush=True)
    lock = threading.Lock()
    stats = {"programs": 0, "tc_clean": 0, "built": 0, "ran": 0, "findings": 0}
    per: dict[str, int] = {}
    buckets: dict[tuple[str, str], dict] = {}
    local = threading.local()
    stop = threading.Event()
    t0 = time.monotonic()

    def one(i: int) -> None:
        if stop.is_set() or (a.time and time.monotonic() - t0 > a.time):
            return
        seed = base_seed * 100003 + i
        p = gen_program(seed, only)
        if not hasattr(local, "cache"):
            local.cache = str(root / ".cache" / f"w{threading.get_ident()}")
        runner.work.mkdir(parents=True, exist_ok=True)
        d = tempfile.mkdtemp(prefix="x-", dir=runner.work)
        try:
            fs, st = classify_pair(runner, p, d, local.cache, not a.no_build)
            with lock:
                stats["programs"] += 1
                for k, v in st.items():
                    stats[k] += v
                if stats["programs"] % 100 == 0:
                    print(f"{stats['programs']} programs, {len(buckets)} bucket(s), {time.monotonic() - t0:.0f}s", flush=True)
                for f in fs:
                    stats["findings"] += 1
                    per[f.oracle] = per.get(f.oracle, 0) + 1
                    key = (f.oracle, f.signature)
                    size = p.inferred.count("\n")
                    b = buckets.get(key)
                    if b is None:
                        print(f"\nNEW [{f.oracle}] {f.signature}  (seed {seed}, {'+'.join(p.names)})", flush=True)
                        b = buckets[key] = {"n": 0, "size": 1 << 30, "oracle": f.oracle, "sig": f.signature}
                    b["n"] += 1
                    if size < b["size"]:
                        b["size"] = size
                        bd = root / f.oracle / hashlib.sha1(f.signature.encode()).hexdigest()[:10]
                        bd.mkdir(parents=True, exist_ok=True)
                        for name in ("inferred.k", "written.k", "cross_lib.k", "cross_cxx.h"):
                            if (Path(d) / name).is_file():
                                shutil.copy(Path(d) / name, bd / name)
                        (bd / "signature.txt").write_text(f.signature)
                        (bd / "README").write_text(f"{f.oracle}: {f.detail}\nseed {seed}, features {'+'.join(p.names)}\n")
                        b["dir"] = str(bd)
        finally:
            shutil.rmtree(d, ignore_errors=True)

    signal.signal(signal.SIGINT, lambda *_: stop.set())
    with cf.ThreadPoolExecutor(max_workers=a.jobs) as ex:
        list(ex.map(one, range(count)))
    for (o, sig), b in sorted(buckets.items()):
        (Path(b["dir"]) / "count").write_text(f"{b['n']}\n")
        if o in _MIN_ORACLES and a.min_budget > 0 and not stop.is_set():
            form = minimize_bucket(runner, Path(b["dir"]), o, sig, a.min_budget)
            print(f"minimized [{o}] {sig.splitlines()[0][:80]}: " + (f"min.k from the {form} form" if form else "not reproduced alone"),
                  flush=True)
    el = time.monotonic() - t0
    shutil.rmtree(runner.work, ignore_errors=True)
    summary = {"seed": base_seed, "wall_s": round(el, 1), **stats, "per_oracle": per,
               "buckets": {f"{o}: {s}": {"n": b["n"], "dir": b["dir"]} for (o, s), b in buckets.items()}}
    (root / "runs").mkdir(exist_ok=True)
    (root / "runs" / f"{time.strftime('%Y%m%d-%H%M%S')}-{base_seed}.json").write_text(json.dumps(summary, indent=1))
    print(f"\n{stats['programs']} programs in {el:.0f}s: {stats['tc_clean']} type-check clean in both forms, "
          f"{stats['built']} built, {stats['ran']} ran; rerun with --seed {base_seed}")
    print("hits per oracle: " + (", ".join(f"{k}: {v}" for k, v in sorted(per.items())) or "none"))
    print(f"{len(buckets)} bucket(s)")
    rows = write_summary(out, load_known(a.known))
    return 1 if (any(r["known"] is None for r in rows) if a.known else buckets) else 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--kairo", help="compiler binary (default: build/<triple>/release/bin/kairo)")
    ap.add_argument("--kals", help="language server for the kals oracle (default: beside --kairo)")
    ap.add_argument("--corpus", default=str(ROOT / "Tests"), help="seed directory (default: Tests/)")
    ap.add_argument("--filter", help="only seeds whose path under the corpus matches this regex or glob")
    ap.add_argument("--grep", help="only seeds whose text matches this regex (e.g. '^\\s*interface ')")
    ap.add_argument("--out", default=str(ROOT / "build" / "fuzz" / "sema"), help="findings directory")
    ap.add_argument("-j", "--jobs", type=int, default=8)
    ap.add_argument("--timeout", type=float, default=60.0, help="per-command seconds before 'hang'")
    ap.add_argument("--time", type=float, default=0, help="stop after N seconds (0 = until ^C)")
    ap.add_argument("--iterations", type=int, default=0, help="stop after N mutants (0 = no limit)")
    ap.add_argument("--seed", type=int, default=None, help="RNG seed for a reproducible run")
    ap.add_argument("--oracles", default=",".join(DEFAULT_ORACLES),
                    help=f"comma-separated subset of {','.join(ALL_ORACLES)} (default: all but kals)")
    ap.add_argument("--mutations", default="", help="comma-separated mutation names (default: all)")
    ap.add_argument("--nondet-every", type=int, default=4,
                    help="run the nondet pair on every Nth mutant (0 = off; seeds always)")
    ap.add_argument("--min-budget", type=int, default=300, help="max evaluations per minimization")
    ap.add_argument("--seeds-only", action="store_true", help="run each seed once, unmutated, and stop")
    ap.add_argument("--no-cache", action="store_true", help="run seeds even if clean under this binary")
    ap.add_argument("--cross", action="store_true",
                    help="write programs that combine features, each in an inferred and a written form; "
                         "--iterations is the program count")
    ap.add_argument("--no-build", action="store_true", help="with --cross: type-check only (several times faster; no backend or run oracles)")
    ap.add_argument("--known", metavar="FILE", help="buckets already ticketed, one `id  # comment` per line (ids as SUMMARY.md prints them); the exit status is 1 only for a bucket not in it")
    ap.add_argument("--cross-emit", metavar="DIR", help="with --cross: write the programs to DIR and stop")
    ap.add_argument("--features", default="", help="with --cross: comma-separated snippet names (default: all)")
    ap.add_argument("--repro", metavar="FILE", help="classify one file and exit")
    ap.add_argument("--as", dest="as_name", help="with --repro: compile the file under this name")
    ap.add_argument("-I", dest="incdir", help="with --repro: the seed directory (sibling imports)")
    ap.add_argument("kairo_args", nargs="*", help="extra compiler flags, after --")
    a = ap.parse_args()
    only = [f for f in a.features.split(",") if f]
    if a.cross_emit:
        Path(a.cross_emit).mkdir(parents=True, exist_ok=True)
        for i in range(a.iterations or 10):
            p = gen_program((a.seed or 0) * 100003 + i, only)
            (Path(a.cross_emit) / f"p{i}_inferred.k").write_text(p.inferred)
            (Path(a.cross_emit) / f"p{i}_written.k").write_text(p.written)
            if p.lib:
                (Path(a.cross_emit) / f"p{i}_lib.k").write_text(p.lib)
            print(f"p{i}: exit {p.expected}  {'+'.join(p.names)}")
        Path(a.cross_emit, "cross_cxx.h").write_text(_CXX_H)
        return 0

    oracles = {o for o in a.oracles.split(",") if o}
    bad = oracles - set(ALL_ORACLES)
    if bad:
        sys.exit(f"sema_fuzz: unknown oracle(s) {', '.join(sorted(bad))}")
    out = Path(a.out).resolve()
    kairo = find_kairo(a.kairo)
    if not kairo.is_file():
        sys.exit(f"sema_fuzz: {kairo} does not exist")
    runner = Runner(kairo, a.timeout, out / ".work", a.kairo_args)
    kals = None
    if "kals" in oracles:
        # The server finds the nearest project file (kairo_compile.json) above
        # a file it opens, so its files live outside any Kairo tree.
        runner.work = Path(tempfile.mkdtemp(prefix="ksf-kals-"))
        kp = Path(a.kals) if a.kals else kairo.parent / "kals"
        if not kp.is_file():
            sys.exit(f"sema_fuzz: no language server at {kp}")
        kals = KalsPool(kp, a.timeout, runner.work)

    if a.cross:
        return run_cross(a, runner, out, only)

    if a.repro:
        p = Path(a.repro).resolve()
        name = a.as_name or p.name
        sdir = Path(a.incdir).resolve() if a.incdir else p.parent
        seed = Seed(sdir / name, name, p.read_text(encoding="utf-8", errors="surrogateescape"),
                    [], [], False, "-fduck-generics" in a.kairo_args, None)
        o = evaluate(runner, seed.text, seed, oracles, True, kals)
        print(o.transcript())
        for f in o.findings:
            print(f"[{f.oracle}] {f.detail}\n  sig: {f.signature!r}")
        print(f"{len(o.findings)} finding(s)")
        if kals:
            kals.shutdown()
            shutil.rmtree(runner.work, ignore_errors=True)
        return 1 if o.findings else 0

    seeds, skipped = load_seeds(Path(a.corpus).resolve(), a.filter, a.grep)
    runnable = [s for s in seeds if s.skip is None]
    for s in seeds:
        if s.skip:
            skipped[s.skip] = skipped.get(s.skip, 0) + 1
    if not runnable:
        sys.exit(f"sema_fuzz: no runnable seeds under {a.corpus}")
    rng_seed = a.seed if a.seed is not None else random.randrange(1 << 32)
    store = Store(out)
    cache = SeedCache(out, kairo, oracles, not a.no_cache)
    mut = Mutator(runnable, rng_seed)
    allowed = [m for m in a.mutations.split(",") if m] or list(mut.ops)
    unknown = set(allowed) - set(mut.ops)
    if unknown:
        sys.exit(f"sema_fuzz: unknown mutation(s) {', '.join(sorted(unknown))}; have {', '.join(mut.ops)}")
    print(f"kairo   {kairo}\nseeds   {len(runnable)} runnable from {a.corpus}"
          f"{' (filter ' + a.filter + ')' if a.filter else ''}\nrng     --seed {rng_seed}\n"
          f"out     {out}\njobs    {a.jobs}\noracles {','.join(sorted(oracles))}", flush=True)
    if not a.seeds_only:
        print(f"mutate  {','.join(allowed)}", flush=True)

    stop = threading.Event()
    signal.signal(signal.SIGINT, lambda *_: stop.set())
    slock = threading.Lock()
    stats: dict = {"runs": 0, "new": 0, "tc_clean": 0, "cg": 0, "cached": 0, "duck": 0,
                   "xfail_hits": 0, "expected_by_test": 0, "per_oracle": {}, "seed_hits": {}, "mut": {}}
    t_start = time.monotonic()

    def bump(path: list[str], n: int = 1) -> None:
        with slock:
            d = stats
            for k in path[:-1]:
                d = d.setdefault(k, {})
            d[path[-1]] = d.get(path[-1], 0) + n

    def handle(text: str, seed: Seed, o: Outcome, mutations: list[str]) -> None:
        for f in o.findings:
            if seed.xfail:
                bump(["xfail_hits"])
                continue
            if seed.expected(f, o.transcript()):
                bump(["expected_by_test"])
                continue
            bump(["per_oracle", f.oracle])
            if a.seeds_only:
                with slock:
                    stats["seed_hits"].setdefault(f.oracle, []).append(seed.rel)
            got = store.claim(f)
            if got == "sample":
                save_sample(store.dirof(f), text, seed, mutations)
                continue
            if got != "new":
                continue
            ok = confirm(runner, text, seed, f, oracles)
            d = store.settle(f, ok)
            if d is None:
                print(f"\ndropped [{f.oracle}] (did not reproduce 3 times): {f.signature.splitlines()[0][:120]}",
                      flush=True)
                continue
            bump(["new"])
            print(f"\nNEW [{f.oracle}] {d.relative_to(out)}: {f.signature.splitlines()[0][:150]} "
                  f"(seed {seed.rel})", flush=True)
            save(d, runner, text, seed, o, f, oracles, a.min_budget, mutations)

    # Clean seeds are drawn four times as often: they give accept the most.
    # An XFAIL seed is a known failure on record: its mutants rediscover it.
    weights = []
    for s in runnable:
        c = cache.tc_clean(s)
        weights.append(0.0 if s.xfail else 4.0 if c else (1.0 if c is False else 2.0))
    if not a.seeds_only and not any(weights):
        sys.exit("sema_fuzz: every selected seed is XFAIL")

    def one(idx: int) -> None:
        if stop.is_set():
            return
        if a.seeds_only:
            seed = runnable[idx]
            hit = cache.get(seed)
            if hit is not None and not hit.get("findings"):
                bump(["cached"])
                bump(["runs"])
                if hit.get("tc_clean"):
                    bump(["tc_clean"])
                return
            o = evaluate(runner, seed.text, seed, oracles, True, kals)
            text, mutations = seed.text, []
        else:
            rng = random.Random(rng_seed * 1_000_003 + idx)
            seed = rng.choices(runnable, weights)[0]
            got = mut.mutate(rng, seed.text, allowed)
            if got is None:
                bump(["mut", "(none applicable)"])
                return
            text, mutations = got
            nd = a.nondet_every > 0 and idx % a.nondet_every == 0
            o = evaluate(runner, text, seed, oracles, nd, kals)
            for m in set(mutations):
                bump(["mut", m, "applied"])
                if o.tc_clean:
                    bump(["mut", m, "tc_clean"])
                if o.findings:
                    bump(["mut", m, "findings"])
        bump(["runs"])
        if o.tc_clean:
            bump(["tc_clean"])
        if o.cg is not None:
            bump(["cg"])
        if o.notes:
            bump(["duck"])
        if a.seeds_only:
            cache.put(seed, {"tc_clean": o.tc_clean, "findings": [f.oracle for f in o.findings],
                             "tc_rc": o.tc.rc if o.tc else None})
        handle(text, seed, o, mutations)

    total = len(runnable) if a.seeds_only else (a.iterations or None)
    idx = errors = 0
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        pending: set[cf.Future] = set()
        last = 0.0
        while not stop.is_set():
            if total is not None and idx >= total and not pending:
                break
            if a.time and time.monotonic() - t_start > a.time:
                break
            while len(pending) < a.jobs * 2 and (total is None or idx < total):
                pending.add(ex.submit(one, idx))
                idx += 1
            done, pending = cf.wait(pending, timeout=0.5, return_when=cf.FIRST_COMPLETED)
            for fu in done:
                if fu.exception():
                    errors += 1
                    print(f"\nsema_fuzz: worker error: {fu.exception()!r}", file=sys.stderr)
            now = time.monotonic()
            if now - last > 5:
                last = now
                el = now - t_start
                if a.seeds_only:
                    cache.flush()
                print(f"\r{stats['runs']} runs  {stats['runs'] / max(el, 1e-9):.1f}/s  "
                      f"{stats['tc_clean']} tc-clean  {stats['new']} new  {len(store.seen)} unique  "
                      f"{el:.0f}s", end="", flush=True)
        stop.set()  # a --time stop: queued work returns at once
        cf.wait(pending)
    if a.seeds_only:
        cache.flush()
    if kals:
        kals.shutdown()
    shutil.rmtree(runner.work, ignore_errors=True)

    el = time.monotonic() - t_start
    summary = {
        "kairo": str(kairo), "seed": rng_seed, "mode": "seeds-only" if a.seeds_only else "mutate",
        "wall_s": round(el, 1), "seeds_runnable": len(runnable), "skipped": skipped,
        "runs": stats["runs"], "cached_clean": stats["cached"], "tc_clean": stats["tc_clean"],
        "compiled": stats["cg"], "duck_generics_cl": stats["duck"], "xfail_seed_hits": stats["xfail_hits"],
        "accept_expected_by_test": stats["expected_by_test"],
        "hits_per_oracle": stats["per_oracle"], "new_signatures": stats["new"],
        "dropped_unreproducible": store.dropped, "unique_signatures": len(store.seen),
        "mutations": stats["mut"], "seed_hits": stats["seed_hits"],
        "hits_per_signature": {f"{o}/{store.dirof(Finding(o, sig, '')).name}": n + 1
                               for (o, sig), n in store.seen.items()},
    }
    (out / "runs").mkdir(parents=True, exist_ok=True)
    (out / "runs" / f"{time.strftime('%Y%m%d-%H%M%S')}-{summary['mode']}.json").write_text(
        json.dumps(summary, indent=1))
    print(f"\n{stats['runs']} runs in {el:.0f}s ({stats['tc_clean']} type-check clean, "
          f"{stats['cg']} compiled), {stats['new']} new signature(s), {store.dropped} dropped as "
          f"unreproducible, {len(store.seen)} unique total; rerun with --seed {rng_seed}")
    print("skipped: " + ", ".join(f"{k}: {v}" for k, v in sorted(skipped.items())))
    print("hits per oracle: " + (", ".join(f"{k}: {v}" for k, v in sorted(stats["per_oracle"].items())) or "none"))
    if stats["mut"]:
        for m, v in sorted(stats["mut"].items()):
            print(f"  {m:12} {v}")
    rows = write_summary(out, load_known(a.known))
    if errors:
        print(f"sema_fuzz: {errors} input(s) not checked (worker errors above)", file=sys.stderr)
        return 1
    return 1 if (any(r["known"] is None for r in rows) if a.known else stats["new"]) else 0


if __name__ == "__main__":
    sys.exit(main())
