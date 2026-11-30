#!/usr/bin/env python3
"""Convert the toolchain's cxx::std::vector uses to Kairo vectors ([T]) or LLVM vectors.

vector_migrate.k beside this file is the walker: it runs the compiler's front end to Sema
on one tool's entry file and prints facts (the declarations whose type mentions the vector,
where each is spelled, which flow into each other, how each is used). It is built exactly
like a tool of the tree: the command comes from the repository's build.py (--print-command
for kparse, the smallest target over the same roots), with the entry and the output swapped.

This script builds the walker, runs it once per tool with that tool's own compile command,
merges the facts, and decides. Declarations whose values flow into each other form a class,
and a class changes type all together or not at all:

    KEEP      C++ takes or gives a value of the class, its element cannot be moved, the
              audit says keep, or the class leaves the files in scope (--roots): one of its
              declarations is outside them, or a use outside them would need an edit;
    MANUAL    a use the walker does not model, or a member with no certain translation;
    LLVM      an LLVM range is taken of it, or its element is an LLVM view: the spelling
              becomes llvm::SmallVector<T, N> and the members stay;
    CONVERT   everything else: the spelling becomes [T] and each member call its Kairo name.

    python3 Scripts/VectorMigrate/build.py                    # build the walker
    python3 Scripts/VectorMigrate/build.py --check            # build, then check fixtures/
    python3 Scripts/VectorMigrate/build.py --report           # dry run over every tool
    python3 Scripts/VectorMigrate/build.py --report --roots Compiler/Sema/Check
    python3 Scripts/VectorMigrate/build.py --apply --tree <checkout> --roots <dir>...
    python3 Scripts/VectorMigrate/build.py --decisions table.tsv --summary counts.md
    python3 Scripts/VectorMigrate/build.py --apply --targets --tree <checkout>
    python3 Scripts/VectorMigrate/build.py --probe <copy>     # then build <copy>, run it with
    python3 Scripts/VectorMigrate/build.py --probe-read <dir> --profile sizes.tsv   # $KAIRO_VEC_PROFILE=<dir>

--report prints one line per declaration and per reason, each "<VERDICT> <file>:<line>:<col>
<class> <text>", then the totals per directory. --audit and --deferred name the survey files
whose verdicts the report is compared with (a difference is a DISAGREE line, and the class
takes the more cautious of the two). A FORWARDER line is a std-named member called on a
Kairo vector, which compiles through a deprecated forwarder: a conversion must add none. A
MANUAL line with "-" for its class is a vector no declaration accounts for; the last of
them come from reading the text of each walked file for 'cxx::std::vector', which checks
that the walk missed nothing and decides nothing. --apply writes the edits of the CONVERT
and LLVM classes by byte offset, after checking the bytes at each offset are the ones the
walker saw, and runs kfmt on the files it touched. It needs --tree and writes nowhere else.

--decisions runs the five-way stage (targets.py beside this file): what each class should
become ([T], a slice, a fixed array, an llvm::SmallVector for a temp, an arena container,
or C++), with a reason and a confidence, one row
per declaration. --profile names the size profile the inline size of a small buffer is
read from: --probe writes the probes that measure it into a scratch copy of the tree,
and --probe-read turns what a compiler built from that copy wrote into the profile
(size_profile.py). It reads no survey file to decide;
--summary compares its table with --audit afterwards. --apply --targets writes the edits of
that stage in place of the plain report's: the classes whose target the facts prove and the
tool can spell ([T], slices, fixed arrays, small buffers), each together with the classes
it is cut from. Before it writes, --apply --targets reads the tree again: the decisions are
those of the tree it is given, never of an earlier walk.

--post-check <base> walks --tree, a tree rewritten from <base>, and <base>, and fails on
every by-value read of a value that moves, out of what is no local of its function (a
field of self, a global, what a pointer or an @inout parameter names), that <base> does
not have: a copy the rewrite turned into a move that empties its source.

--roots limits what is edited, never what is walked. A use outside the roots that reads the
same on both types (a subscript by a usize, a loop over the elements) does not hold a class
back; a member call, a cast, a copy or a declaration there does.

A directory under fixtures/ may hold a file 'args' with the --roots, --audit, --deferred and
--targets of its run, each path relative to the directory.
"""
import argparse
import hashlib
import os
import re
import shlex
import shutil
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import size_profile  # noqa: E402  (the probes that measure a temp's size, beside this file)
import targets  # noqa: E402  (the five-way stage, beside this file)
ROOT = HERE.parents[1]
ENTRY = HERE / "vector_migrate.k"
TOOLS = ["kairo", "kcc", "kld", "ksys", "kfmt", "kals", "kunit"]
WALKED = ["Compiler", "Analyzer", "Linker", "Extras"]
SMALL_N = 8  # inline elements of an llvm::SmallVector the tool writes when nothing says how many

# std::vector member -> what a Kairo vector calls it. Each spelling is a declaration in
# Lib/builtin/containers/vector.k or slice.k; a member not listed here has no translation
# the tool is certain of (iterators, insert and erase by iterator, data(), swap, resize(n),
# which needs a Default element) and keeps its whole class MANUAL.
RENAME = {"push_back": "push", "emplace_back": "push", "empty": "is_empty", "pop_back": "pop"}
# The members after which the address of an element is no longer valid.
GROWS = {"push_back", "emplace_back", "insert", "resize", "reserve", "assign", "erase", "clear",
         "pop_back", "shrink_to_fit", "swap"}
SAME = {"size": 0, "clear": 0, "capacity": 0, "shrink_to_fit": 0, "reserve": 1, "resize": 2}
ARITY = {"push_back": 1, "emplace_back": 1, "empty": 0, "pop_back": 0, "back": 0, "front": 0, "at": 1}
# The std::vector members an llvm::SmallVector has under the same name and with the same
# meaning: a class that becomes one keeps its member calls. 'at' is not among them (a
# SmallVector has none): it is respelled as a subscript.
SMALL_VECTOR_HAS = {"push_back", "emplace_back", "pop_back", "size", "empty", "clear", "back", "front", "data",
                    "reserve", "resize", "capacity", "begin", "end", "rbegin", "rend", "erase", "insert", "assign"}
# A keep pin that hands C++ the vector's iterators or its storage, not the vector.
STORAGE = "its iterators or storage are handed to C++"


# --- building and running the walker -------------------------------------------------------

def print_commands(a, tree: Path, targets: list) -> dict:
    """Each target's compile command, as the build.py of 'tree' would run it."""
    argv = [sys.executable, str(tree / "build.py"), "--single", "--no-prebuild", "--print-command",
            "--debug" if a.debug else "--release", "--out", str(a.out / "tree")]
    if a.kairo:
        argv += ["--kairo", a.kairo]
    argv += a.build_arg
    r = subprocess.run(argv + targets, cwd=tree, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"build.py --print-command failed ({r.returncode}):\n{r.stdout}{r.stderr}")
    out = {}
    lines = r.stdout.splitlines()
    for i, l in enumerate(lines):
        if l.startswith("# ") and "(cwd" in l and i + 1 < len(lines):
            out[l.split()[1]] = shlex.split(lines[i + 1])
    missing = [t for t in targets if t not in out]
    if missing:
        sys.exit(f"build.py printed no command for {', '.join(missing)}")
    return out


def build(a) -> Path:
    cmd = print_commands(a, ROOT, ["kparse"])["kparse"]
    exe = a.out / "bin" / "vector_migrate"
    exe.parent.mkdir(parents=True, exist_ok=True)
    argv = []
    i = 0
    while i < len(cmd):
        x = cmd[i]
        if x.endswith("ParseOnceTest.k"):
            x = str(ENTRY)
        elif x == "-o":
            argv += ["-o", str(exe)]
            i += 2
            continue
        elif x == "--cache-dir":
            argv += ["--cache-dir", str(a.out / "cache")]
            i += 2
            continue
        argv.append(x)
        i += 1
    print("vector_migrate: " + shlex.join(argv), flush=True)
    r = subprocess.run(argv, cwd=ROOT)
    if r.returncode != 0:
        sys.exit(f"vector_migrate did not build ({r.returncode})")
    link_libs(Path(cmd[0]), a.out / "lib")
    return exe


def link_libs(kairo: Path, lib: Path) -> None:
    """The shared libraries the binary loads through its $ORIGIN/../lib rpath, which a
    tree build gets from stage_tree.py: libLLVM and libclang-cpp from the LLVM build it
    linked against, and the libc++ they need from a staged tree of this checkout (a
    worktree's main checkout counts). Without them the loader takes the host's."""
    lib.mkdir(parents=True, exist_ok=True)
    want = list((ROOT / "build" / "llvm" / "lib").glob("libLLVM.so.*"))
    want += list((ROOT / "build" / "llvm" / "lib").glob("libclang-cpp.so.*"))
    roots = [ROOT]
    common = subprocess.run(["git", "rev-parse", "--path-format=absolute", "--git-common-dir"],
                            cwd=ROOT, capture_output=True, text=True).stdout.strip()
    if common:
        roots.append(Path(common).parent)
    for r in roots:
        # A host tree (<triple>/release, <triple>/debug) before any other staged one.
        staged = sorted((r / "build").glob("*/*/lib/libc++.so.1"),
                        key=lambda p: (p.parent.parent.name not in ("release", "debug"), str(p)))
        if staged:
            want += [staged[0], staged[0].with_name("libc++abi.so.1")]
            break
    for so in want:
        if not so.is_file():
            continue
        dst = lib / so.name
        if dst.is_symlink() or dst.exists():
            dst.unlink()
        dst.symlink_to(so.resolve())
    # The rest of a staged tree, which the front end finds beside its binary: the clang
    # resource dir and the sysroot from the compiler's own tree, and this checkout's
    # library (Lib/builtin, Lib/std, Lib/rt), which the tree's tools are checked against.
    seed = kairo.resolve().parent.parent
    links = {lib / "clang": seed / "lib" / "clang", lib.parent / "sysroot": seed / "sysroot"}
    for d in ("builtin", "std", "rt"):
        links[lib / d] = ROOT / "Lib" / d
    for dst, src in links.items():
        if not src.exists():
            continue
        if dst.is_symlink() or dst.exists():
            dst.unlink()
        dst.symlink_to(src.resolve())


def front_end_args(cmd: list) -> list:
    """A tool's compile command as the walker's arguments: its .k entry and flags, without
    the other inputs and the outputs (only the front end runs)."""
    drop_with_arg = {"-o", "--cache-dir"}
    out = []
    i = 1
    while i < len(cmd):
        x = cmd[i]
        if x in drop_with_arg:
            i += 2
            continue
        if x.endswith((".o", ".cpp", ".cc", ".c")) or x == "--sema-agreement-summary":
            i += 1
            continue
        out.append(x)
        i += 1
    return out


def walk(exe: Path, argv: list, cwd: Path, roots: list, log: Path) -> list:
    """One run of the walker: its fact lines. Exits when the front end did not run."""
    env = dict(os.environ)
    env["VECTOR_MIGRATE_ROOTS"] = ":".join(roots)
    with log.open("w") as f:
        r = subprocess.run([str(exe)] + argv, cwd=cwd, env=env, stdout=f, stderr=subprocess.STDOUT)
    lines = log.read_text(errors="replace").splitlines()
    if r.returncode != 0:
        tail = "\n".join(l for l in lines if l.startswith(("DIAG", "vector_migrate:")))[-4000:]
        sys.exit(f"the walker failed ({r.returncode}) on {argv[0]}; see {log}\n{tail}")
    return lines


def collect(a, exe: Path, tree: Path) -> list:
    """The merged facts of every tool's run over 'tree'."""
    tools = a.tools or TOOLS
    cmds = print_commands(a, tree, tools)
    roots = [str(tree / d) + "/" for d in WALKED]
    seen = {}
    # One directory of facts per tree walked: --reuse must not read another tree's.
    facts = a.out / "facts" / f"{tree.name}-{hashlib.sha1(str(tree).encode()).hexdigest()[:8]}"
    facts.mkdir(parents=True, exist_ok=True)
    for t in tools:
        log = facts / f"{t}.txt"
        if not (a.reuse and log.is_file()):
            walk(exe, front_end_args(cmds[t]), tree, roots, log)
        n = 0
        for l in log.read_text(errors="replace").splitlines():
            if "\t" in l and l not in seen:
                seen[l] = t
                n += 1
        print(f"{t}: {n} new facts", file=sys.stderr, flush=True)
    return list(seen)


# --- the model -----------------------------------------------------------------------------

class Node:
    def __init__(self, f):
        (self.key, self.kind, self.name, self.file, off, line, col, self.mode, written,
         self.flags, self.text) = (f + [""] * 11)[:11]
        self.off, self.line, self.col, self.written = int(off), int(line), int(col), written == "1"
        self.flags = set(x for x in self.flags.split(",") if x)

    def where(self):
        return f"{self.file}:{self.line}:{self.col}"


class Released(set):
    """The release list: the asks read as ties by name only, as {(record, name)}, and in
    'moves' the moves read as right the way they are written, as {(file, expression): n}."""

    def __init__(self):
        super().__init__()
        self.moves = {}


def load_released(path) -> set:
    """What a person has read, from a file of tab-separated lines ('#' starts a comment).

    'Record::name<TAB>why': an ask found to be a tie by name only. A declaration of that
    name in that record is not what any per-instance use of the name reaches.

    'move<TAB>file<TAB>expression<TAB>n<TAB>why': the 'n' moves of that expression in that
    file, out of a member of self or of what a pointer names, each read to its function's
    end: the source is assigned again, or dropped, before anything reads it. A file with
    another number of such moves is one nobody has read."""
    out = Released()
    if not path:
        return out
    for line in Path(path).read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        cells = [c.strip() for c in line.split("\t")]
        if cells[0] == "move":
            if len(cells) < 5 or not cells[3].isdigit():
                sys.exit(f"{path}: a move is 'move<TAB>file<TAB>expression<TAB>count<TAB>why': '{line}'")
            out.moves[(cells[1], cells[2])] = int(cells[3])
            continue
        what = line.split("\t", 1)[0].strip()
        if "::" not in what:
            sys.exit(f"{path}: '{what}' is not Record::name")
        record, name = what.rsplit("::", 1)
        out.add((record, name))
    return out


