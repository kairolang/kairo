"""What each entry has still to check after an edit, from the server's
`$/kals/analysed`, for the drivers here that ask in the middle of a check."""
import os
import time

LIMIT = 120  # seconds a wait may take before the session goes on without it


def last(c, entry, start):
    """What the server said last of `entry`, of the notes from `start` on."""
    said = [n["params"] for n in c.notes[start:] if n["method"] == "$/kals/analysed"]
    return ([p for p in said if os.path.basename(p["entry"]) == entry] or [None])[-1]


def answered(c, entry, start):
    """The edited file is checked; the others may wait."""
    p = last(c, entry, start)
    return p is not None and p["revision"] >= p["current"]


def checked(c, entry, start):
    return answered(c, entry, start) and last(c, entry, start).get("pending", 0) == 0


def wait(c, done, seconds=LIMIT):
    end = time.time() + seconds
    while not done() and time.time() < end:
        c.pump(0.02)


def edit(c, rel, version, text):
    """Sends an edit; where in the notes what is said of it starts."""
    c.change(rel, version, text)
    c.barrier(LIMIT)
    return len(c.notes)
