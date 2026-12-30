"""Edits a source tree step by step and holds what the object cache serves
against a build from nothing: every object, and the program, byte for byte.

    python3 Scripts/fuzz.py cache-sweep --command FILE --tree DIR --work DIR [--under DIR]...
        [--steps N] [--per-step N] [--seed N] [--go-on]

FILE holds one kairo command as a shell line (build.py --print-command writes
it). It runs twice a step, in DIR: once over a store that every step before it
filled, once over an empty one. An object's record names the key it was stored
under and is left out of the comparison (Compiler/Spec/Incremental.md).

A step edits files under --under (default: the whole tree) in the ways an
editor does: a line more, a line less, two lines joined, one split, a line
indented or made longer, two functions exchanged, a call dropped. Every third step takes the
oldest edit back, so a state of a file comes round again. The tree is put back
at the end. A step neither build accepts is undone and does not count.
"""

import argparse
import hashlib
import os
import random
import re
import shlex
import shutil
import signal
import subprocess
import sys

REUSED = re.compile(r"incremental: reused .* \([0-9a-f]+\)")
COMPILED = re.compile(r"incremental: compiling (.*) \((.*)\)")


def without_record(data, magic):
    """`data` with the text of its cache record left out."""
    at = data.find(magic)
    if at < 0:
        return data
    end = data.find(b"\nend\n", at)
    return data[:at] + data[end:] if end > 0 else data


def objects(store, magic):
    """Every object under `store` outside the cache's own folders: its hash."""
    out = {}
    for folder, folders, files in os.walk(store):
        folders[:] = [f for f in folders if not f.startswith("kairo-cache")]
        for name in files:
            if name.endswith((".o", ".obj")):
                path = os.path.join(folder, name)
                with open(path, "rb") as f:
                    out[os.path.relpath(path, store)] = hashlib.sha256(
                        without_record(f.read(), magic)
                    ).hexdigest()
    return out


def code_lines(lines, want):
    """The indexes of the lines of plain code (no quote, no comment) that `want`
    takes."""
    return [
        i
        for i, l in enumerate(lines)
        if not any(c in l for c in ('"', "'", "//", "`")) and want(i, l)
    ]


def functions(lines):
    """Pairs of neighbouring functions of one indentation, each as (first line,
    past its last, indentation) with the comment and attributes above it."""
    found = []
    for i, line in enumerate(lines):
        m = re.match(r"( *)(pub |priv |static |inline )*fn [^=]*$", line)
        if not m:
            continue
        pad = m.group(1)
        end = i
        while end < len(lines) and lines[end].rstrip() != pad + "}":
            end += 1
        if end == len(lines):
            continue
        top = i
        while top > 0 and re.match(pad + r"(///|//|@)", lines[top - 1]):
            top -= 1
        found.append((top, end + 1, pad))
    return [
        (a, b)
        for a, b in zip(found, found[1:])
        if a[2] == b[2] and a[1] <= b[0] and not "".join(lines[a[1] : b[0]]).strip()
    ]


def add(lines, rng):
    at = rng.choice([i for i, l in enumerate(lines) if not l.strip()] or [0])
    lines.insert(at, rng.choice(["\n", "// one line more\n"]))
    return f"a line more at {at + 1}"


def remove(lines, rng):
    at = [i for i, l in enumerate(lines) if not l.strip() or re.match(r" *// ", l)]
    if not at:
        return None
    at = rng.choice(at)
    del lines[at]
    return f"line {at + 1} removed"


def join(lines, rng):
    at = code_lines(
        lines,
        lambda i, l: l.rstrip().endswith((",", "("))
        and i + 1 < len(lines)
        and lines[i + 1].strip()
        and "//" not in lines[i + 1],
    )
    if not at:
        return None
    at = rng.choice(at)
    lines[at : at + 2] = [lines[at].rstrip() + " " + lines[at + 1].lstrip()]
    return f"lines {at + 1} and {at + 2} joined"


def split(lines, rng):
    at = code_lines(lines, lambda i, l: re.search(r"\(.*, .*\)", l))
    if not at:
        return None
    at = rng.choice(at)
    cut = lines[at].index(", ", lines[at].index("(")) + 1
    lines[at : at + 1] = [lines[at][:cut] + "\n", "        " + lines[at][cut:]]
    return f"line {at + 1} split"


