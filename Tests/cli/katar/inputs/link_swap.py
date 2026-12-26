"""A link put into the destination while ktextract is extracting an entry.

Usage: link_swap.py <ktextract> <workdir>

The entry d/f is large, so reading it leaves ktextract busy for long after it
has made and checked d. In that time:
  directory: d is renamed away and a link to outside takes its place;
  file: a link to a file outside is planted as d/f.
Nothing outside the destination may change. A round counts only when the swap
landed before the file was made; each shape needs ROUNDS of them.
"""
import os
import shutil
import subprocess
import sys
import time

SIZE = 64 << 20
ROUNDS = 3
TRIES = 30
DELAY = 0.003


def write_archive(path):
    # the data section is a hole, so the archive costs no disk
    with open(path, "wb") as f:
        f.seek(SIZE)
        f.write(b"\n3\nd/f0\n%d\n1\n%d\n" % (SIZE, SIZE + 1))


def attempt(tool, shape):
    shutil.rmtree("dest", ignore_errors=True)
    shutil.rmtree("outside", ignore_errors=True)
    os.makedirs("outside")
    with open("outside/victim", "w") as f:
        f.write("orig")
    p = subprocess.Popen([tool, "a.ktar", "dest"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    while not os.path.isdir("dest/d") and p.poll() is None:
        pass
    time.sleep(DELAY)
    landed = False
    try:
        if shape == "directory":
            os.rename("dest/d", "dest/moved")
            os.symlink("../outside", "dest/d")
            landed = not os.path.exists("dest/moved/f") and not os.path.exists("outside/f")
        else:
            os.symlink("../../outside/victim", "dest/d/f")
            landed = True
    except OSError:
        pass
    out = p.communicate()[0]
    with open("outside/victim") as f:
        escaped = f.read() != "orig" or os.path.exists("outside/f")
    if escaped:
        return "escaped"
    if not landed:
        return "late"
    if shape == "directory":
        # the write goes on into the directory that was opened
        ok = p.returncode == 0 and os.path.getsize("dest/moved/f") == SIZE
    else:
        ok = p.returncode == 1 and "refusing unsafe entry 'd/f'" in out
    return "held" if ok else "exit %d: %s" % (p.returncode, out.strip())


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    os.chdir(work)
    write_archive("a.ktar")
    for shape in ("directory", "file"):
        held, result = 0, "no tries"
        for _ in range(TRIES):
            result = attempt(tool, shape)
            held += result == "held"
            if held == ROUNDS or result not in ("held", "late"):
                break
        print("PASS " + shape if held == ROUNDS else "FAIL %s: %d rounds, last: %s" % (shape, held, result))
    shutil.rmtree("dest", ignore_errors=True)
    os.remove("a.ktar")
    return 0


sys.exit(main())
