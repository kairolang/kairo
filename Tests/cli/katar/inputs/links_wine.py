"""ktextract.exe under Wine, into a destination that holds Windows links.

Usage: links_wine.py <dir with links.exe and ktextract.exe> <wine command...>

Each case prints one PASS/FAIL line.
"""
import os
import subprocess
import sys

NAMES = {
    "out/f": "refused", "in/f": "refused", "gone/f": "refused",
    "l/out": "refused", "l/in": "refused",
    "real/f": "written", "new/f": "written",
}


def snapshot():
    found = {}
    for folder, _, files in os.walk("."):
        for n in files:
            with open(os.path.join(folder, n)) as f:
                found[os.path.relpath(os.path.join(folder, n))] = f.read()
    return found


def problem(tools, wine, name):
    for folder in ("outside", "dest/real", "dest/l"):
        os.makedirs(folder)
    for path in ("outside/f", "dest/real/f"):
        with open(path, "w") as f:
            f.write("orig")
    made = subprocess.run(wine + [os.path.join(tools, "links.exe")], capture_output=True, text=True)
    if made.returncode:
        return made.stdout + made.stderr[-300:]
    want = snapshot()
    archive = "%d\n%s0\n3\n1\n4\n" % (len(name), name)
    with open("a.ktar", "wb") as f:
        f.write(("new\n" + archive).encode())
    p = subprocess.run(wine + [os.path.join(tools, "ktextract.exe"), "a.ktar", "dest"],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    os.remove("a.ktar")
    if NAMES[name] == "written":
        want[os.path.join("dest", name)] = "new"
        good = p.returncode == 0
    else:
        good = p.returncode == 1 and "path passes through a symbolic link" in p.stdout
    if not good or snapshot() != want:
        return "exit %d %s %r" % (p.returncode, p.stdout, snapshot())


def main():
    tools, wine = os.path.abspath(sys.argv[1]), sys.argv[2:]
    for name in NAMES:
        work = os.path.join(tools, "work", name.replace("/", "_"))
        os.makedirs(work)
        os.chdir(work)
        why = problem(tools, wine, name)
        print("FAIL %s: %s" % (name, why) if why else "PASS " + name)


main()