class Model:
    def __init__(self, lines: list, tree: Path, released=None):
        self.tree = str(tree.resolve()) + "/"
        self.released, self.released_used, self._records = set(released or ()), set(), {}
        self.read_moves, self.read_moves_used = dict(getattr(released, "moves", {})), set()
        self.nodes, self.sites, self.members = {}, defaultdict(list), defaultdict(list)
        self.edges, self.pins = [], defaultdict(list)
        self.casts, self.copies, self.binders = defaultdict(list), defaultdict(list), defaultdict(list)
        self.record_copies, self.owners, self.holds = defaultdict(list), {}, defaultdict(set)
        self.unclaimed, self.files, self.unchecked, self.diags, self.forwarders = [], {}, [], [], []
        self.fn_of, self.asked_fns, self.asked_names = {}, {}, {}
        # Every place a name is asked for, and every pin by its offset: what tie_asks reads.
        self.asked_sites, self.pin_offs = defaultdict(list), defaultdict(list)
        self.tied_fns, self.tied_fields, self.joined_fns = set(), set(), set()
        self.borrows, self.moves, self.refers = defaultdict(list), defaultdict(list), set()
        # What the five-way stage (targets.py) reads: element writes, nodes a closure
        # captures, constructions with arguments, loops and functions per file, how each
        # record is built, the records that hold an arena, pointers that may be null.
        self.writes, self.captured, self.ctor_args = defaultdict(list), set(), defaultdict(list)
        self.loops, self.fns = defaultdict(list), defaultdict(list)
        self.made, self.made_at, self.arena_owners = defaultdict(set), {}, set()
        self.nullable, self.held_as_element = defaultdict(list), set()
        self.type_spans, self.pin_at, self.made_sites = {}, defaultdict(dict), defaultdict(list)
        self.usize_subs, self.ranged, self.u32_subs = defaultdict(list), defaultdict(list), set()
        # The call each argument edge belongs to, by (file, the argument's offset); the
        # record each function is a method of; the copies that are a local's last read;
        # the addresses taken of an element; the moves out of what is no local.
        self.call_of, self.fn_owner, self.last_copies = {}, {}, set()
        self.element_addrs, self.moved_out = defaultdict(list), []
        # What the walk reported per file, as byte ranges and offsets: a vector spelled
        # outside all of them is one the walk missed.
        self.ranges, self.marks = defaultdict(list), defaultdict(list)
        for l in lines:
            f = l.split("\t")
            k = f[0]
            if k == "N":
                f[1], f[4] = self.rel_key(f[1]), self.rel(f[4])
                n = Node(f[1:])
                self.nodes.setdefault(n.key, n)
            elif k == "S":
                self.sites[self.rel_key(f[1])].append((f[2], self.rel(f[3])) + tuple(int(x) for x in f[4:9]))
                self.ranges[self.rel(f[3])].append((int(f[4]), int(f[7])))
            elif k == "T":
                self.ranges[self.rel(f[2])].append((int(f[3]), int(f[4])))
                self.type_spans.setdefault(self.rel_key(f[1]), (self.rel(f[2]), int(f[3]), int(f[4])))
            elif k == "R":
                self.refers.add(self.rel_key(f[1]))
            elif k == "A":
                self.borrows[self.rel_key(f[1])].append((self.rel(f[2]), int(f[3]), int(f[4]), int(f[5]), int(f[6]),
                                                         self.rel_key(f[7]) if len(f) > 7 else ""))
                self.marks[self.rel(f[2])].append(int(f[3]))
            elif k == "V":
                self.moves[self.rel_key(f[1])].append(dict(
                    file=self.rel(f[2]), line=int(f[4]), col=int(f[5]), cs=int(f[6]), as_=int(f[7]),
                    ae=int(f[8]), ce=int(f[9]), used=int(f[10]), why=f[11] if len(f) > 11 else ""))
                self.marks[self.rel(f[2])].append(int(f[3]))
            elif k == "E":
                self.edges.append((self.rel_key(f[1]), self.rel_key(f[2]), self.rel(f[3]), int(f[5]), f[7],
                                   int(f[8]), int(f[9])))
                if len(f) > 10 and f[10] != "0":
                    self.call_of[(self.rel(f[3]), int(f[8]))] = int(f[10])
            elif k == "P":
                self.pins[self.rel_key(f[1])].append((f[2], self.rel(f[3]), int(f[5]), int(f[6]), f[7]))
                self.marks[self.rel(f[3])].append(int(f[4]))
                self.pin_at[self.rel(f[3])].setdefault(int(f[4]), self.rel_key(f[1]))
                self.pin_offs[self.rel(f[3])].append((int(f[4]), self.rel_key(f[1]), f[7]))
            elif k == "M":
                args = [(int(f[i]), int(f[i + 1]), f[i + 2]) for i in range(17, len(f) - 2, 3)]
                self.members[self.rel_key(f[1])].append(dict(
                    name=f[2], file=self.rel(f[3]), line=int(f[5]), col=int(f[6]), sep=f[7],
                    rs=int(f[8]), re=int(f[9]), ss=int(f[10]), ns=int(f[11]), ne=int(f[12]),
                    ce=int(f[13]), stmt=f[14] == "1", simple=f[15] == "1", args=args))
            elif k == "X":
                self.casts[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4]), int(f[6]), int(f[7]), f[8] == "1", f[9]))
                if len(f) > 10 and f[10] == "1":
                    self.u32_subs.add((self.rel(f[2]), int(f[6])))
            elif k == "B":
                self.binders[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4]), int(f[6]), f[7] == "1"))
            elif k == "Y":
                self.copies[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4]), int(f[6]), int(f[7]), f[8] == "1"))
                if len(f) > 9 and f[9] == "1":
                    self.last_copies.add((self.rel(f[2]), int(f[6])))
            elif k == "C":
                # The last read of a plain local is no copy: a record that cannot be
                # copied is moved there, as the C++ copy would have let it be.
                if not (len(f) > 6 and f[6] == "1"):
                    self.record_copies[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4])))
            elif k == "O":
                self.owners[self.rel_key(f[1])] = self.rel_key(f[2])
            elif k == "H":
                self.holds[self.rel_key(f[2])].add(self.rel_key(f[1]))
                if len(f) > 3 and f[3] == "element":
                    self.held_as_element.add((self.rel_key(f[1]), self.rel_key(f[2])))
            elif k == "G":
                self.fn_of[self.rel_key(f[1])] = (self.rel_key(f[2]), f[3])
            elif k == "Q":
                asked = self.asked_fns if f[1] == "fn" else self.asked_names
                asked.setdefault(self.rel_key(f[2]) if f[1] == "fn" else f[2],
                                 (f"{self.rel(f[3])}:{f[5]}:{f[6]}", f[7]))
                if f[1] != "fn":
                    self.asked_sites[f[2]].append((self.rel(f[3]), int(f[4]), int(f[5]), int(f[6]), f[7]))
            elif k == "W":
                self.forwarders.append((self.rel(f[1]), int(f[3]), int(f[4]), f[5]))
            elif k == "U":
                self.unclaimed.append((self.rel(f[1]), int(f[3]), int(f[4]), f[5]))
                self.marks[self.rel(f[1])].append(int(f[2]))
            elif k == "F":
                self.files[self.rel(f[1])] = (int(f[2]), f[3] if len(f) > 3 else "")
            elif k == "I":
                self.writes[self.rel_key(f[1])].append((self.rel(f[2]), int(f[3]), int(f[4]), f[6]))
            elif k == "J":
                self.captured.add(self.rel_key(f[1]))
            elif k == "K":
                args = [(int(f[i]), int(f[i + 1]), f[i + 2]) for i in range(12, len(f) - 2, 3)]
                self.ctor_args[self.rel_key(f[1])].append(dict(
                    file=self.rel(f[2]), line=int(f[4]), col=int(f[5]), cs=int(f[6]), es=int(f[7]),
                    ee=int(f[8]), ce=int(f[9]), name_end=int(f[10]), args=args))
                self.marks[self.rel(f[2])].append(int(f[3]))
            elif k == "L":
                self.loops[self.rel(f[1])].append((int(f[2]), int(f[3]), f[4], int(f[5])))
            elif k == "Z":
                self.fns[self.rel(f[2])].append((int(f[3]), int(f[4]), self.rel_key(f[1]), f[5],
                                                 f[6] if len(f) > 6 else ""))
                if len(f) > 7 and f[7]:
                    self.fn_owner[self.rel_key(f[1])] = self.rel_key(f[7])
            elif k == "D":
                rk = self.rel_key(f[1])
                self.made[rk].add(f[2])
                self.made_at.setdefault((rk, f[2]), f"{self.rel(f[3])}:{f[5]}:{f[6]}")
                if f[2] != "value":
                    self.made_sites[rk].append((self.rel(f[3]), int(f[4])))
            elif k == "AO":
                self.arena_owners.add(self.rel_key(f[1]))
            elif k == "XS":
                self.usize_subs[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4]), int(f[6]), int(f[7]), f[8] == "1"))
            elif k == "RF":
                self.ranged[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4])))
            elif k == "NL":
                self.nullable[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4]), f[6] if len(f) > 6 else ""))
            elif k == "DP":
                self.element_addrs[self.rel_key(f[1])].append((self.rel(f[2]), int(f[4]), int(f[5]), int(f[6]), int(f[7])))
            elif k == "MV":
                self.moved_out.append(dict(file=self.rel(f[1]), at=int(f[2]), line=int(f[3]), col=int(f[4]),
                                           end=int(f[5]), root=f[6], text=f[7] if len(f) > 7 else ""))
            elif k == "UNCHECKED":
                self.unchecked.append(self.rel(f[1]))
            elif k == "DIAG":
                self.diags.append(f[1].replace(self.tree, ""))
        self.tie_asks()
        self.sorts = defaultdict(list)
        self.plain_sorts()
        self.created, self.create_copies = set(), defaultdict(list)
        self.follow_creates()
        self.release_nested()

    def source(self, file: str) -> bytes:
        p = Path(file) if os.path.isabs(file) else Path(self.tree) / file
        if file not in self._texts:
            self._texts[file] = p.read_bytes() if p.is_file() else b""
        return self._texts[file]

    def natural_order(self, name: str) -> bool:
        """True when 'name' is the one function of that name in the walked files and it
        is '<' on two strings or two numbers: 'fn f(const a: string, const b: string) ->
        bool { return a < b }'. A sort by it is a sort by the elements' own order, and
        elements that compare equal are the same value, so a stable sort and an unstable
        one give the same vector."""
        last = name.split("::")[-1]
        found = [(f, s, e) for f, spans in self.fns.items() for s, e, _k, kind, n in set(spans)
                 if kind != "closure" and n == last]
        if len(found) != 1:
            return False
        f, s, e = found[0]
        text = b" ".join(self.source(f)[s:e].split())
        ty = rb"(?:string|[iu](?:8|16|32|64|size)|f32|f64|char)"
        return re.fullmatch(rb"(?:pub\s+|priv\s+|inline\s+|static\s+)*fn " + re.escape(last.encode())
                            + rb"\s*\(\s*(?:const )?(\w+): (" + ty + rb"), (?:const )?(\w+): \2\s*\) -> bool"
                            rb" \{ return \1 < \3 \}", text) is not None

    def release_nested(self):
        """A vector that is an argument of a C++ container (the value of a StringMap)
        changes type where it is spelled: a Kairo vector can be such a value. The walk
        does not follow what is read out of the container, so it holds the declaration.
        One on the release list is a container a person has read every use of: each
        takes or gives the whole value through a function that has a Kairo overload, or
        asks the container itself. It is not held."""
        for key in list(self.pins):
            n = self.nodes.get(key)
            if n is None or n.kind != "field" or not self.is_released(key, n.name):
                continue
            self.pins[key] = [p for p in self.pins[key]
                              if not (p[4].startswith(NESTED_PIN) or p[4] in (CONTAINER_MEMBER, NOT_MODELLED))]

    def follow_creates(self):
        """'@create T(args)' builds a T: an argument that is a vector is passed to the
        parameter of T's constructor, as in 'T(args)'. The walk reaches the constructor
        there only through a generic function, so it pins the argument ('passed to
        create through a parameter that does not name the vector') and holds every
        constructor that takes a vector. Where the text names T and exactly one
        constructor of T takes that many arguments with a vector at that place, the
        argument is tied to its parameter and the pin goes; a record whose every vector
        handed to an '@create' in the walked files is read this way no longer holds its
        constructors (created). Where the parameter takes its vector by value, the
        argument gets '.copy()' (create_copies): C++ copied it there, and a Kairo vector
        would be moved out of what the argument names."""
        ctors = defaultdict(list)
        for file, spans in self.fns.items():
            for s, e, key, kind, name in set(spans):
                own = self.fn_owner.get(key)
                if kind != "closure" and name and own and self.record_name(own) == name:
                    ctors[name].append(self.fn_shape(file, s, e, key, name))
        sites, unread = defaultdict(list), set()
        for file in self.files:
            text = self.source(file)
            for hit in re.finditer(rb"@create\s+([\w:]+)\s*(<[^()\n]*>)?\s*\(", text):
                name = hit.group(1).decode().split("::")[-1]
                got = split_list(text, hit.end() - 1)
                if hit.group(2) or got is None or any(not c["known"] for c in ctors.get(name, [])):
                    unread.add(name)   # a generic record, or an argument list the text does not show
                    continue
                items = [it for it in got[0] if text[it[0]:it[1]].strip()]
                fits = [c for c in ctors.get(name, []) if c["need"] <= len(items) <= c["total"]]
                sites[file].append((items, fits, name))
        for key in list(self.pins):
            kept = []
            for pin in self.pins[key]:
                kind, file, line, col, why = pin
                tied = False
                if kind == "manual" and why == CREATE_ARG:
                    for at, k, w in self.pin_offs.get(file, []):
                        if k != key or w != why or self.line_of(file, at) != line:
                            continue
                        for items, fits, name in sites.get(file, []):
                            for i, (a, b) in enumerate(items):
                                if not (a <= at < b):
                                    continue
                                takes = [c for c in fits if i in c["vectors"]]
                                if len(takes) == 1 and name not in unread:
                                    param = takes[0]["vectors"][i]
                                    self.edges.append((param, key, file, line, f"passed to '{name}'", a, b))
                                    self.call_of[(file, a)] = items[0][0]
                                    tied = True
                                    # A parameter that takes its vector by value copied it in
                                    # C++; a Kairo vector passed so is moved out of what the
                                    # argument names.
                                    pn = self.nodes.get(param)
                                    if pn is not None and pn.mode in ("value", "move") \
                                            and not "".join(pn.text.split()).startswith(("*", "unsafe*")):
                                        lead = len(text[a:b]) - len(text[a:b].lstrip())
                                        tail = len(text[a:b]) - len(text[a:b].rstrip())
                                        self.create_copies[key].append((file, a + lead, b - tail))
                                else:
                                    unread.add(name)   # two constructors could take it, or none
                if not tied:
                    kept.append(pin)
            self.pins[key] = kept
        for name, cands in ctors.items():
            if name not in unread:
                self.created |= {c["key"] for c in cands}

    def plain_sorts(self):
        """'sort(v.begin(), v.end())' with no comparator, or with one that is the elements'
        own order (natural_order), from llvm or std, is 'v.sort()' on a Kairo vector (a
        stable sort: the same order wherever the elements have one).
        Such a call no longer holds its vector as C++ storage: its two pins go, and
        sorts[key] = [(file, start, end, text)] is the edit, written when the class
        becomes a Kairo vector. A sort with a comparator keeps its pins: a Kairo sort_by
        takes a function that returns an Ordering, which a person writes."""
        for key in list(self.pins):
            calls = {}
            for pin in self.pins[key]:
                kind, file, line, col, why = pin
                if kind != "keep" or STORAGE not in why or "'sort'" not in why:
                    continue
                text = self.source(file)
                for at, k, w in self.pin_offs.get(file, []):
                    if k != key or w != why or self.line_of(file, at) != line:
                        continue
                    # The call the argument belongs to: the '(' still open before it.
                    open_at, depth = -1, 0
                    for i in range(at - 1, max(0, at - 2000), -1):
                        ch = text[i:i + 1]
                        if ch == b")":
                            depth += 1
                        elif ch == b"(":
                            if depth == 0:
                                open_at = i
                                break
                            depth -= 1
                    head = re.search(rb"((?:llvm|cxx::std|std)::sort)\s*$", text[max(0, open_at - 40):open_at]) \
                        if open_at >= 0 else None
                    if head is None:
                        continue
                    start = open_at - (len(text[max(0, open_at - 40):open_at]) - head.start(1))
                    got = split_list(text, open_at)
                    # A list written one argument a line ends with a comma.
                    items = [it for it in got[0] if text[it[0]:it[1]].strip()] if got else []
                    if len(items) not in (2, 3):
                        continue
                    if len(items) == 3 and not self.natural_order(text[items[2][0]:items[2][1]].strip().decode()):
                        continue
                    (a0, a1), (b0, b1) = items[:2]
                    first, second = text[a0:a1].strip(), text[b0:b1].strip()
                    one = re.fullmatch(rb"(.+?)\s*(\.|->)\s*begin\(\)", first, re.S)
                    two = re.fullmatch(rb"(.+?)\s*(\.|->)\s*end\(\)", second, re.S)
                    if one and two and one.group(1) == two.group(1) and one.group(2) == two.group(2) \
                            and re.fullmatch(rb"[\w.>\-]+", one.group(1)):
                        calls[(file, start, got[1] + 1)] = f"{one.group(1).decode()}{one.group(2).decode()}sort()"
                        calls.setdefault(("pins", file, start), set()).add(pin)
            done = []
            for where, new in calls.items():
                if where[0] == "pins":
                    done += sorted(new) if len(new) == 2 else []
            for where, new in calls.items():
                if where[0] != "pins" and len(calls.get(("pins", where[0], where[1]), [])) == 2:
                    self.sorts[key].append((where[0], where[1], where[2], new))
            if done:
                self.pins[key] = [x for x in self.pins[key] if x not in done]

    def record_name(self, key: str):
        """The name of the record declared at 'key' (an 'extend' block gives the record it
        extends), or None."""
        if key not in self._records:
            f, _, at = key.rpartition(":")
            head = self.source(f)[int(at):int(at) + 300] if at.isdigit() and f else b""
            got = re.match(rb"(?:pub\s+|priv\s+)?(?:class|struct|union|interface|enum|extend)\s+(?:<[^>{]*>\s*)?([\w:]+)", head)
            self._records[key] = got.group(1).decode().split("::")[-1] if got else None
        return self._records[key]

    def is_released(self, key: str, name: str) -> bool:
        """True when the declaration 'key' (a function, or a field) named 'name' is on the
        release list under its record."""
        if not self.released:
            return False
        own = self.fn_owner.get(key) or self.owners.get(key)
        rec = self.record_name(own) if own else None
        if rec and (rec, name) in self.released:
            self.released_used.add((rec, name))
            return True
        return False

    def vector_of(self, key: str) -> str:
        """The std::vector type declaration 'key' is written with, spaces removed; ''
        when its type is not written or is no vector."""
        n = self.nodes.get(key)
        text = "".join((n.text if n else "").split())
        at = text.find("cxx::std::vector<")
        if at < 0:
            return ""
        depth = 0
        for i in range(at, len(text)):
            if text[i] == "<":
                depth += 1
            elif text[i] == ">":
                depth -= 1
                if depth == 0:
                    return text[at:i + 1]
        return ""

    def same_vector(self, a: str, b: str) -> bool:
        """True when declarations 'a' and 'b' are written with the same vector type, a
        name being the same with or without the path that qualifies it
        ('Statements::IterYield' and 'IterYield')."""
        bare = [re.sub(r"(?:\w+::)+(?=\w)", "", self.vector_of(k)) for k in (a, b)]
        return bool(bare[0]) and bare[0] == bare[1]

    def binding_at(self, file: str, text: bytes, off: int, end: int):
        """The local a per-instance expression initialises, when the local's type is
        written and is a vector or a pointer to one: (its key, the offset of its pin).
        'off' is inside the expression and 'end' where the use of the name ends; the
        statement is 'var x: T = [&]<path>' and nothing follows the use. Such a local
        says what the expression is, which the front end cannot, and every member used
        on it is read by the walk."""
        if text[end:end + 300].split(b"\n", 1)[0].split(b"//", 1)[0].strip():
            return None
        start = text.rfind(b"\n", 0, off) + 1
        head = re.match(rb"[ \t]*var\s+(?:unsafe\s+)?\*?\s*\w+\s*:\s*[^=\n]+?=\s*", text[start:off + 1])
        if head is None:
            return None
        at = start + head.end()
        if not re.fullmatch(rb"(?:unsafe\s+)?&?\s*[\w.()>\-]*", text[at:off]):
            return None
        for pin_at, key, why in self.pin_offs.get(file, []):
            if pin_at == at and why in (UNFOLLOWED_INIT, NO_VECTOR_INIT) and key in self.nodes \
                    and self.nodes[key].kind == "local" \
                    and self.vector_of(key):
                return key, pin_at
        return None

    def tie_asks(self):
        """Narrows the names asked for through a receiver the front end resolves per
        instance ('self.dyn()->fill(&v)' in a generic base). The walk cannot name the
        function such a call reaches, so every function of that name is asked for. What
        the text of the call still says decides most of them:

          - a function of that name the call's argument count does not fit is not its
            callee, nor is one whose parameter is no vector where the call passes one;
          - a vector the call passes (the walk pins it: it knows the argument's type) is
            tied to the parameter of each function left, as a resolved call ties them;
          - a vector a function returns is followed when the call is a statement of its
            own, or the whole operand of a 'return' in a function whose return is a
            declaration of the table.

        A function whose every such call is decided this way goes into tied_fns and is
        no longer held back by its name; one with a call the text does not decide (its
        result initialises a local, an argument of unknown type sits at a vector
        parameter) stays asked for. A field asked for by name is tied (tied_fields) when
        each use of the name is followed by a call or a member no vector has.
        Everything here errs towards asking: an unreadable call decides nothing.

        Two more things decide a use. A local with a written vector type that the use
        initialises ('var v: cxx::std::vector<T> = self.dyn()->f()', or a pointer to a
        field taken the same way) is tied to each declaration of the name with that
        vector type: the local says what the expression is (binding_at). And a
        declaration on the release list (load_released) is one a person has read every
        use of the name against: it is not held."""
        self._texts = {}
        fns = defaultdict(list)
        for file, spans in self.fns.items():
            for s, e, key, kind, name in set(spans):
                if kind != "closure" and name:
                    fns[name].append(self.fn_shape(file, s, e, key, name))
        ret_of = {}   # file -> [(start, end, key)] of every function, for 'return'
        for file, spans in self.fns.items():
            ret_of[file] = sorted(set((s, e, key) for s, e, key, kind, _n in spans if kind != "closure"))
        held = defaultdict(set)       # function key -> it has a call the text does not decide
        fields_held = set()
        bound = set()                 # (file, offset) of the pins a typed binding answers
        fields_named = defaultdict(list)
        for k, n in self.nodes.items():
            if n.kind == "field":
                fields_named[n.name].append(k)
        drop = set()                  # (file, offset) of argument pins a decided call replaces
        followed, unfollowed = set(), set()   # calls whose returned vector is, or is not, tied
        for name, sites in self.asked_sites.items():
            cands = fns.get(name, [])
            for file, off, line, col, why in sorted(set(sites)):
                if PER_INSTANCE not in why:
                    continue
                text = self.source(file)
                if "member of this name" in why:
                    after = self.after_name(text, off, name)
                    if after in ("value", "operand"):
                        # 'operand' too: the next statement may begin with '*' or '-', which
                        # reads as an operator after the name. binding_at asks that nothing
                        # follows the name on its own line.
                        hit = re.compile(rb"(?:\.|->)?\s*" + re.escape(name.encode()) + rb"\b").match(text, off)
                        b = self.binding_at(file, text, off, hit.end()) if hit else None
                        same = [k for k in fields_named.get(name, []) if b and self.same_vector(k, b[0])]
                        if same:
                            # A typed pointer to the field: it names those fields' vector.
                            for k in same:
                                self.edges.append((b[0], k, file, line, "initialised", off, hit.end()))
                            bound.add((file, b[1]))
                            continue
                    if after in ("member", "operand", "value"):
                        fields_held.add(name)
                    if after == "value":
                        # The name alone: a function of that name may be what is read.
                        for c in cands:
                            held[c["key"]].add("value")
                    continue
                call = self.call_at(text, off, name)
                if call is None:
                    fields_held.add(name)
                    for c in cands:
                        held[c["key"]].add("unread")
                    continue
                items, close = call
                passed = {}
                for i, (a, b) in enumerate(items):
                    a += len(text[a:b]) - len(text[a:b].lstrip())
                    b -= len(text[a:b]) - len(text[a:b].rstrip())
                    for at, key, pwhy in self.pin_offs.get(file, []):
                        if a <= at < b and PER_INSTANCE in pwhy:
                            passed[i] = (key, at, a, b)
                fits = [c for c in cands if c["known"] and c["need"] <= len(items) <= c["total"]
                        and all(i in c["vectors"] or c["generic"] for i in passed)]
                if any(c["generic"] and any(i not in c["vectors"] for i in passed) for c in fits) or \
                        [c for c in cands if not c["known"]]:
                    fits_all = False
                else:
                    fits_all = True
                use = self.use_of(text, off, close)
                for c in cands:
                    if not c["vectors"] and c["ret"] not in self.nodes:
                        continue
                    if not c["known"]:
                        held[c["key"]].add("unread")
                        continue
                    if c not in fits:
                        continue
                    ok = True
                    for i, pkey in c["vectors"].items():
                        if i < len(items) and i not in passed and text[items[i][0]:items[i][1]].strip() != b"&null":
                            ok = False
                    target, typed = None, None
                    if c["ret"] in self.nodes:
                        if use == "return":
                            mine = [k for s, e, k in ret_of.get(file, []) if s <= off < e]
                            target = (mine[-1] + "#ret") if mine else None
                            if target not in self.nodes:
                                ok = False
                        elif use != "statement":
                            typed = self.binding_at(file, text, off, close + 1)
                            if typed is None or not self.same_vector(typed[0], c["ret"]):
                                typed, ok = None, False
                    if not ok:
                        held[c["key"]].add("call")
                        continue
                    for i, pkey in c["vectors"].items():
                        if i in passed:
                            key, at, a, b = passed[i]
                            self.edges.append((pkey, key, file, line, f"passed to '{name}'", a, b))
                            self.call_of[(file, a)] = off + 1
                    if target:
                        self.edges.append((target, c["ret"], file, line, "returned", off, close))
                        followed.add((file, off))
                    if typed:
                        self.edges.append((typed[0], c["ret"], file, line, "initialised", off, close))
                        bound.add((file, typed[1]))
                if fits and fits_all:
                    drop |= {(file, at) for _k, at, _a, _b in passed.values()}
                if any(c["key"] in held and c in fits and c["ret"] in self.nodes for c in cands):
                    unfollowed.add((file, off))
        for name, cands in fns.items():
            for c in cands:
                if c["key"] not in held or self.is_released(c["key"], name):
                    self.tied_fns.add(c["key"])
        # A virtual method and its overriders, a requirement and what implements it,
        # have one signature: their vectors at the same place change together. Every
        # function of the name with as many parameters is tied, the related ones among
        # them; a function whose parameter list is not read ties none of its name.
        for name, sites in self.asked_sites.items():
            if not any(VIRTUAL in why for *_x, why in sites):
                continue
            cands = fns.get(name, [])
            known = {c["key"] for c in cands if c["known"]}
            owners = {fk for k, (fk, fname) in self.fn_of.items() if fname == name and k in self.nodes}
            owners |= {k[:-4] for k, n in self.nodes.items() if n.kind == "return" and n.name == name}
            if not owners <= known:
                continue
            groups = defaultdict(list)
            for c in cands:
                groups[c["total"]].append(c)
            for group in groups.values():
                for slot in sorted({i for c in group for i in c["vectors"]}) + ["ret"]:
                    keys = [c["ret"] if slot == "ret" else c["vectors"].get(slot) for c in group]
                    keys = [k for k in keys if k in self.nodes]
                    for x, y in zip(keys, keys[1:]):
                        # Both ways: a call that resolves to either reaches the other.
                        self.edges.append((x, y, key_file(x), self.nodes[x].line, SAME_SIGNATURE, 0, 0))
                        self.edges.append((y, x, key_file(y), self.nodes[y].line, SAME_SIGNATURE, 0, 0))
            self.joined_fns |= known
        self.tied_fields = {name for name in self.asked_sites if name not in fields_held}
        for key in list(self.pins):
            kept = []
            for pin in self.pins[key]:
                kind, file, line, col, why = pin
                gone = PER_INSTANCE in why and any(
                    (file, at) in drop for at, k, w in self.pin_offs.get(file, []) if k == key and w == why
                    and self.line_of(file, at) == line)
                # A local whose written type says what its per-instance initialiser is.
                gone = gone or (why in (UNFOLLOWED_INIT, NO_VECTOR_INIT) and any(
                    (file, at) in bound for at, k, w in self.pin_offs.get(file, []) if k == key and w == why
                    and self.line_of(file, at) == line))
                # The return of a function took the value of a call the walk could not
                # follow: it is followed now, to each function the call can reach.
                gone = gone or (why == UNFOLLOWED_RETURN and any(
                    (file, at) in followed and (file, at) not in unfollowed
                    for at, k, w in self.pin_offs.get(file, []) if k == key and w == why
                    and self.line_of(file, at) == line))
                if not gone:
                    kept.append(pin)
            self.pins[key] = kept

    def line_of(self, file: str, at: int) -> int:
        return self.source(file).count(b"\n", 0, at) + 1

    def fn_shape(self, file: str, s: int, e: int, key: str, name: str) -> dict:
        """What tie_asks needs of the function at [s, e): how many arguments a call of
        it takes ('need' to 'total'), which parameters are declarations of the table
        ('vectors': index -> key), its return's key, and whether it is generic. 'known'
        is False when its parameter list cannot be read."""
        text = self.source(file)
        out = dict(key=key, name=name, known=False, need=0, total=0, vectors={}, ret=key + "#ret", generic=False)
        fn = re.search(rb"\bfn\b", text[s:e])
        if fn is None:
            return out
        head = s + fn.end()
        at = re.search(rb"\b" + re.escape(name.encode()) + rb"\s*\(", text[head:e])
        if at is None:
            return out
        out["generic"] = b"<" in text[head:head + at.start()]
        items = split_list(text, head + at.end() - 1)
        if items is None:
            return out
        items = items[0]
        if items and re.match(rb"\s*(?:const\s+|@\w+\s+)*self\s*$", text[items[0][0]:items[0][1]]):
            items = items[1:]
        params = [k for k, (fk, _n) in self.fn_of.items() if fk == key and k in self.nodes]
        for i, (a, b) in enumerate(items):
            if b"..." in text[a:b]:
                return out
            for k in params:
                if a <= self.nodes[k].off < b:
                    out["vectors"][i] = k
        out["total"] = len(items)
        out["need"] = len([1 for a, b in items if b"=" not in text[a:b]])
        out["known"] = len(out["vectors"]) == len(params)
        return out

    def call_at(self, text: bytes, off: int, name: str):
        """The arguments of the call of 'name' whose expression starts at 'off', as
        ([(start, end)], the offset of its closing parenthesis); None when the text
        does not show them."""
        depth = 0
        for hit in re.finditer(rb"[()]|\b" + re.escape(name.encode()) + rb"\s*(?:<[^()<>\n]*>)?\s*\(", text[off:off + 4000]):
            tok = hit.group(0)
            if tok == b"(":
                depth += 1
            elif tok == b")":
                depth -= 1
                if depth < 0:
                    return None
            elif depth == 0:
                return split_list(text, off + hit.end() - 1)
            else:
                depth += 1
        return None

    def after_name(self, text: bytes, off: int, name: str) -> str:
        """What follows the member 'name' used at 'off': 'call' (it is called: the
        call's own row decides it), 'other' (a member no vector has is read or called on
        it, so it is a field that is no vector), 'member' (a member a vector has, or a
        subscript: a field that may be one), 'operand' (it is compared or computed
        with: data, not a function) or 'value' (the name ends its path)."""
        hit = re.compile(rb"(?:\.|->)?\s*" + re.escape(name.encode()) + rb"\b[ \t]*").match(text, off)
        if hit is None:
            return "value"
        rest = text[hit.end():hit.end() + 80]
        if rest[:1] == b"(" or re.match(rb"<[^()<>\n]*>\s*\(", rest):
            return "call"
        nxt = re.match(rb"\s*(?:\.|->)\s*(\w+)", rest)
        if nxt:
            return "member" if nxt.group(1).decode() in VECTOR_MEMBERS else "other"
        if rest[:1] == b"[":
            return "member"
        return "operand" if re.match(rb"\s*(==|!=|<=|>=|<|>|\+|-|\*|/|%|&&|\|\|)", rest) else "value"

    def use_of(self, text: bytes, off: int, close: int) -> str:
        """How the value of the call at [off, close] is used: 'statement' (it is
        dropped), 'return' (it is the whole operand of a return) or 'value'. A local
        the call initialises is a value even when it is only measured: in a generic
        body C++ resolves its members, and a Kairo vector has no 'size' there."""
        end = text.find(b"\n", close)
        if text[close + 1:end].strip():
            return "value"
        nxt = text[end:end + 200].lstrip()
        if re.match(rb"(\.|->|\?|&&|\|\||==|!=|[-+*/%<>=|&^,)\]])", nxt):
            return "value"
        start = text.rfind(b"\n", 0, off) + 1
        before = text[start:off].strip()
        if before == b"return":
            return "return"
        if before:
            return "value"
        prev = text[:start].rstrip()
        if not prev or prev[-1:] in b"{}" or (prev[-1:].isalnum() or prev[-1:] in b")]\"'_") and \
                not re.search(rb"\b(return|in|as|and|or|not)$", prev):
            return "statement"
        return "value"

    def rel(self, p: str) -> str:
        return p[len(self.tree):] if p.startswith(self.tree) else p

    def rel_key(self, k: str) -> str:
        return self.rel(k)


