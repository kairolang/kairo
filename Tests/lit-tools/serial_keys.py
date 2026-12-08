"""Typing on QEMU's serial port, for qemu_boot.py and qemu_kernel.py: `--send MARK KEYS` types KEYS once MARK has
appeared in the output, each --send waiting for its own MARK, in order. KEYS takes Python escapes (\\r, \\x1b, \\x7f).
The firmware or the program reads the serial port as a keyboard; under -nographic "\\x01c" switches QEMU's console
to its monitor and back, so "\\x01csendkey a\\n\\x01c" presses a key on the emulated PS/2 keyboard."""

import codecs
import time


def take(a, rest, sends):
    """Consumes a `--send MARK KEYS` at `a`; False when `a` is some other argument."""
    if a != "--send":
        return False
    sends.append((rest.pop(0).encode(), codecs.decode(rest.pop(0), "unicode_escape").encode("latin-1")))
    return True


def pump(p, out, sends):
    """Types the next KEYS once its MARK is in `out`; one key at a time, as the firmware's serial input buffer is
    small."""
    if sends and sends[0][0] in out:
        for k in sends.pop(0)[1]:
            p.stdin.write(bytes([k]))
            p.stdin.flush()
            time.sleep(0.05)
