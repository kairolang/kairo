"""Driver for live_restart_budget.k: the live worker is killed again and
again; what analyses the next edit is read from `$/kals/analysed`, which has
a `mode` from a live worker and none from a process per run.

    python3 live_restart_budget.py <Analyzer/Dev> <kals>
"""
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, sys.argv[1])
from lsp_client import Client  # noqa: E402

FORGIVE_S = 8
TEXT = "fn main() -> i32 {\n    return %d\n}\n"


def analysed(c, start):
    return [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]


def workers(c):
    out = subprocess.run(["pgrep", "-P", str(c.p.pid), "-f", "index-server"], capture_output=True, text=True).stdout
    return [int(p) for p in out.split()]


def until(c, pred, seconds=60):
    end = time.time() + seconds
    while time.time() < end and not pred():
        c.pump(0.05)
    return pred()


def kill(c):
    """Kills the worker, if there is one, and waits for the run of a process
    that follows."""
    if not until(c, lambda: workers(c), 10):
        return
    start = len(c.notes)
    for w in workers(c):
        os.kill(w, signal.SIGKILL)
    until(c, lambda: any("mode" not in a for a in analysed(c, start)))


version = 1


def change(c):
    global version
    version += 1
    c.change("main.k", version, TEXT % version)


def how(c):
    """Edits, and says what analysed the edit."""
    start = len(c.notes)
    change(c)
    c.settle()
    return "live" if "mode" in analysed(c, start)[-1] else "process"


root = os.path.realpath(tempfile.mkdtemp(prefix="kals-budget-"))
try:
    for name, text in {"main.k": TEXT % 1,
                       "kairo_compile.json": '{ "version": 1, "entries": [ { "entry": "main.k", "args": [] } ] }\n'}.items():
        with open(os.path.join(root, name), "w") as f:
            f.write(text)
    c = Client(sys.argv[2], root, env={"KALS_LIVE_CHECK": "1",
                                       "KALS_DEBUG_RESTART_FORGIVE_MS": str(FORGIVE_S * 1000)})
    c.start(options={"debounceMs": 0})
    c.open("main.k")
    c.settle()
    print("first:", "live" if "mode" in analysed(c, 0)[-1] else "process")
    # A worker that has only just started is killed, so that the deaths come
    # well within the quiet time on a loaded machine too.
    for k in range(1, 4):
        kill(c)
        change(c)
        print("after death %d: %s" % (k, "a new worker" if until(c, lambda: workers(c), 20) else "none"))
    kill(c)
    print("after death 4:", how(c))
    c.pump(FORGIVE_S + 0.5)
    print("after the quiet time:", how(c))
    kill(c)
    print("after death 5:", how(c))
    print("clean shutdown:", "yes" if c.stop() == 0 else "no")
finally:
    shutil.rmtree(root, ignore_errors=True)