DATA_POINTER = ("the address of element 0 is taken ('&v[0]'): a std::vector gives its data pointer there even "
                "when it holds nothing, a Kairo vector's subscript traps; write data() and test it")
END_POINTER = ("the address of the element at size() is taken: a std::vector gives its end there, a Kairo "
               "vector's subscript traps; write the end from data() and size()")
PER_INSTANCE = "resolves per instance"
VIRTUAL = "virtual or an interface's requirement"
UNFOLLOWED_RETURN = "takes a value the walk cannot follow (returned)"
UNFOLLOWED_INIT = "takes a value the walk cannot follow (initialised)"
CREATE_ARG = "passed to 'create' through a parameter that does not name the vector"
CREATE_CTOR = "a constructor is also reached through @create"
NESTED_PIN = "the vector is an argument of "
CONTAINER_MEMBER = "a member of a container that holds the vector is called"
NOT_MODELLED = "a use the walk does not model"
NO_VECTOR_INIT = "takes a value that is no vector the walk can see (initialised)"   # '&' of a per-instance path
SAME_SIGNATURE = "one signature with"   # an edge between a virtual method's vector and an overrider's
# What can be called on a std::vector, or read of one: a member that follows a name and is
# none of these says the name is no vector.
VECTOR_MEMBERS = {"push_back", "emplace_back", "pop_back", "size", "empty", "clear", "back", "front", "at", "data",
                  "reserve", "resize", "capacity", "begin", "end", "rbegin", "rend", "cbegin", "cend", "erase",
                  "insert", "emplace", "assign", "swap", "shrink_to_fit", "max_size"}


