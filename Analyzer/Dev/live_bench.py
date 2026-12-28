#!/usr/bin/env python3
"""Times an edit on a real project, live worker against a process per run.

  live_bench.py <kals> <workspace> --entry REL --file REL [--file REL ...]
                [--edits N] [--live | --no-live] [--rss-edits N]
                [--preempt REL [--preempt-after S]]
  live_bench.py <kals> [<workspace>] --gen N [--json OUT] [--edits N]
                [--pause S] [--quiet S] [--second-entry] [--kill-worker]
  live_bench.py --compare BEFORE.json AFTER.json

The printed lines are read by a person; a script reads the --json file.

The workspace is opened as an editor would (its kairo_compile.json decides the
entries). --entry is opened first, so its graph is the one analysed; then, per
--file, the file is opened and edited N times (a comment appended, the buffer
only: nothing is written to disk), and for each edit the script reports

  fg     ms from didChange to the first $/kals/analysed for that revision
         (the edited file's results are installed)
  drain  ms until one with pending == 0 (every importer re-checked)
  mode   what the live worker did (absent: a process ran), files re-checked

--rss-edits N then edits the first --file N more times and prints the index
worker's resident size before and after (Linux /proc).

Each edit also prints where the foreground time went, read from the
server's trace (its TMPDIR is a private directory, trace.log there): `run`
the worker's step (LiveCheck's re-check, the index walk and the render),
`walk` the walk alone, `write` the rows the walk wrote, `install` the
server's reading and decoding of the snapshot; `rest` = fg - run - install
is the snapshot's assembly and write, the pipe and the server's loop.

--gen N writes an N-file project (gen_wide.py; into <workspace>, else a
temporary directory) and edits a constant in a function body, on disk
nothing: first of a leaf (one importer), then of core/c0.k (imported by every
file). --pause is the idle time between edits and --quiet the idle time after
the last one, when an idle worker restart happens. --second-entry then opens
another entry over the same graph, and --kill-worker kills the live worker
and edits the leaf twice.

--json writes one run's figures: first check; per edited file the first
answer and the drain (median and worst), files re-checked and instructions of
the server's process tree (perf stat, else "not measured"); worker restarts
with the reason the server traced; peak and settled resident size.
--compare prints two such files side by side with after / before.
"""

import argparse
import glob
import json
import os
import re
import shlex
import shutil
import signal
import statistics
import subprocess
import sys
import tempfile
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_wide
from lsp_client import Client

NOT_MEASURED = "not measured"


def processes():
    """pid -> (parent pid, command line words), Linux /proc."""
    out = {}
    for p in os.listdir("/proc"):
        if not p.isdigit():
            continue
        try:
            ppid = int(open(f"/proc/{p}/stat").read().rsplit(")", 1)[1].split()[1])
            cmd = open(f"/proc/{p}/cmdline", "rb").read().decode(errors="replace").split("\0")
        except (OSError, ValueError, IndexError):
            continue
        out[int(p)] = (ppid, cmd)
    return out


def tree(procs, root):
    """root and every descendant of it."""
    out = [root]
    for pid in out:
        out += [k for k, v in procs.items() if v[0] == pid]
    return out


def rss_mb(pid):
    try:
        for line in open(f"/proc/{pid}/status"):
            if line.startswith("VmRSS:"):
                return int(line.split()[1]) // 1024
    except (OSError, ValueError, IndexError):
        pass
    return 0


def live_workers(server):
    procs = processes()
    return [p for p in tree(procs, server) if "--index-server" in procs.get(p, (0, []))[1]]


class Watch(threading.Thread):
    """Samples the resident size of the server's tree and follows its trace,
    which the server cuts back as it grows: `text` keeps all of it."""

    def __init__(self, server, tmp):
        super().__init__(daemon=True)
        self.server, self.tmp = server, tmp
        self.text = self.seen = ""
        self.peak = {"tree": 0, "live": 0}
        self.now = dict(self.peak)
        self.lock = threading.Lock()
        self.done = threading.Event()

    def sample(self):
        with self.lock:
            procs = processes()
            pids = tree(procs, self.server)
            self.now = {"tree": sum(map(rss_mb, pids)),
                        "live": sum(rss_mb(p) for p in pids if "--index-server" in procs.get(p, (0, []))[1])}
            self.peak = {k: max(v, self.now[k]) for k, v in self.peak.items()}
            for log in glob.glob(os.path.join(self.tmp, "kals*", "trace.log"))[:1]:
                try:
                    cur = open(log, errors="replace").read()
                except OSError:
                    continue
                cur = cur[:cur.rfind("\n") + 1]
                if cur.startswith(self.seen):
                    new = cur[len(self.seen):]
                else:
                    tail = self.seen[-400:]
                    at = cur.rfind(tail)
                    new = cur[at + len(tail):] if at >= 0 else cur
                self.text += new
                self.seen = cur

    def run(self):
        while not self.done.wait(0.2):
            self.sample()

    def restarts(self):
        return re.findall(r"^live worker (recycled .*|exited entry=.*|timed out entry=.*)$", self.text, re.M)


