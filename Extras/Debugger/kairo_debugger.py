#!/usr/bin/env python3
"""kairo-lldb / kairo-gdb: the system lldb or gdb with the Kairo formatters loaded.

    kairo-lldb [lldb arguments...]
    kairo-gdb  [gdb arguments...]

Every argument goes to the debugger unchanged. The debugger is $LLDB / $GDB
when set, else the first `lldb` / `gdb` on PATH that runs. The formatters are
lib/debugger/kairo_lldb.py and kairo_gdb.py of the toolchain this file is
installed in.

The toolchain stages this file as bin/kairo-lldb and bin/kairo-gdb (plus
.cmd shims on Windows); the name it runs under picks the debugger. Run
directly, the first argument does: `kairo_debugger.py lldb ...`.
"""

import os
import signal
import subprocess
import sys
from pathlib import Path

DEBUGGERS = {
    # name: (environment override, formatter module)
    "lldb": ("LLDB", "kairo_lldb.py"),
    "gdb": ("GDB", "kairo_gdb.py"),
}


def die(msg):
    sys.stderr.write("%s: %s\n" % (Path(sys.argv[0]).name, msg))
    sys.exit(127)


def debugger_name(argv):
    """(debugger, its arguments) from the name this file runs under, or the
    name of the file a symlink to it points at."""
    for path in (argv[0], os.path.realpath(argv[0])):
        stem = Path(path).name.lower()
        for ext in (".py", ".exe", ".cmd"):
            if stem.endswith(ext):
                stem = stem[:-len(ext)]
        for name in DEBUGGERS:
            if stem == "kairo-" + name:
                return name, argv[1:]
    if len(argv) > 1 and argv[1] in DEBUGGERS:
        return argv[1], argv[2:]
    die("run as kairo-lldb or kairo-gdb, or name the debugger: %s lldb|gdb [args...]" % argv[0])


def runs(exe):
    try:
        r = subprocess.run([exe, "--version"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                           stderr=subprocess.DEVNULL, timeout=20)
        return r.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def find_debugger(name):
    """The debugger to run: its environment override, else the first on PATH that runs.
    A broken install earlier on PATH (a missing shared library) is passed over."""
    env, _ = DEBUGGERS[name]
    given = os.environ.get(env)
    if given:
        return given
    exe = name + (".exe" if os.name == "nt" else "")
    seen = set()
    for d in os.environ.get("PATH", "").split(os.pathsep):
        p = os.path.join(d, exe)
        if not os.path.isfile(p) or not os.access(p, os.X_OK):
            continue
        real = os.path.realpath(p)
        if real in seen:
            continue
        seen.add(real)
        if runs(p):
            return p
    return None


def module_dir(module):
    """The directory holding the formatter `module`: lib/debugger beside this
    file's bin/, through a symlink to it or not, else this file's own directory
    (a source checkout)."""
    here = Path(os.path.abspath(sys.argv[0])).parent
    real = Path(os.path.realpath(__file__)).parent
    for base in (here, real):
        cand = base.parent / "lib" / "debugger"
        if (cand / module).is_file():
            return cand
    if (real / module).is_file():
        return real
    return None


def command_line(name, exe, mod_path, args):
    path = mod_path.as_posix()
    if name == "lldb":
        return [exe, "-O", 'command script import "%s"' % path] + args
    return [exe, "-iex", "source %s" % path] + args


def main(argv):
    name, args = debugger_name(argv)
    _, module = DEBUGGERS[name]
    mdir = module_dir(module)
    if mdir is None:
        die("cannot find %s: expected it in lib/debugger/ of the toolchain" % module)
    exe = find_debugger(name)
    if exe is None:
        die("no working %s found on PATH; set %s to its path" % (name, DEBUGGERS[name][0]))
    cmd = command_line(name, exe, mdir / module, args)
    # $LLDB / $GDB is taken as given, so a wrong path only shows up here
    try:
        if os.name == "nt":
            # no exec on Windows: wait, and leave Ctrl-C to the debugger
            signal.signal(signal.SIGINT, signal.SIG_IGN)
            sys.exit(subprocess.call(cmd))
        os.execvp(exe, cmd)
    except OSError as e:
        die("cannot run %s '%s': %s" % (name, exe, e.strerror or e))


if __name__ == "__main__":
    main(sys.argv)