def split_list(text: bytes, open_at: int):
    """The items of the parenthesised list that opens at text[open_at], as ([(start,
    end)], the offset of its closer); None when the text is not balanced or a '<' makes
    the commas ambiguous (a generic argument list and a comparison read differently)."""
    def scan(angles: bool):
        depth, items, start, i, n = 0, [], open_at + 1, open_at, len(text)
        while i < n:
            c = text[i:i + 1]
            if c == b'"' or c == b"'":
                j = i + 1
                while j < n and text[j:j + 1] != c:
                    j += 2 if text[j:j + 1] == b"\\" else 1
                i = j
            elif text[i:i + 2] == b"//":
                i = text.find(b"\n", i)
                if i < 0:
                    return None
            elif c in b"([{" or (angles and c == b"<"):
                depth += 1
            elif c in b")]}" or (angles and c == b">" and text[i - 1:i] != b"-" and depth > 1):
                depth -= 1
                if depth == 0:
                    if text[start:i].strip():
                        items.append((start, i))
                    return items, i
            elif c == b"," and depth == 1:
                items.append((start, i))
                start = i + 1
            i += 1
        return None
    plain, angled = scan(False), scan(True)
    if plain is None:
        return None
    if angled is None or len(angled[0]) != len(plain[0]) or angled[1] != plain[1]:
        # Trust the angle-aware reading only when the list holds no comparison.
        if angled is not None and not re.search(rb"[^-]>\s*[\w(]|<\s*[\d(]|\s<\s", text[open_at:plain[1]]):
            return angled
        return None
    return plain


def key_file(key: str) -> str:
    return key.rsplit(":", 1)[0]


def squeeze(s: str) -> str:
    return "".join(s.split())


def closer(text: bytes, at: int) -> int:
    """The offset of the '>' that closes the generic argument list whose first argument
    starts at 'at', or -1. A type's own end offset is not used for this: the range of a
    type that ends in '>>' runs on to the next token."""
    depth = 1
    for i in range(at, len(text)):
        c = text[i:i + 1]
        if c == b"<":
            depth += 1
        elif c == b">" and text[i - 1:i] != b"-":
            depth -= 1
            if depth == 0:
                return i
        elif c in b"{};":
            return -1
    return -1


def opener_end(text: bytes, at: int) -> int:
    """The offset after the '<' of the vector spelled at 'at' ('cxx::std::vector<'), or -1
    when the bytes there are not that spelling. An argument's own start offset is not
    used: the range of 'unsafe *T' starts at the star."""
    lt = text.find(b"<", at, at + 40)
    if lt < 0 or squeeze(text[at:lt + 1].decode(errors="replace")) not in ("cxx::std::vector<", "std::vector<"):
        return -1
    return lt + 1


def vector_part(text: str) -> str:
    """The vector in a written type, without what surrounds it and without spaces:
    'unsafe *cxx::std::vector<u32>  // x' gives 'cxx::std::vector<u32>'."""
    b = text.encode()
    at = b.find(b"cxx::std::vector")
    if at < 0:
        return squeeze(text)
    lt = opener_end(b, at)
    gt = closer(b, lt) if lt > 0 else -1
    return squeeze(b[at:gt + 1].decode()) if gt > 0 else squeeze(text)


def shown_type(text: str) -> str:
    """A written type for a report line: up to the end of its vector, and the brackets
    that close what holds the vector."""
    b = text.encode()
    at = b.find(b"cxx::std::vector")
    lt = opener_end(b, at) if at >= 0 else -1
    gt = closer(b, lt) if lt > 0 else -1
    if gt < 0:
        return text.strip()
    end = gt + 1
    while b[end:end + 1] in (b"]", b">", b"?"):
        end += 1
    return b[:end].decode()


def after_call(text: bytes, at: int) -> int:
    """The offset after the empty argument list '()' that starts at or after 'at', or -1."""
    i = at
    for want in (b"(", b")"):
        while text[i:i + 1].isspace():
            i += 1
        if text[i:i + 1] != want:
            return -1
        i += 1
    return i


class Sets:
    """Union-find over node keys."""

    def __init__(self):
        self.p = {}

    def find(self, x):
        self.p.setdefault(x, x)
        while self.p[x] != x:
            self.p[x] = self.p[self.p[x]]
            x = self.p[x]
        return x

    def join(self, a, b):
        ra, rb = self.find(a), self.find(b)
        if ra != rb:
            self.p[max(ra, rb)] = min(ra, rb)


# --- the audit -----------------------------------------------------------------------------

def load_audit(path) -> dict:
    """(file, type spelling without spaces) -> the survey's target for it."""
    out = {}
    if not path:
        return out
    for l in Path(path).read_text().splitlines()[1:]:
        f = l.split("|")
        if len(f) >= 8 and "cxx::std::vector" in f[1]:
            out[(f[0], vector_part(f[1]))] = f[7].strip()
    return out


HARD = ("clang", "llvm", "lld", "atomic", "copyable", "movable", "begin()")


def load_deferred(path) -> dict:
    """file -> [(lines, names, reason)] for each use the earlier pass left as C++ and whose
    stated reason is one a flow class does not answer: an LLVM, clang or lld API, an atomic
    or non-copyable element, iterators. An entry that only says other files call the
    signature is not read: following those calls is what a class does. Each entry is
    '- `<file>:<lines or names>` — <type> — <reason>'."""
    out = defaultdict(list)
    if not path:
        return out
    for l in Path(path).read_text().splitlines():
        m = re.match(r"- `([\w/.]+\.k)[: ]?([^`]*)` — (.*)", l)
        if not m:
            continue
        reason = m.group(3).split(" — ")[-1]
        if not any(h in reason.lower() for h in HARD):
            continue
        where = m.group(2)
        lines = []
        for a, b in re.findall(r"(\d+)(?:-(\d+))?", where):
            lines.append((int(a), int(b) if b else int(a)))
        names = set(w for w in re.findall(r"[A-Za-z_]\w{2,}", where))
        out[m.group(1)].append((lines, names, reason[:120]))
    return out


def deferred_for(node: Node, deferred: dict):
    """The reason of the deferred entry that names 'node': the same file (the list gives
    some by base name), and the node's line (within three of a listed one) or its name."""
    for f, rows in deferred.items():
        if not (node.file == f or node.file.endswith("/" + f)):
            continue
        for lines, names, reason in rows:
            if node.name in names or any(a - 3 <= node.line <= b + 3 for a, b in lines):
                return reason
    return None


# --- deciding ------------------------------------------------------------------------------

ORDER = {"KEEP": 0, "MANUAL": 1, "LLVM": 2, "CONVERT": 3}
CTOR_ARGS = "a vector constructed with arguments"   # the walker's pin on 'cxx::std::vector<T>(n, x)'


def member_edit(m: dict, text: bytes):
    """The edits that give 'm' its Kairo spelling, or the reason there is none. 'text' is
    the file's bytes."""
    name, args = m["name"], m["args"]

    def cast(arg):
        s, e, cls = arg
        if cls == "u":
            return []
        if cls != "i":
            return None
        inner = text[s:e]
        plain = re.fullmatch(rb"[\w.:>\-]+(\(\))?", inner) is not None
        return [(e, e, " as usize")] if plain else [(s, s, "("), (e, e, ") as usize")]

    if text[m["ns"]:m["ne"]].decode() != name:
        return f"the bytes at '{name}' are not the member's name"
    if name in SAME:
        if name == "resize" and len(args) != 2:
            return "resize(n) needs an element with a default value"
        if name != "resize" and len(args) != SAME[name]:
            return f"'{name}' called with {len(args)} arguments"
        if args:
            c = cast(args[0])
            if c is None:
                return f"the size passed to '{name}' is not an integer"
            return c
        return []
    if name in ("insert", "erase"):
        # 'v.insert(v.begin() + i, x)' is insert(i, x) and 'v.erase(v.begin() + i)' is
        # remove(i): the position as an index. Only as a statement (std returns an
        # iterator, remove the element), and only where the iterator is the receiver's own.
        recv = text[m["rs"]:m["re"]].decode()
        # The arguments as the text has them: the walk's range of a parenthesised operand
        # stops before its ')'.
        open_at = m["ne"] + (len(text[m["ne"]:m["ne"] + 8]) - len(text[m["ne"]:m["ne"] + 8].lstrip()))
        items = split_list(text, open_at) if text[open_at:open_at + 1] == b"(" else None
        if items and len(items[0]) == (2 if name == "insert" else 1) and len(items[0]) == len(args) \
                and m["stmt"] and m["simple"]:
            first = items[0][0]
            lead = len(text[first[0]:first[1]]) - len(text[first[0]:first[1]].lstrip())
            tail = len(text[first[0]:first[1]]) - len(text[first[0]:first[1]].rstrip())
            p0, p1 = first[0] + lead, first[1] - tail
            pos = text[p0:p1].decode()
            hit = re.fullmatch(re.escape(recv) + r"\s*(?:\.|->)\s*c?begin\(\)\s*(?:\+\s*(.+))?", pos, re.S)
            if hit:
                index = (hit.group(1) or "").strip()
                inner = re.fullmatch(r"\((.+?)\s+as\s+isize\)", index, re.S)
                if inner:
                    index = inner.group(1).strip()
                if not index:
                    new = "0"
                elif re.fullmatch(r"[\w.:>\-]+(\(\))?", index):
                    new = f"{index} as usize"
                else:
                    new = f"({index}) as usize"
                out = [(p0, p1, new)]
                if name == "erase":
                    out.append((m["ns"], m["ne"], "remove"))
                return out
        return f"std::vector::{name} has no certain Kairo spelling"
    if name not in ARITY:
        return f"std::vector::{name} has no certain Kairo spelling"
    if len(args) != ARITY[name]:
        return f"'{name}' called with {len(args)} arguments"
    if name in RENAME:
        if name == "pop_back" and not m["stmt"]:
            return "the result of pop_back is used"
        return [(m["ns"], m["ne"], RENAME[name])]
    recv = text[m["rs"]:m["re"]].decode()
    if name in ("back", "front"):
        if m["sep"] != "." or not m["simple"]:
            return f"'{name}' on a receiver that is not a plain path"
        index = "0" if name == "front" else f"{recv}.size() - 1"
        return [(m["ss"], m["ce"], f"[{index}]")]
    # at(i)
    c = cast(args[0])
    if c is None:
        return "the index passed to 'at' is not an integer"
    close = [(args[0][1], m["ce"], "]")]
    if m["sep"] == ".":
        return [(m["ss"], args[0][0], "[")] + c + close
    if not m["simple"]:
        return "'at' through a pointer that is not a plain path"
    return [(m["rs"], args[0][0], f"(*{recv})[")] + c + close