class Instructions:
    """instructions:u of the server's process tree: kals runs under
    `perf stat -I`, and a span's count is the sum of its intervals."""

    def __init__(self, kals, tmp, wanted=True):
        self.out = os.path.join(tmp, "perf.csv")
        self.exe, self.start, self.ok = kals, None, False
        if not wanted:
            return
        probe = ["perf", "stat", "-x,", "-e", "instructions:u", "-o", self.out, "--", "true"]
        try:
            subprocess.run(probe, check=True, capture_output=True, timeout=30)
            self.ok = re.search(r"^\d+,", open(self.out).read(), re.M) is not None
        except (OSError, subprocess.SubprocessError):
            pass
        if self.ok:
            self.exe = os.path.join(tmp, "kals-under-perf")
            with open(self.exe, "w") as f:
                f.write(f"#!/bin/sh\nexec perf stat -I 100 -x, -e instructions:u -o {shlex.quote(self.out)} "
                        f"-- {shlex.quote(kals)} \"$@\"\n")
            os.chmod(self.exe, 0o755)

    def server_pid(self, pid):
        """The server's, given the process the client started."""
        if not self.ok:
            return pid
        end = time.time() + 30
        while time.time() < end:
            kids = [k for k, v in processes().items() if v[0] == pid]
            if kids:
                return kids[0]
            time.sleep(0.01)
        raise RuntimeError("perf started no server")

    def span(self, t0, t1):
        """G instructions between two time.time() values."""
        if not self.ok:
            return NOT_MEASURED
        time.sleep(0.25)  # the interval holding t1 is written after it
        total = 0
        for line in open(self.out):
            cell = line.split(",")
            if len(cell) > 3 and cell[1].isdigit() and t0 - self.start < float(cell[0]) <= t1 - self.start + 0.1:
                total += int(cell[1])
        return round(total / 1e9, 2)


def spread(values):
    values = [v for v in values if v is not None and v != NOT_MEASURED]
    if not values:
        return NOT_MEASURED
    return {"median": round(statistics.median(values), 2), "worst": round(max(values), 2)}


def summary(rows):
    return {"n": len(rows), **{k: spread([r[k] for r in rows])
                               for k in ("first_ms", "drained_ms", "rechecked", "instructions_G")}}


def leaves(d, prefix=""):
    out = {}
    for k, v in d.items():
        if isinstance(v, dict):
            out.update(leaves(v, f"{prefix}{k}."))
        elif isinstance(v, (int, float)) or v == NOT_MEASURED:
            out[prefix + k] = v
    return out


def compare(before, after):
    a, b = (leaves(json.load(open(p))) for p in (before, after))
    print(f"{'':36} {'before':>14} {'after':>14} {'ratio':>7}")
    for k in list(a) + [k for k in b if k not in a]:
        x, y = a.get(k, "-"), b.get(k, "-")
        num = isinstance(x, (int, float)) and isinstance(y, (int, float)) and x
        ratio = f"{y / x:.2f}" if num else "-"
        print(f"{k:36} {x:>14} {y:>14} {ratio:>7}")
    return 0


def children_rss_mb(pid, needle):
    """Resident MB of the processes started by `pid` whose command line
    holds `needle`."""
    total = 0
    for p in os.listdir("/proc"):
        if not p.isdigit():
            continue
        try:
            stat = open(f"/proc/{p}/stat").read()
            ppid = int(stat.rsplit(")", 1)[1].split()[1])
            if ppid != pid:
                continue
            cmd = open(f"/proc/{p}/cmdline", "rb").read().decode(errors="replace")
            if needle not in cmd:
                continue
            for line in open(f"/proc/{p}/status"):
                if line.startswith("VmRSS:"):
                    total += int(line.split()[1]) // 1024
        except (OSError, ValueError, IndexError):
            pass
    return total


