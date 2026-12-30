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
    """Entries with a run in flight, from the server's trace: a start is in it
    at once, where the end of a run is as far off as the machine is loaded. The
    end of an entry's last start counts: a live worker ends one request more than
    once while importers are queued, and never one that a newer replaced."""
    n = 0
    for log in glob.glob(os.path.join(tmp, "kals*", "trace.log")):
        last = {}
        with open(log, errors="replace") as f:
            text = f.read()
        if not text.endswith("\n"):
            return 1  # the server writes the whole file anew: caught halfway, it says nothing
        for line in text.split("\n"):
            at = dict(w.split("=", 1) for w in line.split() if "=" in w)
            entry, rev = at.get("entry"), at.get("rev")
            if line.startswith(("index start ", "live send ")):
                last[entry] = rev
            elif line.startswith(("index done ", "index dropped entry=")) and last.get(entry) == rev:
                last.pop(entry, None)
            elif line.startswith("entry retired "):
                last.pop(line.split(" ", 2)[2].strip(), None)
        n += len(last)
    return n


def queued(c):
    """Files a live worker has still to check behind its last answers."""
    last = {n["params"]["entry"]: n["params"].get("pending", 0) for n in c.notes if n["method"] == "$/kals/analysed"}
    return sum(last.values())


def quiet(c, tmp, before, seconds=120, many=MANY):
    """Pumps until every run started has ended and none has started for two
    seconds, or until `many` have ended; how many ended since `before`. A live
    worker ends one request in several parts, so where workers run beside the entry
    that is counted, `many` has to leave room for theirs."""
    end = time.time() + seconds
    c.settle()
    while time.time() < end and runs(c) - before < many:
        n = runs(c)
        c.pump(2)
        if runs(c) == n and not going(tmp) and not queued(c):
            return str(n - before)
    return "%d and going on" % many if runs(c) - before >= many else "not settled"