class Decider:
    def __init__(self, a, model: Model, tree: Path, walked=WALKED, slices=None, arrays=None, smalls=None,
                 ranges=None, audit=True):
        """'slices' names the parameters that become slices ({key: "const" | "mut"}): an
        argument does not tie its declaration to such a parameter, so each is a class of
        its own (with the binders of the loops over it). 'arrays' names the declarations
        that become fixed arrays (each {key: {"n": count}}). 'smalls' names the locals
        that become llvm::SmallVector<T, N>: their classes are written as the LLVM classes
        are (the members stay), whatever C++ algorithm takes their iterators. 'ranges'
        gives the inline size of an LLVM class by one of its declarations ({key: N}).
        'audit': read the survey files and let them change verdicts."""
        self.a, self.m, self.tree, self.walked = a, model, tree, walked
        self.slices, self.arrays = dict(slices or {}), dict(arrays or {})
        self.smalls = dict(smalls or {})
        self.ranges = dict(ranges or {})
        self.audit = load_audit(a.audit if audit else None)
        self.deferred = load_deferred(a.deferred if audit else None)
        self.roots = [r.rstrip("/") + "/" if not r.endswith(".k") else r for r in (a.roots or [])]
        self.texts = {}
        self.sets = Sets()
        for k in model.nodes:
            self.sets.find(k)
        for x, y, _f, _l, why, *_ in model.edges:
            if x in self.slices and why.startswith("passed to"):
                continue
            self.sets.join(x, y)
        for k in list(model.pins) + list(model.sites) + list(model.members):
            self.sets.find(k)
        groups = defaultdict(list)
        for k in self.sets.p:
            groups[self.sets.find(k)].append(k)
        self.classes = [sorted(v) for _, v in sorted(groups.items())]
        self.ids = {}
        for i, c in enumerate(self.classes):
            for k in c:
                self.ids[k] = i
        self.verdict, self.why, self.edits, self.disagree = {}, {}, {}, defaultdict(list)
        self._names = None   # declaration -> the pointers and binders that name its vector (sole_name)
        self.reasons = {}   # class -> every reason found for it, by kind, whatever its verdict
        self.decide()

    def text(self, file: str) -> bytes:
        if file not in self.texts:
            p = Path(file) if os.path.isabs(file) else self.tree / file
            self.texts[file] = p.read_bytes() if p.is_file() else b""
        return self.texts[file]

    def line_col(self, file: str, at: int) -> tuple:
        """The line and column of byte offset 'at' in 'file'."""
        text = self.text(file)
        return text.count(b"\n", 0, at) + 1, at - text.rfind(b"\n", 0, at)

    def place_of(self, key: str) -> str:
        """'file:line:col' of a declaration the walk gave no row for, from its key."""
        file, at = key_file(key), key.rsplit(":", 1)[1].replace("#ret", "")
        if not at.isdigit() or not self.text(file):
            return file
        line, col = self.line_col(file, int(at))
        return f"{file}:{line}:{col}"

    def walked_file(self, file: str) -> bool:
        if os.path.isabs(file):
            return False
        return self.walked is None or any(file.startswith(d + "/") for d in self.walked)

    def in_scope(self, file: str) -> bool:
        if not self.walked_file(file):
            return False
        return not self.roots or any(file.startswith(r) or file == r for r in self.roots)

    def out_of_scope_why(self, file: str) -> str:
        if not self.walked_file(file):
            return f"declared or used outside the toolchain source ({file})"
        return f"declared or used outside the roots ({file})"

    def class_edits(self, c: list, target: str):
        """The edits that convert class 'c' to 'target', as {file: [(start, end, text)]},
        and the reasons (where, text) it cannot be converted."""
        m, edits, bad = self.m, defaultdict(list), []

        def check(file, s, e, want, where):
            got = squeeze(self.text(file)[s:e].decode(errors="replace"))
            if got not in want:
                bad.append((where, f"the bytes at offset {s} are '{got}', not '{want[0]}'"))
                return False
            return True

        small_n = next((self.smalls[k]["n"] for k in c if k in self.smalls),
                       next((self.ranges[k] for k in c if k in self.ranges), SMALL_N))
        for k in c:
            n = m.nodes.get(k)
            where = n.where() if n else key_file(k)
            for form, file, s, _b, _e, _end, name_end in m.sites.get(k, []):
                if not self.in_scope(file):
                    bad.append((where, self.out_of_scope_why(file)))
                    continue
                text = self.text(file)
                b = opener_end(text, s)
                gt = closer(text, b) if b > 0 else -1
                if gt < 0:
                    bad.append((where, f"the bytes at offset {s} do not spell a vector type"))
                    continue
                if form == "type":
                    if target == "CONVERT" and k in self.slices and s == self.outer_site(k):
                        # const xs: cxx::std::vector<T>  ->  xs: [const T;]
                        const = "const " if self.slices[k] == "const" else ""
                        edits[file] += [(s, b, "[" + const), (gt, gt + 1, ";]")]
                        mode = self.mode_word(n)
                        if mode is None:
                            bad.append((where, "a slice parameter whose mode is not written 'const <name>'"))
                        else:
                            edits[file].append((mode[0], mode[1], ""))
                    elif target == "CONVERT" and k in self.arrays and s == self.outer_site(k):
                        edits[file] += [(s, b, "["), (gt, gt + 1, f"; {self.arrays[k]['n']}]")]
                    elif target == "CONVERT":
                        edits[file] += [(s, b, "["), (gt, gt + 1, "]")]
                    elif k in self.views:
                        edits[file] += [(s, b, "llvm::ArrayRef<")]
                    else:
                        edits[file] += [(s, b, "llvm::SmallVector<"), (gt, gt + 1, f", {small_n}>")]
                    continue
                end = after_call(text, gt + 1)
                if end < 0:
                    bad.append((where, f"the vector constructed at offset {s} is not followed by '()'"))
                    continue
                if target == "LLVM":
                    edits[file] += [(s, b, "llvm::SmallVector<"), (gt, gt + 1, f", {small_n}>")]
                elif name_end:
                    # var v = cxx::std::vector<T>()  ->  var v: [T]
                    if check(file, name_end, s, ("=",), where):
                        edits[file] += [(name_end, b, ": ["), (gt, end, "]")]
                else:
                    edits[file] += [(s, b, "Vector<")]
            if target != "CONVERT":
                self.small_edits(k, small_n, edits, bad)
                continue
            if k in self.arrays:
                self.array_edits(k, n, edits, bad)
            # A member inside a call another rule rewrites whole goes with it: the 'begin()'
            # of an insert's position, the iterators of a plain sort.
            whole = [(f, cs, ce) for f, cs, ce, _new in (m.sorts.get(k, []) if target == "CONVERT" else [])]
            results = []
            for mem in m.members.get(k, []):
                if not self.in_scope(mem["file"]):
                    bad.append((f"{mem['file']}:{mem['line']}:{mem['col']}", self.out_of_scope_why(mem["file"])))
                    continue
                if k in self.arrays and mem["name"] == "resize":
                    continue   # array_edits wrote it
                r = member_edit(mem, self.text(mem["file"]))
                if not isinstance(r, str) and mem["name"] in ("insert", "erase") and r:
                    whole.append((mem["file"], r[0][0], r[0][1]))
                results.append((mem, r))
            for mem, r in results:
                if any(f == mem["file"] and cs <= mem["ns"] and mem["ne"] <= ce for f, cs, ce in whole):
                    continue
                if isinstance(r, str):
                    bad.append((f"{mem['file']}:{mem['line']}:{mem['col']}", r))
                else:
                    edits[mem["file"]] += r
            for file, line, s, e, plain, cls in m.casts.get(k, []):
                if cls != "i":
                    bad.append((f"{file}:{line}:1", "a subscript whose index is not an integer"))
                elif not self.in_scope(file):
                    bad.append((f"{file}:{line}:1", self.out_of_scope_why(file)))
                elif plain:
                    edits[file] += [(e, e, " as usize")]
                else:
                    edits[file] += [(s, s, "("), (e, e, ") as usize")]
            for file, line, at, const in m.binders.get(k, []):
                if not const:
                    continue
                if not self.in_scope(file):
                    bad.append((f"{file}:{line}:1", self.out_of_scope_why(file)))
                elif self.text(file)[at:at + 1] != b"*":
                    bad.append((f"{file}:{line}:1", "a pointer binder over a const vector that does not start with '*'"))
                else:
                    edits[file] += [(at, at, "const ")]
            for file, line, s, e, paren in m.copies.get(k, []):
                if not self.in_scope(file):
                    bad.append((f"{file}:{line}:1", self.out_of_scope_why(file)))
                elif (file, s) in m.last_copies and self.sole_name(k):
                    pass   # the local's last read: the bare name moves it, which is what the copy was for
                elif paren:
                    edits[file] += [(s, s, "("), (e, e, ").copy()")]
                else:
                    edits[file] += [(e, e, ".copy()")]
            for file, s, e in (m.create_copies.get(k, []) if target == "CONVERT" else []):
                if not self.in_scope(file):
                    bad.append((where, self.out_of_scope_why(file)))
                elif re.fullmatch(rb"[\w.:>\-]+", self.text(file)[s:e]):
                    edits[file].append((e, e, ".copy()"))
                else:
                    edits[file] += [(s, s, "("), (e, e, ").copy()")]
            for file, s, e, new in (m.sorts.get(k, []) if target == "CONVERT" else []):
                if not self.in_scope(file):
                    bad.append((where, self.out_of_scope_why(file)))
                else:
                    edits[file].append((s, e, new))
            for mv in m.moves.get(k, []):
                # cxx::std::move(v)  ->  v: a transfer of a Kairo vector moves it.
                file, where = mv["file"], f"{mv['file']}:{mv['line']}:{mv['col']}"
                if not self.in_scope(file):
                    bad.append((where, self.out_of_scope_why(file)))
                elif squeeze(self.text(file)[mv["cs"]:mv["as_"]].decode(errors="replace")) == "std::move(":
                    pass   # Kairo's own move: it moves a Kairo vector as it is written
                elif check(file, mv["cs"], mv["as_"], ("cxx::std::move(",), where) and \
                        check(file, mv["ae"], mv["ce"], (")", ",)"), where):
                    edits[file] += [(mv["cs"], mv["as_"], ""), (mv["ae"], mv["ce"], "")]
        if target == "LLVM":
            # An argument bound to a parameter that becomes an llvm::ArrayRef<T> is
            # wrapped in one: a SmallVector does not convert at a Kairo call.
            for x, y, file, line, why, s, e in m.edges:
                if x not in self.views or x not in c or not why.startswith("passed to"):
                    continue
                elem = self.view_elem(x)
                if elem is None or not self.in_scope(file):
                    bad.append((f"{file}:{line}:1", "an argument of a parameter that becomes an llvm::ArrayRef cannot be wrapped"))
                    continue
                edits[file] += [(s, s, f"llvm::ArrayRef<{elem}>("), (e, e, ")")]
            for file in list(edits):
                end, headers = m.files.get(file, (0, ""))
                for ty, header in (("llvm::SmallVector<", "llvm/ADT/SmallVector.h"), ("llvm::ArrayRef<", "llvm/ADT/ArrayRef.h")):
                    if header in headers or not any(ty in t for _s, _e, t in edits[file]):
                        continue
                    if not end:
                        bad.append((file, f"the file has no ffi import to add {header} after"))
                        continue
                    edits[file].append((end, end, f'\nffi "c++" import "{header}"'))
        return edits, bad

    def array_edits(self, k: str, n: Node, edits: dict, bad: list):
        """The edits that are a fixed array's own: its construction with a count
        ('var v = cxx::std::vector<T>(N, x)' becomes 'var v: [T; N]' and 'v[0..].fill(x)'),
        or the one resize that sizes it. The fill goes through the array's slice: called
        on the array itself it does not compile for every element type."""
        m, count = self.m, self.arrays[k]["n"]

        def indent(text: bytes, at: int) -> str:
            start = text.rfind(b"\n", 0, at) + 1
            return text[start:at][:len(text[start:at]) - len(text[start:at].lstrip())].decode()

        for built in m.ctor_args.get(k, []):
            file, where = built["file"], f"{built['file']}:{built['line']}:{built['col']}"
            text = self.text(file)
            b = opener_end(text, built["cs"])
            gt = closer(text, b) if b > 0 else -1
            if not self.in_scope(file) or gt < 0 or b"cxx::std::vector" in text[b:gt]:
                bad.append((where, "a construction with a count that the tool cannot respell as an array"))
                continue
            fill = ""
            if len(built["args"]) == 2:
                fs, fe, _cls = built["args"][1]
                fill = f"\n{indent(text, built['cs'])}{n.name}[0..].fill({text[fs:fe].decode()})"
            if built["name_end"]:
                if squeeze(text[built["name_end"]:built["cs"]].decode()) != "=":
                    bad.append((where, "the construction is not the whole initialiser of its variable"))
                    continue
                elem = text[b:gt].decode().strip()
                edits[file].append((built["name_end"], built["ce"], f": [{elem}; {count}]{fill}"))
            else:
                eq = text.rfind(b"=", 0, built["cs"])
                if eq < 0 or text[eq + 1:built["cs"]].strip():
                    bad.append((where, "the construction is not the whole initialiser of its variable"))
                    continue
                while text[eq - 1:eq] == b" ":
                    eq -= 1
                edits[file].append((eq, built["ce"], fill))
        for mem in m.members.get(k, []):
            if mem["name"] != "resize":
                continue
            file, where = mem["file"], f"{mem['file']}:{mem['line']}:{mem['col']}"
            text = self.text(file)
            start, end = text.rfind(b"\n", 0, mem["rs"]) + 1, text.find(b"\n", mem["ce"])
            if not self.in_scope(file) or not mem["stmt"] or mem["sep"] != "." or text[start:mem["rs"]].strip() \
                    or text[mem["ce"]:end].strip():
                bad.append((where, "the resize that sizes the array is not a statement on a line of its own"))
            elif len(mem["args"]) == 2:
                fs, fe, _cls = mem["args"][1]
                edits[file].append((mem["ss"], mem["ce"], f"[0..].fill({text[fs:fe].decode()})"))
            else:
                edits[file].append((start, end + 1, ""))

    def small_edits(self, k: str, count: int, edits: dict, bad: list):
        """What a declaration of a class that becomes an llvm::SmallVector needs besides
        its spellings: 'v.at(i)' as a subscript, a member a SmallVector lacks as a reason
        to stop, a construction with arguments respelled, and an argument of a slice
        parameter given as a slice of the buffer."""
        m = self.m
        for mem in m.members.get(k, []):
            file, name, where = mem["file"], mem["name"], f"{mem['file']}:{mem['line']}:{mem['col']}"
            if name in SMALL_VECTOR_HAS:
                continue
            text = self.text(file)
            if name != "at":
                bad.append((where, f"llvm::SmallVector has no '{name}'"))
            elif not self.in_scope(file):
                bad.append((where, self.out_of_scope_why(file)))
            elif len(mem["args"]) != 1 or text[mem["ns"]:mem["ne"]] != b"at":
                bad.append((where, "an 'at' the tool cannot respell as a subscript"))
            elif mem["sep"] == ".":
                edits[file] += [(mem["ss"], mem["args"][0][0], "["), (mem["args"][0][1], mem["ce"], "]")]
            elif mem["simple"]:
                recv = text[mem["rs"]:mem["re"]].decode()
                edits[file] += [(mem["rs"], mem["args"][0][0], f"(*{recv})["), (mem["args"][0][1], mem["ce"], "]")]
            else:
                bad.append((where, "'at' through a pointer that is not a plain path"))
        for built in m.ctor_args.get(k, []):
            # cxx::std::vector<T>(n, x)  ->  llvm::SmallVector<T, N>(n, x)
            file, where = built["file"], f"{built['file']}:{built['line']}:{built['col']}"
            text = self.text(file)
            b = opener_end(text, built["cs"])
            gt = closer(text, b) if b > 0 else -1
            if not self.in_scope(file) or gt < 0 or b"cxx::std::vector" in text[b:gt]:
                bad.append((where, "a construction with arguments that the tool cannot respell"))
            else:
                edits[file] += [(built["cs"], b, "llvm::SmallVector<"), (gt, gt + 1, f", {count}>")]
        self.slice_args(k, edits, bad, "")

    def slice_args(self, k: str, edits: dict, bad: list, widen: str):
        """Where the buffer 'k' (an llvm::SmallVector) is the argument of a
        parameter that becomes a slice: the argument is a slice of its storage, which a
        C++ buffer does not turn into by itself. 'widen' is appended to its size."""
        m = self.m
        for x, y, file, line, why, s, e in m.edges:
            if y != k or x not in self.slices or not why.startswith("passed to"):
                continue
            arg = self.text(file)[s:e].decode(errors="replace")
            elem = self.view_elem(k) or self.view_elem(x)
            if not self.in_scope(file) or elem is None or re.fullmatch(r"\w+", arg) is None:
                bad.append((f"{file}:{line}:1", "an argument of a slice parameter that is not the buffer's plain name"))
                continue
            const = "const " if self.slices[x] == "const" else ""
            edits[file].append((s, e, f"Slice<{const}{elem}>({arg}.data(), {arg}.size(){widen})"))

    def sole_name(self, k: str) -> bool:
        """True when nothing but its own name reaches the vector of the local 'k' once a
        call has returned: no closure reads it, and its address is kept in no local,
        field or global, directly or through the pointer parameters it is handed to. A
        read through such a second name after the local was moved would find it empty,
        where the copy left it whole, and the compiler does not follow a second name."""
        m = self.m
        if k in m.captured:
            return False
        if self._names is None:
            self._names = defaultdict(list)
            for x, y, *_ in m.edges:
                n = m.nodes.get(x)
                if n is None or x in m.refers or "ptr" in n.flags:
                    self._names[y].append(x)
        seen, work = {k}, [k]
        while work:
            for x in self._names.get(work.pop(), []):
                n = m.nodes.get(x)
                if n is None or n.kind != "param":
                    return False
                if x not in seen:
                    seen.add(x)
                    work.append(x)
        return True

    def data_pointers(self, c: list) -> list:
        """The places that take the address of element 0 of a vector of class 'c', or of
        the element at its size: '&v[0]' is a std::vector's data pointer and
        '&v[v.size()]' its end, which both exist when the vector holds nothing. A Kairo
        vector's subscript traps there. Only an index that is the literal 0 or a size()
        by itself is read this way; any other index is taken to be in range."""
        m, out = self.m, []
        for k in c:
            for file, line, col, s, e in m.element_addrs.get(k, []):
                index = self.text(file)[s:e].strip()
                if re.fullmatch(rb"0(?:[ui](?:8|16|32|64|size))?", index):
                    out.append((f"{file}:{line}:{col}", DATA_POINTER))
                elif re.fullmatch(rb"\(*[\w.:>\-*()]*?(\.|->)\s*size\s*\(\s*\)\)*(\s+as\s+usize)?", index):
                    # The size itself: 'v.size() - 1' is the last element, which is there
                    # unless the vector is empty on either type.
                    out.append((f"{file}:{line}:{col}", END_POINTER))
        return out

    def outer_site(self, key: str):
        """The offset of the spelling of node 'key' that no other of its spellings holds:
        the vector itself, not one it has as an element."""
        sites = [(s, end) for form, _f, s, _b, _e, end, _n in self.m.sites.get(key, []) if form == "type"]
        outer = [s for s, _end in sites if not any(s2 < s < e2 for s2, e2 in sites)]
        return outer[0] if len(outer) == 1 else None

    def mode_word(self, n: Node):
        """The byte range of 'const ' before the name of parameter 'n', or None."""
        text = self.text(n.file)
        at = n.off
        return (at - 6, at) if text[at - 6:at] == b"const " and not text[at - 7:at - 6].isalnum() else None

    def untied(self, key: str, n: Node) -> list:
        """The reasons the walk cannot tie node 'n' to all of its uses: its function is
        called in a way that names no declaration (an operator, a function used as a
        value), or a function or a member of its name is reached through a receiver the
        front end resolves only per instance, or is virtual."""
        m, out = self.m, []
        fn_key, fn_name = None, None
        if n.kind == "return":
            fn_key, fn_name = key[:-len("#ret")], n.name
        elif key in m.fn_of:
            fn_key, fn_name = m.fn_of[key]
        if fn_key in m.asked_fns and not (fn_key in m.created and CREATE_CTOR in m.asked_fns[fn_key][1]):
            out.append(m.asked_fns[fn_key])

        def asked(name, tied, joined):
            # A name asked for through a per-instance receiver holds its declarations
            # back unless tie_asks decided every such use, and a virtual one unless it
            # tied the overriders; any other ask always does.
            return [(f"{f}:{line}:{col}", why) for f, _o, line, col, why in sorted(set(m.asked_sites.get(name, [])))
                    if not (tied and PER_INSTANCE in why) and not (joined and VIRTUAL in why)][:1]

        if fn_name in m.asked_names:
            out += asked(fn_name, fn_key in m.tied_fns, fn_key in m.joined_fns)
        if n.kind in ("field", "global") and n.name in m.asked_names:
            out += asked(n.name, n.name in m.tied_fields or m.is_released(key, n.name), False)
        return out

    def view_elem(self, key: str):
        """The element type, as written, of the parameter 'key'."""
        sites = [(form != "type", file, s) for form, file, s, *_ in self.m.sites.get(key, [])]
        sites += [(True, built["file"], built["cs"]) for built in self.m.ctor_args.get(key, [])]
        for _ctor, file, s in sorted(sites):
            b = opener_end(self.text(file), s)
            gt = closer(self.text(file), b) if b > 0 else -1
            if gt > 0:
                return self.text(file)[b:gt].decode().strip()
        return None

    def find_views(self):
        """The parameters that become llvm::ArrayRef<T> when their class goes to LLVM: a
        'const' parameter, the vector by value, that is itself handed to an LLVM range and
        only read (no member that changes it, and nothing flows into it but arguments)."""
        m, out = self.m, set()
        reads = {"size", "empty", "back", "front", "data", "begin", "end"}
        written = {x for x, _y, _f, _l, why, *_ in m.edges if not why.startswith("passed to")}
        sources = {y for _x, y, *_ in m.edges}
        for k, n in m.nodes.items():
            if n.kind != "param" or n.mode != "const" or "ptr" in n.flags or k in written or k in sources:
                continue
            if not any(kind == "llvm" for kind, *_ in m.pins.get(k, [])):
                continue
            if all(mem["name"] in reads for mem in m.members.get(k, [])) and len(m.sites.get(k, [])) == 1:
                out.add(k)
        return out

    def move_is_read(self, mv: dict) -> str:
        """'' when the release list covers this move (load_released), else what to say
        after the reason: nothing, or how the list and the file disagree."""
        m = self.m
        if not m.read_moves:
            return None
        if not hasattr(self, "_moves_in"):
            seen, self._moves_in = set(), defaultdict(int)
            for rows in m.moves.values():
                for r in rows:
                    if r["why"] and (r["file"], r["cs"]) not in seen:
                        seen.add((r["file"], r["cs"]))
                        self._moves_in[(r["file"], self.text(r["file"])[r["as_"]:r["ae"]].strip().decode())] += 1
        key = (mv["file"], self.text(mv["file"])[mv["as_"]:mv["ae"]].strip().decode())
        want = m.read_moves.get(key)
        if want is None:
            return None
        m.read_moves_used.add(key)
        if want != self._moves_in[key]:
            return f"; the release list read {want} such move(s) in this file and the walk finds {self._moves_in[key]}"
        return ""

    def decide(self):
        m = self.m
        self.views = self.find_views()
        for i, c in enumerate(self.classes):
            keep, manual, llvm = [], [], []
            small = any(k in self.smalls for k in c)
            for k in c:
                n = m.nodes.get(k)
                if n is None:
                    f = key_file(k)
                    if self.in_scope(f):
                        manual.append((self.place_of(k), "a declaration other files use, which the walk of its own file gave no row for"))
                    else:
                        keep.append((f, self.out_of_scope_why(f)))
                    continue
                if "unres" in n.flags:
                    manual.append((n.where(), "its type is not resolved when its file is walked (nothing there completes "
                                   "the vector), so neither its element nor its uses can be read"))
                for mv in m.moves.get(k, []):
                    if mv["why"]:
                        read = self.move_is_read(mv)
                        if read == "":
                            continue
                        at = f" (line {self.line_col(mv['file'], mv['used'])[0]})" if mv["used"] else ""
                        at += read or ""
                        manual.append((f"{mv['file']}:{mv['line']}:{mv['col']}", f"a move: {mv['why']}{at}"
                                       if self.text(mv["file"])[mv["cs"]:mv["cs"] + 5] == b"std::" else
                                       f"cxx::std::move: {mv['why']}{at}"))
                if not self.in_scope(n.file):
                    keep.append((n.where(), self.out_of_scope_why(n.file)))
                if "fixed" in n.flags:
                    keep.append((n.where(), "its element cannot be moved (an atomic, or a record whose transfers are deleted)"))
                if "view" in n.flags:
                    llvm.append((n.where(), "its element is an LLVM view"))
                manual += self.untied(k, n)
                for kind, file, line, col, why in m.pins.get(k, []):
                    if (k in self.arrays or small) and why == CTOR_ARGS:
                        continue   # array_edits, or small_edits, writes the construction
                    if small and kind == "keep" and STORAGE in why:
                        continue   # an llvm::SmallVector has the same iterators and storage
                    {"keep": keep, "manual": manual, "llvm": llvm}[kind].append((f"{file}:{line}:{col}", why))
            manual += self.held_borrows(c)
            if not (llvm or small):
                # An llvm::SmallVector's subscript does not check: it keeps what a
                # std::vector gave there.
                manual += self.data_pointers(c)
            self.reasons[i] = dict(keep=list(keep), manual=list(manual), llvm=list(llvm))
            if keep:
                v, why = "KEEP", keep
            elif manual:
                v, why = "MANUAL", manual
            else:
                v = "LLVM" if llvm or small else "CONVERT"
                edits, bad = self.class_edits(c, v)
                if bad:
                    out = [w for w in bad if "outside the" in w[1]]
                    v, why = ("KEEP", out) if out else ("MANUAL", bad)
                else:
                    why, self.edits[i] = llvm, edits
            self.verdict[i], self.why[i] = v, why
        self.owner_copies()
        self.compare()

    def held_borrows(self, c: list) -> list:
        """The locals that borrow an element of a vector of class 'c' while that vector can
        grow: between the borrow and the end of the local's block, a member that grows or
        empties it is called, it is assigned, or it is handed to a function that may change
        it. A node that names another's vector (a pointer, an @inout parameter, a 'var *v'
        local) counts as every vector of the class, except the borrowing local itself. A
        growth inside a function the block calls is not followed: it leaves the local
        dangling on either vector type."""
        m, out = self.m, []
        if not any(k in m.borrows for k in c):
            return out

        def names_another(k):
            n = m.nodes.get(k)
            return k in m.refers or n is None or "ptr" in n.flags or n.mode == "inout"

        inside, events = set(c), []  # (the node changed, file, offset, line)
        for k in c:
            events += [(k, mem["file"], mem["ns"], mem["line"]) for mem in m.members.get(k, [])
                       if mem["name"] in GROWS]
        for x, y, file, line, why, s, _e in m.edges:
            if x not in inside:
                continue
            if why == "assigned":
                events.append((x, file, s, line))
            elif why.startswith("passed to") and names_another(x):
                events.append((y, file, s, line))
        for k in c:
            for file, at, line, col, end, own in m.borrows.get(k, []):
                # What grows through the borrowing local is the element it points at.
                hit = sorted(l for who, f, o, l in events
                             if f == file and at < o < end and who != own and (who == k or names_another(who)))
                if hit:
                    out.append((f"{file}:{line}:{col}", f"the address of an element is held while the vector "
                                f"can grow (line {hit[0]})"))
        return out

    def owner_copies(self):
        """A record that gains a [T] field stops being copyable, and so does every record
        that holds it by value. A class whose conversion would do that to a record some
        code copies stays as it is. Repeated until nothing changes: a class that drops out
        frees the records only it would have changed."""
        m = self.m
        while True:
            moved = {}
            for i, c in enumerate(self.classes):
                if self.verdict[i] != "CONVERT":
                    continue
                work = [m.owners[k] for k in c if k in m.owners]
                while work:
                    r = work.pop()
                    if r in moved:
                        continue
                    moved[r] = i
                    work += list(m.holds.get(r, ()))
            hit = False
            for r, i in sorted(moved.items()):
                if self.verdict[i] != "CONVERT" or r not in m.record_copies:
                    continue
                self.verdict[i] = "MANUAL"
                self.why[i] = [(f"{f}:{l}:1", f"a record that would stop being copyable ({key_file(r)}) is copied here")
                               for f, l in sorted(set(m.record_copies[r]))[:5]]
                self.edits.pop(i, None)
                hit = True
            if not hit:
                return

    def spelled(self, key: str, n: Node):
        """The vector type of 'n' as a survey row names it: its written type, or the
        construction that initialises it. None when 'n' spells neither."""
        if n.written:
            return vector_part(n.text)
        for form, file, s, *_ in self.m.sites.get(key, []):
            text = self.text(file)
            b = opener_end(text, s)
            gt = closer(text, b) if b > 0 else -1
            if form == "ctor" and gt > 0:
                return squeeze(text[s:gt + 1].decode())
        return None

    def compare(self):
        """The audit's and the deferred list's verdicts next to the tool's."""
        m = self.m
        for i, c in enumerate(self.classes):
            said = {}
            for k in c:
                n = m.nodes.get(k)
                if n is None:
                    continue
                t = self.audit.get((n.file, self.spelled(k, n)))
                if t:
                    said.setdefault(t, n)
                d = deferred_for(n, self.deferred)
                if d:
                    said.setdefault("deferred: " + d, n)
            v = self.verdict[i]
            for t, n in sorted(said.items()):
                # A deferred use left as C++ because LLVM takes it agrees with an LLVM
                # vector; it disagrees with a Kairo one.
                keep = t.startswith("keep") or (t.startswith("deferred") and v == "CONVERT")
                small = "SmallVector" in t
                kairo = t.startswith("kairo-vector")
                # A container this tool does not write: a set, a map, a string, a fixed array.
                other = not (keep or small or kairo or t.startswith(("unsure", "deferred")))
                if keep and v in ("CONVERT", "LLVM"):
                    self.disagree[i].append((n.where(), f"tool={v} audit says: {t}; kept"))
                    self.verdict[i], self.why[i] = "KEEP", [(n.where(), f"the audit says: {t}")]
                    self.edits.pop(i, None)
                elif small and v == "CONVERT":
                    edits, bad = self.class_edits(c, "LLVM")
                    self.disagree[i].append((n.where(), f"tool=CONVERT audit says: {t}; " + ("left as it is" if bad else "taken")))
                    if bad:
                        self.verdict[i], self.why[i] = "MANUAL", bad
                        self.edits.pop(i, None)
                    else:
                        self.verdict[i], self.why[i], self.edits[i] = "LLVM", [(n.where(), f"the audit says: {t}")], edits
                elif other and v in ("CONVERT", "LLVM"):
                    self.disagree[i].append((n.where(), f"tool={v} audit says: {t}; left as it is"))
                    self.verdict[i] = "MANUAL"
                    self.why[i] = [(n.where(), f"the audit wants {t}, which this tool does not write")]
                    self.edits.pop(i, None)
                elif (kairo and v != "CONVERT") or (small and v in ("KEEP", "MANUAL")) or other:
                    self.disagree[i].append((n.where(), f"tool={v} audit says: {t}"))
                v = self.verdict[i]