def indent(lines, rng):
    at = code_lines(lines, lambda i, l: l.startswith("        ") and l.strip())
    if not at:
        return None
    at = rng.choice(at)
    lines[at] = "  " + lines[at]
    return f"line {at + 1} indented"


def lengthen(lines, rng):
    at = code_lines(lines, lambda i, l: l.strip())
    if not at:
        return None
    at = rng.choice(at)
    lines[at] = lines[at].rstrip("\n") + "    // longer\n"
    return f"line {at + 1} made longer"


def exchange(lines, rng):
    pairs = functions(lines)
    if not pairs:
        return None
    a, b = rng.choice(pairs)
    lines[a[0] : b[1]] = lines[b[0] : b[1]] + lines[a[1] : b[0]] + lines[a[0] : a[1]]
    return f"the functions at {a[0] + 1} and {b[0] + 1} exchanged"


def drop(lines, rng):
    """A call less, and no line moves: the program may name one thing less, so
    the interface header of all units holds other tokens."""
    at = code_lines(
        lines,
        lambda i, l: re.match(r" +[\w.>-]+\(.*\)$", l.rstrip())
        and l.count("(") == l.count(")")
        and i > 0
        and re.search(r"(^|[{})\w])$", lines[i - 1].rstrip()),
    )
    if not at:
        return None
    at = rng.choice(at)
    lines[at] = "\n"
    return f"the call on line {at + 1} dropped"


def both(lines, rng):
    """The number of lines stays, the lines between the two places move."""
    return f"{remove(lines, rng) or 'no line removed'}, {add(lines, rng)}"


EDITS = [
    add,
    add,
    remove,
    both,
    join,
    split,
    indent,
    lengthen,
    exchange,
    exchange,
    drop,
    drop,
]


