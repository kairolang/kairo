"""The time limit of a QEMU run, shared by the runners under Tests/.

`--timeout N` is N seconds of QEMU's own processor time (user and system, every thread), so a busy host does not
fail a run that is making progress, and ten times N on the clock, which catches a guest that halts and so uses no
processor time. The processor limit is the shell's `ulimit -t`, which exec hands on to QEMU. A host without a POSIX
shell (Windows) has the clock limit alone.
"""

import math
import os
import signal
import subprocess
import threading
import time

CLOCK_FACTOR = 10


def clock(seconds):
    """The limit on the clock that goes with `--timeout seconds`."""
    return seconds * CLOCK_FACTOR


class Run:
    """`cmd` started under the limit. `p` is its Popen; `finish()` reaps it and says which limit stopped it."""

    def __init__(self, cmd, seconds, **popen):
        self.seconds, self.expired = seconds, False
        self.posix = os.name == "posix"
        if self.posix:
            cmd = ["/bin/sh", "-c", 'ulimit -t "$0"; exec "$@"', str(math.ceil(seconds))] + list(cmd)
        self.before, self.start = os.times(), time.monotonic()
        self.p = subprocess.Popen(cmd, **popen)
        self.timer = threading.Timer(clock(seconds), self._expire)
        self.timer.daemon = True
        self.timer.start()

    def _expire(self):
        if self.p.poll() is None:
            self.expired = True
            self.p.kill()

    def finish(self):
        """None when no limit stopped the run, else the message naming the limit."""
        self.p.wait()
        self.timer.cancel()
        now, wall = os.times(), time.monotonic() - self.start
        cpu = now.children_user + now.children_system - self.before.children_user - self.before.children_system
        # the kernel sends SIGKILL or SIGXCPU; the second of slack is the accounting's rounding
        out_of_cpu = (self.posix and not self.expired
                      and self.p.returncode in (-signal.SIGKILL, -signal.SIGXCPU) and cpu >= self.seconds - 1)
        if not (self.expired or out_of_cpu):
            return None
        used = "%.1f s of processor time (limit %g s)" % (cpu, self.seconds) if self.posix \
            else "processor time not limited on this host"
        return "timed out on %s: %s, %.1f s on the clock (limit %g s)" % (
            "the clock" if self.expired else "processor time", used, wall, clock(self.seconds))