# --- report and apply ----------------------------------------------------------------------

def place_key(where: str):
    """'file:line:col' as a sort key: by file, then by number."""
    f = where.split(":")
    return (f[0], [int(x) for x in f[1:] if x.isdigit()])


def top(file: str) -> str:
    p = file.split("/")
    if p[0] == "Compiler" and len(p) > 2:
        return "/".join(p[:3] if p[1] == "Sema" and len(p) > 3 else p[:2])
    return "/".join(p[:2]) if len(p) > 2 else p[0]


def report(d: Decider) -> str:
    m, out = d.m, []
    counts = defaultdict(lambda: defaultdict(int))
    shown = lambda f: d.in_scope(f)
    for i, c in enumerate(d.classes):
        v, cid = d.verdict[i], f"c{i:04d}"
        decls = [m.nodes[k] for k in c if k in m.nodes and shown(m.nodes[k].file)]
        if not decls:
            continue
        nedits = sum(len(e) for e in d.edits.get(i, {}).values())
        for n in sorted(decls, key=lambda n: (n.file, n.line, n.col)):
            ty = shown_type(n.text) if n.text else "(inferred)"
            out.append(f"{v} {n.where()} {cid} {n.kind} '{n.name}': {ty}")
            counts[top(n.file)][v] += 1
            counts["TOTAL"][v] += 1
        for k in c:
            # A declaration known only through its uses in other files.
            if k not in m.nodes and shown(key_file(k)):
                out.append(f"{v} {d.place_of(k)} {cid} declaration (no row of its own)")
                counts[top(key_file(k))][v] += 1
                counts["TOTAL"][v] += 1
        for where, why in sorted(set(d.why[i]), key=lambda w: (place_key(w[0]), w[1])):
            out.append(f"{v} {where} {cid} because {why}")
        for where, why in d.disagree.get(i, []):
            out.append(f"DISAGREE {where} {cid} {why}")
            counts[top(where.split(":")[0])]["DISAGREE"] += 1
            counts["TOTAL"]["DISAGREE"] += 1
        if nedits:
            for f, e in sorted(d.edits[i].items()):
                counts[top(f)]["edits"] += len(e)
                counts["TOTAL"]["edits"] += len(e)
    for file, line, col, what in sorted(set(m.unclaimed)):
        if shown(file):
            out.append(f"MANUAL {file}:{line}:{col} - a vector {what} no declaration accounts for")
            counts[top(file)]["unowned"] += 1
            counts["TOTAL"]["unowned"] += 1
    for file, line, col in unseen(d):
        out.append(f"MANUAL {file}:{line}:{col} - 'cxx::std::vector' is written here and the walk reports nothing for it")
        counts[top(file)]["unowned"] += 1
        counts["TOTAL"]["unowned"] += 1
    for file, line, col, name in sorted(set(m.forwarders)):
        if shown(file):
            out.append(f"FORWARDER {file}:{line}:{col} - '{name}' is a std name on a Kairo vector (a deprecated forwarder)")
    for f in sorted(set(m.unchecked)):
        out.append(f"UNCHECKED {f}")
    for g in sorted(set(m.diags)):
        out.append(f"DIAG {g}")
    cols = ["CONVERT", "LLVM", "KEEP", "MANUAL", "DISAGREE", "unowned", "edits"]
    # The same counts per top-level directory, when there is more than one level.
    tops = defaultdict(lambda: defaultdict(int))
    for k, row in counts.items():
        if k != "TOTAL" and "/" in k:
            for c in cols:
                tops[k.split("/")[0] + "/ (all)"][c] += row[c]
    counts.update(tops)
    out.append("")
    out.append("TOTALS (declarations per verdict; DISAGREE lines; vectors no declaration accounts for; "
               "edits the CONVERT and LLVM classes need)")
    out.append(f"{'directory':34}" + "".join(f"{c:>10}" for c in cols))
    for k in sorted(counts, key=lambda k: (k == "TOTAL", k)):
        out.append(f"{k:34}" + "".join(f"{counts[k][c]:>10}" for c in cols))
    sizes = defaultdict(int)
    for i, c in enumerate(d.classes):
        sizes[d.verdict[i]] += 1
    out.append("classes: " + ", ".join(f"{sizes[v]} {v}" for v in ("CONVERT", "LLVM", "KEEP", "MANUAL")))
    return "\n".join(out) + "\n"


