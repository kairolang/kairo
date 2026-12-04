"""Compile a Kairo file importing a C header while another thread replaces
the header between a long and a short version, many times over.

clang and the compiler each read the header on their own; a replace
between two reads hands them different bytes. Each run must succeed, report
the change (I102F, or clang's own check that a precompiled header's inputs
are unchanged) or, in `err` mode, report the header's own error; a signal
or an internal compiler error fails the test.

Modes:
  plain  the long version declares 3000 functions; --type-check-only.
  err    as plain, plus a clang error at the end of the long version, so
         clang's diagnostic is located near its end; --type-check-only.
  build  the long version ends in a deprecated function the program calls,
         and the program is compiled (-c): codegen's warning has a note at
         that function, read from the header again after the type check.

usage: header_rewrite_stress.py <scratch dir> <runs> <mode> -- <kairo command...>
"""

import os
import subprocess
import sys
import threading

scratch, runs, mode, cmd = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[5:]
os.makedirs(scratch, exist_ok=True)
hdr = os.path.join(scratch, "h.h")
main = os.path.join(scratch, "main.k")

many = "".join(f"static inline int f{i}(void) {{ return {i}; }}\n" for i in range(3000))
called = "f0"
if mode == "plain":
    long_text = many
    short_text = "static inline int f0(void) { return 0; }\n"
elif mode == "err":
    long_text = many + "int bad = ;\n"
    short_text = "static inline int f0(void) { return 0; }\n"
elif mode == "build":
    old = '__attribute__((deprecated("use f0"))) static inline int old(void) { return 0; }\n'
    long_text = many + old
    short_text = old
    called = "old"
else:
    sys.exit(f"unknown mode {mode}")

with open(hdr, "w") as f:
    f.write(long_text)
with open(main, "w") as f:
    f.write(f'ffi "c" import "h.h"\n\nfn main() -> i32 {{\n    return {called}()\n}}\n')

if mode == "build":
    argv = cmd + [main, "-I", scratch, "-c", "-o", os.path.join(scratch, "main.o")]
else:
    argv = cmd + [main, "-I", scratch, "--type-check-only"]


def run():
    p = subprocess.run(argv, capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


def acceptable(code, out):
    if code < 0 or "Internal Compiler Error" in out:
        return False
    if code == 0:
        return True
    # the rewrite reported (I102F, or in build mode clang's check of the
    # codegen PCH's inputs), or (err) the long version's own error
    reported = (
        "I102F" in out
        or (mode == "build" and "has been modified since the precompiled header" in out)
        or (mode == "err" and "h.h" in out)
    )
    return code == 1 and reported


# The header held still. err: clang's error, in the header; else clean.
code, out = run()
if mode == "err":
    print(f"still: exit={code} header-error={'yes' if 'h.h' in out else 'no'}")
else:
    print(f"still: exit={code}")
    sys.stdout.write(out)

stop = threading.Event()


def flip():
    i = 0
    tmp = hdr + ".tmp"
    while not stop.is_set():
        with open(tmp, "w") as f:
            f.write(short_text if i % 2 == 0 else long_text)
        os.replace(tmp, hdr)  # atomic: a reader sees one whole version
        i += 1
        stop.wait(0.002)


t = threading.Thread(target=flip)
t.start()
bad = 0
changed = 0
for r in range(runs):
    code, out = run()
    if "I102F" in out:
        changed += 1
    if not acceptable(code, out):
        bad += 1
        print(f"run {r}: exit={code}")
        sys.stdout.write(out[-2000:])
        break
stop.set()
t.join()
print(f"rewritten: runs={runs} bad={bad}")
print(f"(runs that reported the change: {changed})", file=sys.stderr)
