"""The oracle for a live check (Compiler/Spec/IncrementalSema.md, phase 4).

`kairo --incr-replay=<script>` type-checks an entry once and then applies the script's
edits step by step IN ONE PROCESS, bringing its result up to date after each
(Compiler/Tooling/LiveCheck.k). This script proves every step against a clean run:

  1. run the compiler with --incr-replay on the project (it edits the files in place),
     keeping each step's diagnostics and --dump-interface;
  2. restore the project, and for step 0 and after applying each step's edits here,
     run a FRESH `kairo --type-check-only --dump-interface` on the same paths;
  3. a step whose diagnostics (stderr, byte for byte) or interface dump differ from
     the fresh run's is reported, and the exit status is 1.

Nothing is normalized: same directory, same paths, same flags on both sides.

The script format is the compiler's (Compiler/Tooling/IncrReplay.k): `step <name>`,
`replace <file>:::<old>:::<new>`, `write <file>:::<text>`, `append <file>:::<text>`,
`remove <file>`, `\\n` for a
line break, `#` comments. --from-scenarios makes one from a fuzz.py incremental scenario
file instead: each scenario is two steps, its edits and then their reversal, so a
whole scenario list runs as one session.

Usage:
  fuzz.py replay --kairo BIN --root DIR --entry main.k --script FILE [--flag F ...]
  fuzz.py replay --kairo BIN --root DIR --from-scenarios scenarios.json [--flag F ...]

--root is edited in place and left as the last step made it: point it at a copy.
--rss prints the live process's resident size after each step (Linux /proc).
--expect-mode NAME=MODE fails unless step NAME reports that mode.

`aside <edit>` (with --two-tier --overlay) is a text that is tried and thrown away: the
live side re-checks that one file, with --check-past-syntax-errors' rule for syntax
errors inside function bodies, in a COPY of its process (LiveCheck::aside), and its own
state stays what it was. The check: the diagnostics the copy reported for the file are
the ones a fresh `kairo --type-check-only --check-past-syntax-errors` reports there with
the edit applied; the edit is then taken back, so every later step also proves that the
live side was left untouched. --expect-aside NAME=MODE,MODE,.. fails unless step NAME's
asides report those modes, in order (`refresh`: checked; `refused`: left unchecked).
"""

import argparse
import difflib
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

STEP = re.compile(r"^incr-replay: step (\d+) (.*?): (\S+) \((.*)\), (\d+) files, (\d+) errors, (\d+) ms$")
MARK = re.compile(r"^== incr-replay step (\d+) (.*)$")
FG = re.compile(r"^== incr-replay fg (\d+) (.*)$")
ASIDE = re.compile(r"^== incr-replay aside (\d+) (.*)$")
ASIDELINE = re.compile(r"^incr-replay:   aside (.*?): (\S+) \((.*)\), (\d+) ms$")
FGLINE = re.compile(r"^incr-replay:   fg (.*?): (\S+) \((.*)\), (\d+) ms$")
PRIMARY = re.compile(r":\d+:\d+: (error|warning|remark|fatal)\b")


def die(msg):
    print(f"fuzz.py replay: {msg}", file=sys.stderr)
    sys.exit(2)


def unescape(s):
    return s.replace("\\n", "\n")


def parse_script(text):
    """[(name, [(op, file, a, b)])]"""
    steps = []
    for line in text.split("\n"):
        if not line or line.startswith("#"):
            continue
        if line.startswith("step "):
            steps.append((line[5:], []))
            continue
        if not steps:
            die(f"an edit before the first `step`: {line}")
        if line.startswith("replace "):
            f = line[8:].split(":::")
            if len(f) != 3:
                die(f"replace wants <file>:::<old>:::<new>: {line}")
            steps[-1][1].append(("replace", f[0], unescape(f[1]), unescape(f[2])))
        elif line.startswith("write "):
            f = line[6:].split(":::")
            if len(f) != 2:
                die(f"write wants <file>:::<text>: {line}")
            steps[-1][1].append(("write", f[0], unescape(f[1]), ""))
        elif line.startswith("append "):
            f = line[7:].split(":::")
            if len(f) != 2:
                die(f"append wants <file>:::<text>: {line}")
            steps[-1][1].append(("append", f[0], unescape(f[1]), ""))
        elif line.startswith("remove "):
            steps[-1][1].append(("remove", line[7:], "", ""))
        elif line.startswith("aside "):
            inner = parse_script("step x\n" + line[6:] + "\n")[0][1]
            if len(inner) != 1 or inner[0][0] == "aside":
                die(f"aside wants one edit: {line}")
            steps[-1][1].append(("aside", inner[0][1], inner[0], ""))
        elif line.startswith("drain ") or line.startswith("prefer "):
            continue  # the live side's: how far the queue gets before the next edit, and towards what
        else:
            die(f"unknown command: {line}")
    return steps