class Sweep:
    def __init__(self, args):
        self.args = args
        self.rng = random.Random(args.seed)
        self.magic = args.magic.encode()
        with open(args.command) as f:
            self.words = shlex.split(f.read())
        self.was = {}  # the original text of every file edited
        self.edited = []  # the files that stand edited, oldest first
        self.compiled = self.needless = 0
        self.last = {}  # the objects of the served build before this one
        self.served = os.path.join(args.work, "served")
        self.fresh = os.path.join(args.work, "fresh")

    def build(self, kept):
        """Exit code, objects, the program's hash and the text of a build over
        the store `kept`. Both stores stand under one name while they
        are built in, and no time is written: a Mach-O program with debug
        information names its objects and says how old they are."""
        store = os.path.join(self.args.work, "store")
        if os.path.isdir(kept):
            os.rename(kept, store)
        try:
            return self.build_in(store, kept + ".log")
        finally:
            if os.path.isdir(store):
                os.rename(store, kept)

    def build_in(self, store, log):
        words = list(self.words)
        if "--cache-dir" in words:
            words[words.index("--cache-dir") + 1] = store
        else:
            words = [w for w in words if not w.startswith("--cache-dir=")]
            words += ["--cache-dir", store]
        env = {**os.environ, "KAIRO_NO_CACHE": "0", "ZERO_AR_DATE": "1"}
        run = subprocess.run(
            words + ["-v"],
            cwd=self.args.tree,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
        )
        with open(log, "w") as f:
            f.write(run.stdout)
        program = None
        if "-o" in words and run.returncode == 0:
            path = os.path.join(self.args.tree, words[words.index("-o") + 1])
            if os.path.isfile(path):
                with open(path, "rb") as f:
                    program = hashlib.sha256(f.read()).hexdigest()
        return run.returncode, objects(store, self.magic), program, run.stdout

    def path(self, name):
        return os.path.join(self.args.tree, name)

    def put(self, name, text):
        with open(self.path(name), "w", newline="") as f:
            f.write(text)

    def read(self, name):
        with open(self.path(name), newline="") as f:
            return f.read()

    def sources(self):
        out = []
        for under in self.args.under or ["."]:
            for folder, _, files in os.walk(self.path(under)):
                out += [
                    os.path.relpath(os.path.join(folder, f), self.args.tree)
                    for f in files
                    if f.endswith(".k")
                ]
        return sorted(out)

    def edit(self, name):
        text = self.read(name)
        self.was.setdefault(name, text)
        lines = text.splitlines(keepends=True)
        for _ in range(20):
            what = self.rng.choice(EDITS)(lines, self.rng)
            if what:
                self.put(name, "".join(lines))
                self.edited.append(name)
                return f"{name}: {what}"
        return f"{name}: nothing to edit"

    def step(self, number, names):
        before = {n: self.read(n) for n in names}
        done = [self.edit(n) for n in names]
        if number % 3 == 0 and self.edited and self.edited[0] not in names:
            back = self.edited[0]
            before[back] = self.read(back)
            self.edited = [n for n in self.edited if n != back]
            self.put(back, self.was[back])
            done.append(f"{back}: as it was")
        for line in done:
            print("   ", line)
        shutil.rmtree(self.fresh, ignore_errors=True)
        code, mine, program, text = self.build(self.served)
        want_code, want, want_program, _ = self.build(self.fresh)
        if code != 0 and want_code != 0:
            for name, text in before.items():
                self.put(name, text)
            print(f"step {number}: neither build accepts it, undone", flush=True)
            return None
        wrong = sorted(n for n in want if n in mine and mine[n] != want[n])
        wrong += sorted(f"{n} (missing)" for n in want if n not in mine)
        if code != want_code:
            wrong.append(f"exit {code}, from nothing {want_code}")
        if program != want_program:
            wrong.append("the program")
        reused = REUSED.findall(text)
        compiled = [m.group(2) for m in COMPILED.finditer(text)]
        changed = sum(1 for n in mine if mine[n] != self.last.get(n))
        needless = max(0, len(compiled) - changed)
        self.last = mine
        self.compiled += len(compiled)
        self.needless += needless
        print(
            f"step {number}: {len(reused)} reused, {len(compiled)} compiled, "
            f"{needless} of them with nothing changed, {len(want)} objects compared, "
            f"{len(wrong)} wrong",
            flush=True,
        )
        for name in wrong[:20]:
            print("    WRONG", name, flush=True)
        return not wrong

    def run(self):
        os.makedirs(self.args.work, exist_ok=True)
        for name in ("served", "fresh", "store"):
            shutil.rmtree(os.path.join(self.args.work, name), ignore_errors=True)
        code, first, _, text = self.build(self.served)
        if code != 0 or not first:
            sys.exit(f"cache-sweep: the tree does not build, see {self.served}.log")
        self.last = first
        print(f"{len(first)} objects, seed {self.args.seed}", flush=True)
        names = self.sources()
        self.rng.shuffle(names)
        good = bad = 0
        try:
            for number in range(1, self.args.steps + 1):
                at = (number - 1) * self.args.per_step
                now = [names[(at + i) % len(names)] for i in range(self.args.per_step)]
                right = self.step(number, now)
                if right is None:
                    continue
                good += right
                bad += not right
                if bad and not self.args.go_on:
                    break
        finally:
            if bad and not self.args.go_on:
                print("the tree is left as the wrong step has it")
            else:
                for name, text in self.was.items():
                    self.put(name, text)
        print(
            f"{good} steps right, {bad} wrong; {self.compiled} compiled, "
            f"{self.needless} of them with nothing changed"
        )
        return 1 if bad or not good else 0


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--command", required=True)
    p.add_argument("--tree", required=True)
    p.add_argument("--work", required=True)
    p.add_argument("--under", action="append")
    p.add_argument("--steps", type=int, default=20)
    p.add_argument("--per-step", type=int, default=2)
    p.add_argument("--seed", type=int, default=random.randrange(1 << 30))
    p.add_argument("--magic", default="kairo-cache-record", help=argparse.SUPPRESS)
    p.add_argument("--go-on", action="store_true")
    args = p.parse_args()
    # The tree is put back when the sweep is stopped, too
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    args.tree, args.work = os.path.abspath(args.tree), os.path.abspath(args.work)
    return Sweep(args).run()
