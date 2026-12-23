"""How many runs a change starts, for the drivers here that count them. The
server's TMPDIR is a directory of the driver's own (`tmp`): its trace is there.
"""
import glob
import os
import time

MANY = 6


def runs(c):
    return sum(n["method"] == "$/kals/analysed" for n in c.notes)


def going(tmp):
    """Runs in flight, from the server's trace: a start is in it at once,
    where the end of a run is as far off as the machine is loaded."""
    n = 0
    for log in glob.glob(os.path.join(tmp, "kals*", "trace.log")):
        with open(log, errors="replace") as f:
            for line in f:
                n += line.startswith(("index start ", "live send "))
                n -= line.startswith(("index done ", "index dropped "))
    return n


def quiet(c, tmp, before, seconds=120):
    """Pumps until every run started has ended and none has started for two
    seconds, or until MANY have ended; how many ended since `before`."""
    end = time.time() + seconds
    c.settle()
    while time.time() < end and runs(c) - before < MANY:
        n = runs(c)
        c.pump(2)
        if runs(c) == n and not going(tmp):
            return str(n - before)
    return "%d and going on" % MANY if runs(c) - before >= MANY else "not settled"