def read_kept(p):
    """The file's text with its line breaks as they are (CRLF stays CRLF)."""
    with open(p, encoding="utf-8", newline="") as f:
        return f.read()


def write_kept(p, text):
    with open(p, "w", encoding="utf-8", newline="") as f:
        f.write(text)


def apply(root, edits):
    # The same edits --incr-replay makes in its buffers: `replace` takes the
    # script's line breaks as CRLF in a CRLF file, `write` and `append` write
    # them as given.
    for op, f, a, b in edits:
        p = root / f
        if op == "aside":
            continue  # tried and taken back: see main
        if op == "replace":
            cur = read_kept(p)
            if "\r\n" in cur:
                a, b = a.replace("\n", "\r\n"), b.replace("\n", "\r\n")
            if cur.count(a) != 1:
                die(f"{f}: old text occurs {cur.count(a)} times, need exactly 1")
            write_kept(p, cur.replace(a, b))
        elif op == "write":
            write_kept(p, a)
        elif op == "append":
            write_kept(p, read_kept(p) + a)
        else:
            p.unlink()


def script_from_scenarios(path):
    spec = json.loads(Path(path).read_text())
    lines = []

    def esc(s):
        if ":::" in s:
            die("a scenario edit holds ':::'")
        return s.replace("\n", "\\n")

    for sc in spec["scenarios"]:
        lines.append(f"step {sc['name']}")
        for e in sc["edits"]:
            lines.append(f"replace {e['file']}:::{esc(e['old'])}:::{esc(e['new'])}")
        lines.append(f"step {sc['name']}.revert")
        for e in reversed(sc["edits"]):
            lines.append(f"replace {e['file']}:::{esc(e['new'])}:::{esc(e['old'])}")
    return "\n".join(lines) + "\n", spec.get("entry"), list(spec.get("flags", []))