SPELLED = re.compile(rb"cxx::std::vector\b")


def unseen(d: Decider) -> list:
    """Each 'cxx::std::vector' in the text of a walked file in scope, outside comments and
    string literals, that no fact of the walk covers: [(file, line, col)]. A check of the
    walk against the text; no verdict is read from it."""
    m, out = d.m, []
    for file in sorted(m.files):
        if not d.in_scope(file):
            continue
        text = d.text(file)
        ranges, marks = m.ranges.get(file, []), m.marks.get(file, [])
        for hit in SPELLED.finditer(text):
            at = hit.start()
            before = text[text.rfind(b"\n", 0, at) + 1:at]
            if b"//" in before or before.count(b'"') % 2:
                continue
            if any(s <= at <= e for s, e in ranges) or any(at <= o <= hit.end() for o in marks):
                continue
            out.append((file,) + d.line_col(file, at))
    return out


def moved_sites(model: Model) -> dict:
    """The moves out of what is no local, by a name an edit elsewhere in the file does
    not change: (file, the function that holds it, what the place is rooted at, its
    text) -> the rows, in source order."""
    named = {f: [(s, e, name) for s, e, _key, kind, name in spans if kind != "closure" and name]
             for f, spans in model.fns.items()}
    out = defaultdict(list)
    for mv in sorted(model.moved_out, key=lambda r: (r["file"], r["at"])):
        inner = None
        for s, e, name in named.get(mv["file"], []):
            if s <= mv["at"] < e and (inner is None or s >= inner[0]):
                inner = (s, e, name)
        out[(mv["file"], inner[2] if inner else "", mv["root"], squeeze(mv["text"]))].append(mv)
    return out


def new_moves(base: Model, after: Model) -> list:
    """The moves out of what is no local that 'after' has and 'base' does not: one row
    for each such read beyond those 'base' has of the same text in the same function."""
    was, out = moved_sites(base), []
    for key, rows in sorted(moved_sites(after).items()):
        out += rows[len(was.get(key, ())):]
    return out


def moves_report(rows: list) -> str:
    what = {"self": "a field of self", "global": "a global", "inout": "what an @inout parameter names",
            "pointer": "what a pointer names", "const": "a const value", "element": "an element of a container"}
    return "".join(f"MOVE {r['file']}:{r['line']}:{r['col']} '{r['text']}' is read by value and moves out of "
                   f"{what.get(r['root'], 'storage that is no local')}: write .copy(), or move(...) where the "
                   "source is meant to be left empty\n" for r in rows)


def five_way(a, model: Model, tree: Path, walked=WALKED):
    """The five-way stage over 'model' (targets.py): build.py itself is what it reads
    the helpers of."""
    return targets.Stage(sys.modules[__name__], a, model, tree, walked)


def splice(data: bytes, edits: list) -> bytes:
    """'data' with 'edits' ((start, end, text)) applied. An insertion at an offset goes
    before a replacement that starts there. Overlapping edits are an error. Two equal
    insertions at one offset are two edits ('((' opens two casts) and both are written.
    What two classes ask for in the same words is written once: an import line, and a
    replacement of the same bytes (the removal of an overload two classes hold)."""
    order, once = [], set()
    for edit in edits:
        if edit[1] > edit[0] or edit[2].lstrip().startswith("ffi "):
            if edit in once:
                continue
            once.add(edit)
        order.append(edit)
    order.sort(key=lambda e: (e[0], e[1] != e[0], e[1]))
    out, at = [], 0
    for s, e, t in order:
        if s < at:
            raise ValueError(f"overlapping edits at offset {s}")
        out.append(data[at:s])
        out.append(t.encode())
        at = e
    out.append(data[at:])
    return b"".join(out)


def apply(a, d, tree: Path, only=None) -> list:
    """Writes the edits of 'd', a Decider or the five-way stage; 'only' the classes of
    'only' ({class: edits}) when it is given."""
    per_file = defaultdict(list)
    for i, edits in (d.edits if only is None else only).items():
        for f, e in edits.items():
            per_file[f] += e
    root = tree.resolve()
    touched = []
    read = d.d.text if hasattr(d, "d") else d.text
    for f, edits in sorted(per_file.items()):
        if not edits:
            continue   # a class names the file and changes nothing in it: neither written nor formatted
        p = (tree / f).resolve()
        if root not in p.parents:
            sys.exit(f"refusing to write {p}: it is outside {root}")
        plain = [e for e in edits if e[0] == e[1] and not e[2].lstrip().startswith("ffi ")]
        if len(plain) != len(set(plain)):
            # Equal insertions at one offset are each written (splice): say so, a fact
            # reported twice would show here as a doubled edit.
            print(f"{f}: {len(plain) - len(set(plain))} insertion(s) equal to another at the same offset",
                  file=sys.stderr)
        p.write_bytes(splice(read(f), edits))
        touched.append(p)
    kfmt = a.kfmt or shutil.which("kfmt")
    if kfmt and touched:
        for i in range(0, len(touched), 50):
            r = subprocess.run([kfmt, "--write"] + [str(p) for p in touched[i:i + 50]], cwd=tree,
                               capture_output=True, text=True)
            if r.returncode != 0:
                print(f"kfmt failed ({r.returncode}):\n{r.stdout}{r.stderr}", file=sys.stderr)
    elif touched:
        print("no kfmt found (--kfmt): the files are written unformatted", file=sys.stderr)
    return touched


# --- fixtures ------------------------------------------------------------------------------

