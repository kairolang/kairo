"""What ktextract does with a destination that already holds things.

Usage: link_confinement.py <ktextract> <workdir>

Each case prints one PASS/FAIL line. A refused case must leave every file as
it was, inside the destination and out.
"""
import os
import resource
import shutil
import subprocess
import sys

OUTSIDE = "resolves outside the destination"
LINK = "path passes through a symbolic link"


def build_archive(entries):
    data = b""
    table = b""
    for name, blob in entries:
        table += b"%d\n" % len(name) + name + b"%d\n%d\n" % (len(data), len(blob))
        data += blob + b"\n"
    return data + table + b"%d\n%d\n" % (len(entries), len(data))


def put(path, text="orig"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def get(path):
    with open(path) as f:
        return f.read()


def link(target, path):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    os.symlink(target, path)


def run(tool, case, entries, preexec=None):
    with open("a.ktar", "wb") as f:
        f.write(build_archive(entries))
    return subprocess.run([tool, "a.ktar", "dest"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, preexec_fn=preexec)


def few_handles():
    resource.setrlimit(resource.RLIMIT_NOFILE, (32, 32))


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    one = [(b"d/f", b"new")]

    # label, setup, expected message, files that must still read "orig"
    refused = [
        ("mid_outside", lambda: (os.makedirs("outside"), link("../outside", "dest/d")), OUTSIDE, []),
        ("mid_dangling", lambda: link("nowhere", "dest/d"), LINK, []),
        ("mid_inside", lambda: (put("dest/r/f"), link("r", "dest/d")), LINK, ["dest/r/f"]),
        ("last_outside", lambda: (put("outside/o"), link("../../outside/o", "dest/d/f")), OUTSIDE, ["outside/o"]),
        ("last_dangling", lambda: link("../o", "dest/d/f"), LINK, []),
        ("last_inside", lambda: (put("dest/o"), link("../o", "dest/d/f")), LINK, ["dest/o"]),
        ("file_for_dir", lambda: put("dest/d"), "cannot create directory for 'd/f'", ["dest/d"]),
        ("dir_for_file", lambda: os.makedirs("dest/d/f"), "cannot create 'dest/d/f'", []),
    ]
    for label, setup, message, kept in refused:
        os.makedirs(os.path.join(work, label))
        os.chdir(os.path.join(work, label))
        setup()
        p = run(tool, label, one)
        problems = []
        if p.returncode != 1:
            problems.append("exit %d" % p.returncode)
        if message not in p.stdout:
            problems.append("no '%s' in: %s" % (message, p.stdout.strip()))
        problems += ["changed " + x for x in kept if get(x) != "orig"]
        if any(os.path.exists(x) and x not in kept for x in ("outside/f", "dest/nowhere", "dest/o")):
            problems.append("wrote through a link")
        print("FAIL %s: %s" % (label, "; ".join(problems)) if problems else "PASS " + label)

    os.makedirs(os.path.join(work, "existing"))
    os.chdir(os.path.join(work, "existing"))
    put("dest/d/e/old", "a longer text than the new one")
    os.chmod("dest/d/e/old", 0o741)
    p = run(tool, "existing", [(b"d/e/old", b"new"), (b"./d/./g", b"dot"), (b"empty", b"")])
    ok = (p.returncode == 0 and get("dest/d/e/old") == "new" and get("dest/d/g") == "dot"
          and get("dest/empty") == "" and os.stat("dest/d/e/old").st_mode & 0o777 == 0o741)
    print("PASS existing" if ok else "FAIL existing: %d %s" % (p.returncode, p.stdout))

    # The destination is the caller's path, so a link in it is followed.
    os.makedirs(os.path.join(work, "linked_destination"))
    os.chdir(os.path.join(work, "linked_destination"))
    os.makedirs("real")
    link("real", "dest")
    p = run(tool, "linked_destination", one)
    ok = p.returncode == 0 and get("real/d/f") == "new"
    print("PASS linked_destination" if ok else "FAIL linked_destination: %d %s" % (p.returncode, p.stdout))

    # One directory handle is open at a time, however deep or many the entries.
    os.makedirs(os.path.join(work, "deep"))
    os.chdir(os.path.join(work, "deep"))
    entries = [(b"a/" * 200 + b"f", b"deep")] + [(b"m%d/n/o/f" % i, b"x") for i in range(64)]
    p = run(tool, "deep", entries, few_handles)
    ok = p.returncode == 0 and get("dest/" + "a/" * 200 + "f") == "deep" and get("dest/m63/n/o/f") == "x"
    print("PASS deep" if ok else "FAIL deep: %d %s" % (p.returncode, p.stdout[-300:]))
    return 0


sys.exit(main())