def rss_kb(pid):
    try:
        for line in Path(f"/proc/{pid}/status").read_text().splitlines():
            if line.startswith("VmRSS:"):
                return int(line.split()[1])
    except OSError:
        pass
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--kairo", required=True)
    ap.add_argument("--root", required=True, help="the project directory; edited in place")
    ap.add_argument("--entry")
    ap.add_argument("--script")
    ap.add_argument("--from-scenarios")
    ap.add_argument("--flag", action="append", default=[])
    ap.add_argument("--flags-file")
    ap.add_argument("--scratch", required=True)
    ap.add_argument("--rss", action="store_true")
    ap.add_argument("--live-only", action="store_true",
                    help="run the live session alone (for timing): no clean runs, nothing compared")
    ap.add_argument("--overlay", action="store_true",
                    help="the live side gets each edit of an existing file as a buffer (--incr-replay-overlay); "
                         "the disk keeps the old text until the clean side applies the edit")
    ap.add_argument("--two-tier", action="store_true",
                    help="the live side re-checks each edited file at once and the files that import it "
                         "afterwards (--incr-replay-two-tier). Per step the drained result is compared as "
                         "always, and the LAST edit's first tier is compared too: the diagnostics located in "
                         "the edited file equal those of the fresh run. Where a whole check still has to follow "
                         "(`the whole check waits`) they are counted: it corrects them")
    ap.add_argument("--restore", action="store_true",
                    help="put every file the script touches back as it was when done (for a root that is not a copy)")
    ap.add_argument("--expect-mode", action="append", default=[], help="NAME=MODE")
    ap.add_argument("--expect-aside", action="append", default=[], help="NAME=MODE,MODE,..")
    ap.add_argument("--timeout", type=int, default=3600)
    args = ap.parse_args()

    root = Path(args.root).resolve()
    scratch = Path(args.scratch).resolve()
    scratch.mkdir(parents=True, exist_ok=True)
    kairo = str(Path(args.kairo).resolve())
    flags, entry = [], args.entry
    if args.from_scenarios:
        text, sc_entry, sc_flags = script_from_scenarios(args.from_scenarios)
        entry = entry or sc_entry
        flags += sc_flags
    elif args.script:
        text = Path(args.script).read_text()
    else:
        die("give --script or --from-scenarios")
    if not entry:
        die("no entry")
    if args.flags_file:
        flags += [l for l in Path(args.flags_file).read_text().splitlines() if l.strip()]
    flags += args.flag
    script_path = scratch / "replay.script"
    script_path.write_text(text)
    steps = [("initial", [])] + parse_script(text)

    # What the edits touch, kept so the clean side starts from the same files.
    touched = sorted({f for _, edits in steps for _, f, _, _ in edits})
    saved = {f: ((root / f).read_bytes() if (root / f).exists() else None) for f in touched}

    dumps = scratch / "live-dumps"
    if dumps.exists():
        shutil.rmtree(dumps)
    cmd = [kairo, entry, *flags, "--error-format=basic", f"--incr-replay={script_path}"]
    if not args.live_only:
        cmd.append(f"--incr-replay-dump={dumps}")
    if args.overlay:
        cmd.append("--incr-replay-overlay")
    if args.two_tier:
        cmd.append("--incr-replay-two-tier")
    err_path = scratch / "live.stderr"
    live = []
    with open(err_path, "wb") as se:
        p = subprocess.Popen(cmd, cwd=root, stdout=subprocess.PIPE, stderr=se, text=True)
        fg_lines = []
        aside_lines = []
        for line in p.stdout:
            m = STEP.match(line.rstrip("\n"))
            if m:
                live.append({"n": int(m.group(1)), "name": m.group(2), "mode": m.group(3), "why": m.group(4),
                             "files": int(m.group(5)), "ms": int(m.group(7)), "rss": rss_kb(p.pid),
                             "fg": fg_lines, "aside": aside_lines})
                fg_lines = []
                aside_lines = []
                continue
            m = ASIDELINE.match(line.rstrip("\n"))
            if m:
                aside_lines.append({"file": m.group(1), "mode": m.group(2), "why": m.group(3), "ms": int(m.group(4))})
                continue
            m = FGLINE.match(line.rstrip("\n"))
            if m:
                fg_lines.append({"file": m.group(1), "mode": m.group(2), "why": m.group(3), "ms": int(m.group(4))})
        rc = p.wait(timeout=args.timeout)
    if rc != 0:
        die(f"the live run exited {rc}\n" + err_path.read_text(errors="replace")[-2000:])
    if len(live) != len(steps):
        die(f"the live run reported {len(live)} steps, the script has {len(steps)}")

    # A step's block is what follows its mark; a first tier's (`fg`) comes
    # before the mark of the step it belongs to, and is kept apart.
    blocks, fgs, asides, cur = {}, {}, {}, None
    for line in err_path.read_text(errors="replace").splitlines(keepends=True):
        m = MARK.match(line.rstrip("\n"))
        f = FG.match(line.rstrip("\n"))
        a = ASIDE.match(line.rstrip("\n"))
        if a:
            cur = ("aside", int(a.group(1)))
            asides.setdefault(cur[1], []).append([a.group(2), ""])
        elif m:
            cur = ("step", int(m.group(1)))
            blocks[cur[1]] = ""
        elif f:
            cur = ("fg", int(f.group(1)))
            fgs.setdefault(cur[1], []).append([f.group(2), ""])
        elif cur is not None and cur[0] == "step":
            blocks[cur[1]] += line
        elif cur is not None and cur[0] == "aside":
            asides[cur[1]][-1][1] += line
        elif cur is not None:
            fgs[cur[1]][-1][1] += line

    failed = False
    if not args.live_only:
        for f, data in saved.items():
            if data is None:
                (root / f).unlink(missing_ok=True)
            else:
                (root / f).write_bytes(data)
    modes = {}
    last_dump = None
    for i, (name, edits) in enumerate(steps):
        s = live[i]
        modes[s["mode"]] = modes.get(s["mode"], 0) + 1
        verdict = "not compared"
        early = ""
        if not args.live_only:
            what = []
            # In script order: an aside is compared on the files as the
            # step's edits before it left them, and then taken back.
            k = 0
            for e in edits:
                if e[0] != "aside":
                    apply(root, [e])
                    continue
                p = root / e[1]
                keep = p.read_bytes()
                apply(root, [e[2]])
                cp = subprocess.run([kairo, entry, *flags, "--error-format=basic", "--type-check-only",
                                     "--check-past-syntax-errors"], cwd=root, stdout=subprocess.DEVNULL,
                                    stderr=subprocess.PIPE, timeout=args.timeout)
                p.write_bytes(keep)
                if cp.returncode < 0 or cp.returncode > 1:
                    die(f"step {i} {name}: the clean run of an aside exited {cp.returncode}")
                at = str(p.resolve()) + ":"
                mine = lambda t: sorted(l for l in t.splitlines() if l.startswith(at) and PRIMARY.search(l[len(at) - 1:]))
                got = asides.get(i, [])
                text = got[k][1] if k < len(got) else None
                if text is None or mine(text) != mine(cp.stderr.decode(errors="replace")):
                    what.append(f"aside {k + 1}")
                    (scratch / f"step{i}.aside{k + 1}.live.stderr").write_text(text or "")
                    (scratch / f"step{i}.aside{k + 1}.clean.stderr").write_bytes(cp.stderr)
                k += 1
            clean_dump = scratch / "clean.interface.json"
            clean_dump.unlink(missing_ok=True)
            cp = subprocess.run([kairo, entry, *flags, "--error-format=basic", "--type-check-only",
                                 f"--dump-interface={clean_dump}"], cwd=root, stdout=subprocess.DEVNULL,
                                stderr=subprocess.PIPE, timeout=args.timeout)
            if cp.returncode < 0 or cp.returncode > 1:
                die(f"step {i} {name}: the clean run exited {cp.returncode}")
            # The live side's text was read with universal newlines; a Windows
            # compiler's stderr has CRLF breaks.
            clean = cp.stderr.decode(errors="replace").replace("\r\n", "\n")
            if clean != blocks.get(i, ""):
                what.append("diagnostics")
                # stderr reaches lit's log on a host whose scratch dir is gone
                # by the time anyone reads it (CI)
                diff = "".join(difflib.unified_diff(clean.splitlines(True), blocks.get(i, "").splitlines(True),
                                                    f"step{i}.clean", f"step{i}.live", n=1))
                sys.stderr.write(diff[:4000] + ("" if diff.endswith("\n") else "\n"))
                (scratch / f"step{i}.clean.stderr").write_bytes(cp.stderr)
                (scratch / f"step{i}.live.stderr").write_text(blocks.get(i, ""))
            live_dump = dumps / f"step{i}.interface.json"
            # A step of asides alone kept nothing: the live side wrote no
            # dump for it, and its interface is the last step's that did.
            if not live_dump.exists() and edits and all(e[0] == "aside" for e in edits) and last_dump is not None:
                live_dump = last_dump
            last_dump = live_dump
            a = clean_dump.read_bytes() if clean_dump.exists() else b""
            b = live_dump.read_bytes() if live_dump.exists() else b""
            if a != b:
                what.append("interface")
            # The last edit's first tier: what it reported for the edited file
            # is what the fresh run reports there (primary lines located in
            # the file; an importer's note that points into it is not its).
            if args.two_tier and fgs.get(i):
                rel, text = fgs[i][-1]
                at = str((root / rel).resolve()) + ":"
                mine = lambda t: sorted(l for l in t.splitlines() if l.startswith(at) and PRIMARY.search(l[len(at) - 1:]))
                got, want = mine(text), mine(cp.stderr.decode(errors="replace"))
                if got != want and "the whole check waits" in s["fg"][-1]["why"]:
                    # The whole check corrects it. A line with an error that
                    # goes away again is what a reader sees of that
                    at_line = lambda l: re.match(r"\d+", l[len(at):])[0]
                    extra = {at_line(x) for x in got} - {at_line(x) for x in want}
                    lacks = {at_line(x) for x in want} - {at_line(x) for x in got}
                    early = f"  first answer: {len(extra)} line(s) too many, {len(lacks)} too few;"
                elif got != want:
                    what.append("first tier")
                    (scratch / f"step{i}.fg.stderr").write_text(text)
                    (scratch / f"step{i}.clean.stderr").write_bytes(cp.stderr)
            verdict = "ok" if not what else "DIFFERS (" + ", ".join(what) + ")"
            failed = failed or bool(what)
        rss = f"  rss {s['rss'] // 1024} MB" if args.rss else ""
        fg = early + "".join(f"  fg {Path(x['file']).name} {x['mode']} {x['ms']} ms ({x['why']});" for x in s.get("fg", []))
        fg += "".join(f"  aside {Path(x['file']).name} {x['mode']} {x['ms']} ms ({x['why']});" for x in s.get("aside", []))
        print(f"step {i} {name}: {s['mode']} ({s['why']})  {s['ms']} ms{fg}{rss}  {verdict}")
    if args.restore:
        for f, data in saved.items():
            if data is None:
                (root / f).unlink(missing_ok=True)
            else:
                (root / f).write_bytes(data)
    for em in args.expect_mode:
        n, _, want = em.partition("=")
        got = [s["mode"] for s in live if s["name"] == n]
        if got != [want]:
            print(f"UNEXPECTED MODE: step {n} is {got}, expected {want}")
            failed = True
    for ea in args.expect_aside:
        n, _, want = ea.partition("=")
        got = [",".join(x["mode"] for x in s.get("aside", [])) for s in live if s["name"] == n]
        if got != [want]:
            print(f"UNEXPECTED ASIDE: step {n} is {got}, expected {want}")
            failed = True
    print("modes: " + ", ".join(f"{k} {v}" for k, v in sorted(modes.items())) + f"; {len(steps)} steps")
    return 1 if failed else 0