def check(a, exe: Path) -> int:
    """Each directory under fixtures/ is one program: main.k and what it imports. Its
    report must equal expected.report, its decision table (targets.py) expected.decisions,
    and the files --apply writes must equal the ones under expected/ ('--targets' in the
    fixture's args: the edits of the five-way stage). Both programs, before and after,
    must compile, link and exit 0."""
    cmd = print_commands(a, ROOT, ["kparse"])["kparse"]
    kairo = a.kairo or cmd[0]
    # What a program that includes LLVM headers needs of the tool's own command: the
    # header roots, libLLVM, and the libc++ libLLVM was built against.
    flags = ["-l", "LLVM", "--native", "-l", "c++", "-l", "c++abi"]
    for i, x in enumerate(cmd):
        if x in ("--cxx-include", "-L", "--rpath"):
            flags += cmd[i:i + 2]
        elif x.startswith("-f"):
            # The language switches the tree is built with.
            flags.append(x)
    # The compiler's own modules, for a fixture that builds records in its arena.
    flags += ["-I", str(ROOT / "Compiler")]
    failed = 0
    # splice() itself: two equal insertions at one offset are both written; an import
    # line and a replacement two classes ask for are written once.
    got = (splice(b"v[i]", [(0, 0, "("), (0, 0, "("), (4, 4, ")"), (4, 4, ")")]),
           splice(b"ab", [(1, 1, '\nffi "c++" import "x.h"')] * 2), splice(b"abc", [(1, 2, "")] * 2))
    if got != (b"((v[i]))", b'a\nffi "c++" import "x.h"b', b"ac"):
        print(f"splice: FAILED: {got!r}", flush=True)
        failed += 1
    # What an element takes inline: a pointer by the target, whatever spells it.
    sizes = (targets.pointer_bytes(["--target", "x86_64-linux-musl"]), targets.pointer_bytes(["--target=wasm32-wasi"]),
             targets.elem_size("kairo::std::ConstPtr<c_char>", 8), targets.elem_size("*Decl?", 4),
             targets.elem_size("unsafe *Decl", 8), targets.elem_size("u16", 8), targets.elem_size("string", 8),
             targets.elem_size("Token", 8))
    if sizes != (8, 4, 8, 4, 8, 2, 16, targets.ELEM_UNSIZED):
        print(f"element sizes: FAILED: {sizes!r}", flush=True)
        failed += 1
    for fx in sorted(p for p in (HERE / "fixtures").iterdir() if p.is_dir()):
        if a.only and fx.name not in a.only:
            continue
        work = a.out / "fixtures" / fx.name
        if work.exists():
            shutil.rmtree(work)
        shutil.copytree(fx, work, ignore=shutil.ignore_patterns("expected", "expected.*", "after"))
        args = argparse.Namespace(**vars(a))
        args.roots, args.audit, args.deferred, args.targets, args.profile = None, None, None, False, None
        if (work / "args").is_file():
            own = argparse.ArgumentParser()
            own.add_argument("--roots", nargs="*")
            own.add_argument("--audit")
            own.add_argument("--deferred")
            own.add_argument("--targets", action="store_true")
            own.add_argument("--profile")
            own.add_argument("--confined", action="store_true")
            own.add_argument("--released")
            got = own.parse_args(shlex.split((work / "args").read_text()))
            args.roots, args.targets, args.confined = got.roots, got.targets, got.confined
            args.released = work / got.released if got.released else None
            args.audit = str(work / got.audit) if got.audit else None
            args.deferred = str(work / got.deferred) if got.deferred else None
            args.profile = work / got.profile if got.profile else None
        lines = walk(exe, [str(work / "main.k"), "-I", str(work)] + flags, work, [str(work) + "/"],
                     a.out / f"fixture-{fx.name}.txt")
        released = load_released(getattr(args, "released", None))
        model = Model([l for l in lines if "\t" in l], work, released)
        d = Decider(args, model, work, walked=None)
        stage = five_way(args, model, work, walked=None)
        problems = []
        stated = [("report", report(d)), ("decisions", targets.table(stage.rows()))]
        if args.confined:
            stated.append(("units", stage.units_table()))
        for name, got in stated:
            want = fx / f"expected.{name}"
            if a.accept:
                want.write_text(got)
            elif not want.is_file() or got != want.read_text():
                problems.append(f"the {name} differs from expected.{name}")
                (a.out / f"fixture-{fx.name}.{name}").write_text(got)
        runs = {}
        runs["before"] = run_program(kairo, work, flags, a.out / "bin" / f"fixture-{fx.name}-before")
        # With --confined the units of one directory are written first, and the program
        # must build with those alone before the rest is written.
        if args.confined:
            apply(a, stage, work, only=stage.confined())
            runs["between"] = run_program(kairo, work, flags, a.out / "bin" / f"fixture-{fx.name}-between")
            for src in sorted(work.rglob("*.k")):
                relp = src.relative_to(work)
                want = fx / "expected.confined" / relp
                if a.accept:
                    want.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(src, want)
                elif not want.is_file() or want.read_bytes() != src.read_bytes():
                    problems.append(f"{relp} differs from expected.confined/{relp} after the confined units")
            for src in sorted(work.rglob("*.k")):
                shutil.copyfile(fx / src.relative_to(work), src)
        apply(a, stage if args.targets else d, work)
        runs["after"] = run_program(kairo, work, flags, a.out / "bin" / f"fixture-{fx.name}-after")
        for when, (rc, log) in runs.items():
            if rc != 0:
                said = "with the confined units alone" if when == "between" else f"{when} the conversion"
                problems.append(f"the program {said} fails ({rc}): {log}")
        for src in sorted(work.rglob("*.k")):
            relp = src.relative_to(work)
            want = fx / "expected" / relp
            if a.accept:
                want.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, want)
            elif not want.is_file() or want.read_bytes() != src.read_bytes():
                problems.append(f"{relp} differs from expected/{relp} (see {src})")
        # A converted program must leave nothing for a second run to convert.
        remodel = Model([l for l in walk(exe, [str(work / "main.k"), "-I", str(work)] + flags, work,
                                         [str(work) + "/"], a.out / f"fixture-{fx.name}-again.txt")
                         if "\t" in l], work, released)
        again = five_way(args, remodel, work, walked=None) if args.targets else Decider(args, remodel, work, walked=None)
        if again.edits:
            problems.append("a second run still finds classes to convert")
        if remodel.forwarders:
            problems.append("the converted program calls a std-named forwarder on a Kairo vector")
        # A copy must not have become a move that empties a field, a global or a pointer's
        # target. A fixture may hold a rewrite made by hand ('after/'), which is checked
        # against expected.moves in place of the tool's own.
        moved = moves_report(new_moves(model, remodel))
        if (fx / "after").is_dir():
            hand = a.out / "fixtures" / f"{fx.name}-after"
            if hand.exists():
                shutil.rmtree(hand)
            shutil.copytree(fx / "after", hand)
            by_hand = Model([l for l in walk(exe, [str(hand / "main.k"), "-I", str(hand)] + flags, hand,
                                             [str(hand) + "/"], a.out / f"fixture-{fx.name}-after.txt")
                             if "\t" in l], hand)
            rc, log = run_program(kairo, hand, flags, a.out / "bin" / f"fixture-{fx.name}-hand")
            if rc != 0:
                problems.append(f"the program rewritten by hand fails ({rc}): {log}")
            moved = moves_report(new_moves(model, by_hand))
        want = fx / "expected.moves"
        if a.accept and (moved or want.is_file()):
            want.write_text(moved)
        elif moved != (want.read_text() if want.is_file() else ""):
            problems.append("the moves out of what is no local differ from expected.moves:\n    "
                            + moved.replace("\n", "\n    ").rstrip())
        print(f"fixture {fx.name}: " + ("ok" if not problems else "FAILED\n  " + "\n  ".join(problems)), flush=True)
        failed += bool(problems)
    return 1 if failed else 0


def run_program(kairo: str, work: Path, flags: list, base: Path):
    """Compiles work/main.k with 'flags', links it and runs it: (exit code, log path). The
    executable goes beside the walker, where its rpath finds the libraries."""
    exe = Path(str(base) + ".exe")
    log = Path(str(base) + ".log")
    if exe.exists():
        exe.unlink()
    with log.open("w") as f:
        r = subprocess.run([kairo, str(work / "main.k"), "-I", str(work), "-o", str(exe),
                            "--cache-dir", str(base) + "-cache"] + flags,
                           cwd=work, stdout=f, stderr=subprocess.STDOUT)
        if r.returncode != 0:
            return r.returncode, log
        r = subprocess.run([str(exe)], cwd=work, stdout=f, stderr=subprocess.STDOUT)
    return r.returncode, log


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--kairo", help="compiler to build with (default: build.py's seed, the installed release)")
    ap.add_argument("--build-arg", action="append", default=[], metavar="ARG",
                    help="an argument added to build.py's command, repeatable: the walker must be built "
                         "against the LLVM the compiler bundles (--build-arg=--target "
                         "--build-arg=x86_64-linux-musl --build-arg=--stale-llvm=use where the host "
                         "LLVM build is another major)")
    ap.add_argument("--kfmt", help="formatter --apply runs on the files it writes (default: kfmt on PATH)")
    ap.add_argument("--out", type=Path, default=ROOT / "build" / "vector-migrate")
    ap.add_argument("--debug", action="store_true", help="debug profile (default release: a run takes "
                    "the whole front end over the tree)")
    ap.add_argument("--no-build", action="store_true", help="use the walker already built in --out")
    ap.add_argument("--reuse", action="store_true", help="use the facts of the last run in --out, without walking")
    ap.add_argument("--check", action="store_true", help="check the fixtures")
    ap.add_argument("--accept", action="store_true", help="with --check: write the expectations from this run")
    ap.add_argument("--only", nargs="*", metavar="FIXTURE", help="with --check: the fixtures to check (default all)")
    ap.add_argument("--report", action="store_true", help="print the verdicts and totals")
    ap.add_argument("--apply", action="store_true", help="write the edits into --tree, then run kfmt")
    ap.add_argument("--tree", type=Path, help="the checkout to walk (default: this one); required by --apply")
    ap.add_argument("--tools", nargs="*", metavar="TOOL", help=f"the tools whose graphs are walked "
                    f"({', '.join(TOOLS)}; default all)")
    ap.add_argument("--roots", nargs="*", metavar="PATH", help="directories or files, relative to the tree, "
                    "a class must stay inside to be converted (default: the whole toolchain source)")
    ap.add_argument("--audit", help="the container survey (file|type|count|role|apis|boundary|hazards|target)")
    ap.add_argument("--deferred", help="the list of uses an earlier pass left as C++, one '- ' line each")
    ap.add_argument("--save", type=Path, help="also write the report to this file")
    ap.add_argument("--decisions", type=Path, help="write the five-way decision table (targets.py) to this "
                    "file, tab-separated: one row per declaration with its target, reason and confidence")
    ap.add_argument("--summary", type=Path, help="with --decisions: write the counts, the comparison with "
                    "--audit and the sample rows to this file")
    ap.add_argument("--post-check", type=Path, metavar="BASE", help="walk --tree, a tree rewritten from BASE, "
                    "and BASE, and fail on a by-value read that moves out of a field of self, a global or what a "
                    "pointer names and that BASE does not have")
    ap.add_argument("--confined", action="store_true", help="with --apply --targets: write only the units "
                    "whose every edit is in one directory (a unit is the classes that can only be written "
                    "together); a tree written this way builds, directory by directory")
    ap.add_argument("--units", type=Path, help="write the units to this file, tab-separated: confined to a "
                    "directory or spanning, with their classes, edits and files")
    ap.add_argument("--released", type=Path, help="the asks a person has read: 'Record::name<TAB>why' per line; "
                    "a declaration of that name in that record is not held by a per-instance use of the name")
    ap.add_argument("--targets", action="store_true", help="with --apply: write the edits of the five-way "
                    "stage (slices, fixed arrays and small buffers as well as [T]) instead of the plain report's")
    ap.add_argument("--profile", type=Path, help="the size profile (size_profile.py beside this file writes it): "
                    "the inline size of a small buffer whose bound the facts do not prove")
    ap.add_argument("--probe", type=Path, metavar="COPY", help="write a size probe after each temp into COPY, "
                    "a scratch copy of the walked tree, and the sites into <out>/size-sites.tsv; a compiler built "
                    "from COPY writes what it measures into $KAIRO_VEC_PROFILE")
    ap.add_argument("--probe-read", type=Path, metavar="DIR", help="read what a probed compiler wrote into DIR "
                    "and write the size profile to --profile; prints the distribution")
    ap.add_argument("--profile-adopt", type=Path, metavar="OLD", help="OLD is a profile of an earlier tree that "
                    "names its sites by byte offset: write it to --profile-out under this walk's site names")
    ap.add_argument("--profile-merge", type=Path, nargs="+", metavar="PROFILE", help="write the profiles of "
                    "several runs of one tree to --profile-out as one")
    ap.add_argument("--profile-out", type=Path, help="where --profile-adopt and --profile-merge write")
    a = ap.parse_args()
    a.out = a.out.resolve()
    a.out.mkdir(parents=True, exist_ok=True)
    exe = a.out / "bin" / "vector_migrate"
    if not a.no_build and not (a.reuse and exe.is_file()):
        exe = build(a)
    elif not exe.is_file():
        sys.exit(f"{exe} is not built; run without --no-build first")
    if a.check:
        return check(a, exe)
    if a.probe_read:
        if not a.profile:
            sys.exit("--probe-read needs --profile: the file to write")
        rows = size_profile.read(size_profile.load_sites(a.out / "size-sites.tsv"), a.probe_read, targets.SMALL_SHARE)
        a.profile.write_text(size_profile.profile_table(rows))
        sys.stdout.write(size_profile.distribution(rows, top))
    if a.profile_merge:
        if not a.profile_out:
            sys.exit("--profile-merge needs --profile-out: the file to write")
        rows = size_profile.merge([size_profile.load_profile_rows(p) for p in a.profile_merge], targets.SMALL_SHARE)
        a.profile_out.write_text(size_profile.profile_table(rows))
        sys.stdout.write(size_profile.distribution(rows, top))
        return 0
    if a.post_check:
        if not a.tree:
            sys.exit("--post-check needs --tree: the rewritten tree")
        base = Model(collect(a, exe, a.post_check.resolve()), a.post_check.resolve())
        after = Model(collect(a, exe, a.tree.resolve()), a.tree.resolve())
        fresh = [r for r in new_moves(base, after)
                 if any(r["file"].startswith(d + "/") for d in WALKED)]
        sys.stdout.write(moves_report(fresh))
        print(f"post-check: {len(fresh)} move(s) out of what is no local that {a.post_check} does not have",
              file=sys.stderr)
        return 1 if fresh else 0
    if not (a.report or a.apply or a.decisions or a.probe or a.profile_adopt):
        return 0
    if a.apply and not a.tree:
        sys.exit("--apply needs --tree: the checkout to convert")
    if a.apply and a.reuse:
        sys.exit("--apply decides from a walk of the tree it writes: drop --reuse (the facts of an earlier walk "
                 "give byte offsets that any edit since has moved)")
    tree = (a.tree or ROOT).resolve()
    model = Model(collect(a, exe, tree), tree, load_released(a.released))
    d = Decider(a, model, tree)
    if a.report:
        text = report(d)
        if a.save:
            a.save.write_text(text)
        sys.stdout.write(text)
    stage = None
    if (a.confined or a.units) and not a.targets:
        sys.exit("--confined and --units need --targets: the units are the five-way stage's")
    if a.decisions or a.targets or a.probe or a.profile_adopt:
        stage = five_way(a, model, tree)
        if stage.profile:
            mine = set(size_profile.site_keys(stage).values())
            lost = sum(k not in mine for k in stage.profile)
            if lost:
                print(f"profile: {lost} of its {len(stage.profile)} sites name no local of this tree (renamed, moved "
                      "or removed since it was measured): such a local takes the default size", file=sys.stderr)
    if a.profile_adopt:
        if not a.profile_out:
            sys.exit("--profile-adopt needs --profile-out: the file to write")
        rows, lost = size_profile.adopt(size_profile.load_profile_rows(a.profile_adopt), stage)
        a.profile_out.write_text(size_profile.profile_table(rows))
        print(f"profile: {len(rows)} sites adopted, {lost} found no local of this walk", file=sys.stderr)
    if a.probe:
        found = size_profile.write(stage, a.probe.resolve(), tree)
        (a.out / "size-sites.tsv").write_text(size_profile.sites_table(found))
        print(f"probes: {len(found)} sites written under {a.probe}", file=sys.stderr)
    if a.decisions:
        rows = stage.rows()
        a.decisions.write_text(targets.table(rows))
        if a.summary:
            cmp = targets.compare(stage, rows, a.audit) if a.audit else None
            a.summary.write_text(targets.summary(stage, rows, cmp))
        print(f"decisions: {len(rows)} rows in {a.decisions}", file=sys.stderr)
    if a.units:
        a.units.write_text(stage.units_table())
    if a.apply:
        touched = apply(a, stage if a.targets else d, tree, only=stage.confined() if a.confined else None)
        print(f"applied: {len(touched)} files written under {tree}", file=sys.stderr)
    if a.released:
        # Said last: a field's line is looked up only when its class is decided.
        idle = sorted(model.released - model.released_used)
        print(f"released: {len(model.released_used)} of the {len(model.released)} listed asks name a "
              "declaration" + (f"; these name none: {', '.join('::'.join(x) for x in idle)}" if idle else ""),
              file=sys.stderr)
        lost = sorted(set(model.read_moves) - model.read_moves_used)
        if model.read_moves:
            print(f"released: {len(model.read_moves_used)} of the {len(model.read_moves)} listed moves are in the "
                  "walk" + (f"; these are not: {', '.join(f'{f} {e}' for f, e in lost)}" if lost else ""),
                  file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