def installs(watch):
    """The `install` lines of the server's trace, each (worker timing,
    install total in us)."""
    watch.sample()
    out = []
    for l in watch.text.split("\n"):
        m = re.match(r"install .*total_us=(\d+) worker=(\{.*\})", l)
        if m:
            try:
                out.append((json.loads(m.group(2)), int(m.group(1))))
            except ValueError:
                out.append(({}, int(m.group(1))))
    return out


def split(watch, fg, seen):
    """`run / walk / write / install / rest` ms of the edit's foreground
    answer: the first install after the `seen` ones before the edit."""
    rows = []
    for _ in range(40):
        rows = installs(watch)
        if len(rows) > seen:
            break
        time.sleep(0.05)
    if len(rows) <= seen:
        return "", len(rows)
    w, inst = rows[seen]
    n = len(rows)
    run, walk, write = w.get("run_us", 0) / 1000, w.get("walk_us", 0) / 1000, w.get("write_us", 0) / 1000
    return (f", split: run {run:.0f} (walk {walk:.0f}, write {write:.0f}) install {inst / 1000:.0f}"
            f" rest {fg - run - inst / 1000:.0f} ms"), n


def analysed_after(c, start):
    return [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]


def edit(c, rel, version, text, timeout, entries=1):
    """One change; (fg ms, drain ms, the foreground answer, the last).
    With several `entries` over the file, drained is when all of them are."""
    start = len(c.notes)
    t0 = time.time()
    c.change(rel, version, text)
    fg = drain = None
    first = last = {}
    left = {}
    end = t0 + timeout
    while time.time() < end and drain is None:
        c.pump(0.005)
        for a in analysed_after(c, start):
            if a["revision"] < a["current"]:
                continue
            if fg is None:
                fg, first = (time.time() - t0) * 1000, a
            left[a["entry"]] = a.get("pending", 0)
            if len(left) >= entries and not any(left.values()):
                drain, last = (time.time() - t0) * 1000, a
    answers = analysed_after(c, start)
    # A drain's answers each count the files of their own step.
    last = dict(last, answers=len(answers), total=sum(a.get("rechecked", 0) for a in answers))
    return fg, drain, first, last


def preempt(c, core, leaf, version, wait, timeout):
    """An edit of `core`, and `wait` seconds into its drain one of `leaf`:
    ms from the second didChange to its file's results."""
    ctext = open(os.path.join(c.root, core)).read()
    ltext = open(os.path.join(c.root, leaf)).read()
    start = len(c.notes)
    c.change(core, version.setdefault(core, 1) + 1, ctext + "\n// preempt\n")
    version[core] += 1
    end = time.time() + timeout
    while time.time() < end and not analysed_after(c, start):
        c.pump(0.005)
    left = (analysed_after(c, start) or [{}])[-1].get("pending", 0)
    c.pump(wait)
    mid = (analysed_after(c, start) or [{}])[-1].get("pending", 0)
    mark = len(c.notes)
    t0 = time.time()
    c.change(leaf, version.setdefault(leaf, 1) + 1, ltext + "\n// preempt\n")
    version[leaf] += 1
    fg = None
    mine = {}
    while time.time() < end and fg is None:
        c.pump(0.005)
        for a in analysed_after(c, mark):
            if a["revision"] >= a["current"]:
                fg, mine = (time.time() - t0) * 1000, a
                break
    c.settle(timeout)
    print(f"  pre-empt: {core} queued {left}, {mid} left after {wait} s; then {leaf}: fg {fg:.0f} ms, "
          f"mode {mine.get('mode', 'run')}, pending {mine.get('pending', 0)}")


def measured_edit(c, watch, perf, rel, version, text, timeout, entries=1):
    """edit(), with what the --json figures need of it."""
    seen = len(installs(watch))
    version[rel] = version.get(rel, 1) + 1
    t0 = time.time()
    fg, drain, first, last = edit(c, rel, version[rel], text, timeout, entries)
    if drain is None:
        raise RuntimeError(f"{rel}: not drained in {timeout} s")
    row = {"first_ms": round(fg), "drained_ms": round(drain), "rechecked": last["total"],
           "instructions_G": perf.span(t0, t0 + drain / 1000), "mode": first.get("mode", "run")}
    return row, fg, drain, first, last, seen


def body_edit(text, needle, k):
    """`text` with the constant that ends `needle` set to k + 1."""
    if text.count(needle + "0\n") != 1:
        raise RuntimeError(f"--gen: {needle!r} is not one line of the file")
    return text.replace(needle + "0\n", f"{needle}{k + 1}\n")


def run(args, root, tmp):
    result = {}
    leaf = needle = None
    entries = 1
    if args.gen:
        leaf_name = gen_wide.generate(root, args.gen)[-1]
        leaf = leaf_name + ".k"
        needle = {leaf: "p.y = seed + ", "core/c0.k": "return (a * 31) + b + "}
        args.entry = args.entry or "main.k"
        args.file = args.file or [leaf, "core/c0.k"]
        if args.second_entry:
            # The same graph under a second entry: the worker's cost twice.
            shutil.copy(os.path.join(root, "main.k"), os.path.join(root, "second.k"))
            gen_wide.write_commands(root, ["main.k", "second.k"])
        result = {"files": args.gen, "edits": args.edits, "pause_s": args.pause, "live": args.live}

    kals = os.path.realpath(args.kals)
    perf = Instructions(kals, tmp, bool(args.json))
    perf.start = time.time()
    c = Client(perf.exe, root, env={"KALS_LIVE_CHECK": "1" if args.live else "0", "TMPDIR": tmp})
    server = perf.server_pid(c.p.pid)
    watch = Watch(server, tmp)
    watch.start()
    try:
        c.start({"liveCheck": args.live, "debounceMs": args.debounce, "syntaxDebounceMs": 0})
        t0 = time.time()
        c.open(args.entry)
        ok = c.settle(args.timeout)
        t1 = time.time()
        a = analysed_after(c, 0)
        needle_arg = "--index-server" if args.live else "--worker"
        print(f"{'live' if args.live else 'per-run'}: first check of {args.entry}: {t1 - t0:.1f} s, settled={ok}, "
              f"{a[-1] if a else None}, worker rss {children_rss_mb(server, needle_arg)} MB")
        watch.sample()
        result["first_check"] = {"seconds": round(t1 - t0, 1), "settled": ok,
                                 "instructions_G": perf.span(t0, t1), "live_rss_MB": watch.now["live"]}

        version, texts = {}, {}
        for rel in args.file:
            text = texts[rel] = c.open(rel)
            c.pump(1.0)
            # Opening may start a run (a file with no rows yet): let it land.
            # (a request on it is parked until its rows are there).
            c.request("textDocument/hover", c.at(rel, 0, 0), timeout=args.timeout)
            c.pump(0.5)
            rows = []
            for k in range(args.edits):
                changed = body_edit(text, needle[rel], k) if needle and rel in needle else text + f"\n// bench {k}\n"
                row, fg, drain, first, last, seen = measured_edit(c, watch, perf, rel, version, changed, args.timeout)
                rows.append(row)
                mode = first.get("mode", "run")
                sp, seen = split(watch, fg, seen)
                print(f"  {rel} edit {k}: fg {fg:.0f} ms, drained {drain:.0f} ms, mode {mode}"
                      f" ({first.get('why', '')}), rechecked {first.get('rechecked', '-')}"
                      f"{'' if last.get('rechecked') == first.get('rechecked') else ' then ' + str(last.get('rechecked', '-'))}"
                      f", pending after fg {first.get('pending', 0)}, {last.get('answers', 0)} answers"
                      f", worker rss {children_rss_mb(server, needle_arg)} MB{sp}")
                c.pump(args.pause)
            label = {leaf: "leaf", "core/c0.k": "core"}.get(rel, rel) if args.gen else rel
            result[label] = summary(rows)

        if args.preempt and args.file:
            c.open(args.preempt)
            c.request("textDocument/hover", c.at(args.preempt, 0, 0), timeout=args.timeout)
            preempt(c, args.file[-1], args.preempt, version, args.preempt_after, args.timeout)

        if args.rss_edits and args.file:
            rel = args.file[0]
            text = open(os.path.join(root, rel)).read()
            before = children_rss_mb(server, needle_arg)
            modes = {}
            for k in range(args.rss_edits):
                version[rel] = version.get(rel, 1) + 1
                fg, drain, first, last = edit(c, rel, version[rel], text + f"\n// rss {k}\n", args.timeout)
                modes[first.get("mode", "run")] = modes.get(first.get("mode", "run"), 0) + 1
                c.pump(0.05)
            after = children_rss_mb(server, needle_arg)
            print(f"  {rel}: {args.rss_edits} edits, worker rss {before} -> {after} MB, modes {modes}")

        if args.quiet:
            c.pump(args.quiet)
        watch.sample()
        result["restarts"] = {"count": len(watch.restarts()), "reasons": watch.restarts()}
        result["rss"] = {"peak_tree_MB": watch.peak["tree"], "settled_tree_MB": watch.now["tree"],
                         "peak_live_MB": watch.peak["live"], "settled_live_MB": watch.now["live"]}

        if args.gen and args.second_entry:
            t0 = time.time()
            c.open("second.k")
            ok = c.settle(args.timeout)
            t1 = time.time()
            entries = 2
            watch.sample()
            row = measured_edit(c, watch, perf, "core/c0.k", version,
                                body_edit(texts["core/c0.k"], needle["core/c0.k"], args.edits), args.timeout, entries)[0]
            result["second_entry"] = {"first_check_s": round(t1 - t0, 1), "settled": ok,
                                      "instructions_G": perf.span(t0, t1), "core_edit": row,
                                      "live_workers": len(live_workers(server)), "live_rss_MB": watch.now["live"]}

        if args.gen and args.kill_worker:
            before = len(watch.restarts())
            procs = processes()
            workers = [p for p in live_workers(server) if any(w.endswith("/" + args.entry) for w in procs[p][1])]
            if workers:
                os.kill(workers[0], signal.SIGKILL)
                c.pump(1.0)
                out = result["worker_kill"] = {}
                for k, name in enumerate(("edit_1", "edit_2")):
                    out[name] = measured_edit(c, watch, perf, leaf, version,
                                              body_edit(texts[leaf], needle[leaf], args.edits + k), args.timeout, entries)[0]
                watch.sample()
                out["restarts"] = watch.restarts()[before:]

        result["total_instructions_G"] = perf.span(perf.start, time.time())
        rc = c.stop()
    finally:
        watch.done.set()
        if c.p.poll() is None:
            c.p.kill()
    print("shutdown", rc)
    if args.json:
        with open(args.json, "w") as f:
            json.dump(result, f, indent=2)
            f.write("\n")
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("kals", nargs="?")
    ap.add_argument("workspace", nargs="?")
    ap.add_argument("--entry")
    ap.add_argument("--file", action="append", default=[])
    ap.add_argument("--edits", type=int, default=3)
    ap.add_argument("--live", dest="live", action="store_true", default=True)
    ap.add_argument("--no-live", dest="live", action="store_false")
    ap.add_argument("--rss-edits", type=int, default=0)
    ap.add_argument("--preempt", help="after the edits: edit the last --file, and this file while its importers drain")
    ap.add_argument("--preempt-after", type=float, default=1.0, help="seconds into the drain")
    ap.add_argument("--debounce", type=int, default=0, help="debounceMs (0: the edit alone is timed)")
    ap.add_argument("--timeout", type=int, default=900)
    ap.add_argument("--gen", type=int, default=0, help="make a project of this many files and use it")
    ap.add_argument("--json", help="write the run's figures here")
    ap.add_argument("--pause", type=float, default=0.3, help="idle seconds between edits")
    ap.add_argument("--quiet", type=float, default=0.0, help="idle seconds after the edits")
    ap.add_argument("--second-entry", action="store_true", help="--gen: open a second entry afterwards")
    ap.add_argument("--kill-worker", action="store_true", help="--gen: kill the live worker afterwards")
    ap.add_argument("--compare", nargs=2, metavar=("BEFORE", "AFTER"), help="print two --json files side by side")
    args = ap.parse_args(argv)
    if args.compare:
        return compare(*args.compare)
    if not args.kals or not (args.gen or (args.workspace and args.entry)):
        ap.error("give <kals> and either --gen N or <workspace> --entry REL")

    tmp = tempfile.mkdtemp(prefix="live-bench-")
    try:
        work = args.workspace or os.path.join(tmp, "project")
        os.makedirs(work, exist_ok=True)
        return run(args, os.path.realpath(work), tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
