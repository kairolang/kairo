"""What happens to the files ktextract finds where it extracts.

Usage: overwrite.py <ktextract> <workdir>

Each case prints one PASS/FAIL line.
"""
import os
import shutil
import subprocess
import sys


def build_archive(entries):
    data = b""
    table = b""
    for name, blob in entries:
        table += b"%d\n" % len(name) + name + b"%d\n%d\n" % (len(data), len(blob))
        data += blob + b"\n"
    return data + table + b"%d\n%d\n" % (len(entries), len(data))


def put(path, text="orig", mode=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)
    if mode is not None:
        os.chmod(path, mode)


def get(path):
    with open(path) as f:
        return f.read()


def bits(path):
    return os.stat(path).st_mode & 0o7777


def snapshot():
    found = []
    for folder, _, files in os.walk("dest"):
        for n in files:
            p = os.path.join(folder, n)
            found.append((p, get(p), bits(p)))
    return sorted(found)


def extract(tool, entries):
    with open("a.ktar", "wb") as f:
        f.write(build_archive(entries))
    return subprocess.run([tool, "a.ktar", "dest"], capture_output=True, text=True)


def case(work, label, check):
    os.makedirs(os.path.join(work, label))
    os.chdir(os.path.join(work, label))
    try:
        problem = check()
    except OSError as e:
        problem = str(e)
    print("FAIL %s: %s" % (label, problem) if problem else "PASS " + label)


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    os.umask(0o022)

    def hard_link():
        put("outside/o")
        os.makedirs("dest/d")
        os.link("outside/o", "dest/d/f")
        p = extract(tool, [(b"d/f", b"new")])
        if p.returncode or get("dest/d/f") != "new":
            return "exit %d %s" % (p.returncode, p.stdout)
        if get("outside/o") != "orig":
            return "the file outside now holds %r" % get("outside/o")

    def permission_bits():
        was = {"run": 0o755, "setuid": 0o4755, "readonly": 0o444, "private": 0o600}
        for name, mode in was.items():
            put("dest/" + name, mode=mode)
        p = extract(tool, [(n.encode(), b"new") for n in list(was) + ["fresh"]])
        if p.returncode:
            return "exit %d %s" % (p.returncode, p.stdout)
        want = {"run": 0o755, "setuid": 0o755, "readonly": 0o444, "private": 0o600, "fresh": 0o644}
        for name, mode in want.items():
            if get("dest/" + name) != "new" or bits("dest/" + name) != mode:
                return "%s is %o holding %r" % (name, bits("dest/" + name), get("dest/" + name))

    def long_name():
        name = "n" * 255
        for text in ("one", "two"):
            p = extract(tool, [(name.encode(), text.encode())])
            if p.returncode or get("dest/" + name) != text:
                return "exit %d %s" % (p.returncode, p.stdout[-200:])

    def entries_like_temporaries():
        # entries, and a file a killed run left, that look like the tool's own names
        put("dest/f", "old")
        put("dest/.KTEXTRACT-7", "left over")
        names = [".KTEXTRACT-1", ".KTEXTRACT-0", ".KTEXTRACT-11111111111111111111", "f"]
        p = extract(tool, [(n.encode(), ("bytes of " + n).encode()) for n in names])
        if p.returncode:
            return "exit %d %s" % (p.returncode, p.stdout)
        got = {n: get("dest/" + n) for n in os.listdir("dest")}
        want = {n: "bytes of " + n for n in names}
        want[".KTEXTRACT-7"] = "left over"
        if got != want:
            return repr(got)

    def leftovers():
        # what many killed runs leave, of either form: none of it is in the way
        stale = [".KTEXTRACT-%d" % i for i in range(100)] + [".KTEXTRACT-18000000000000000000"]
        for n in stale:
            put("dest/" + n, "left over")
        put("dest/f", "old")
        p = extract(tool, [(b"f", b"new")])
        if p.returncode or get("dest/f") != "new":
            return "exit %d %s" % (p.returncode, p.stdout)
        if sorted(os.listdir("dest")) != sorted(stale + ["f"]) or any(get("dest/" + n) != "left over" for n in stale):
            return "the leftovers changed: %d files" % len(os.listdir("dest"))

    def twice():
        entries = [(b"d/f", b"one"), (b"g", b""), (b"d/f", b"last")]
        first = extract(tool, entries)
        before = snapshot()
        second = extract(tool, entries)
        if first.returncode or second.returncode or first.stdout != second.stdout or before != snapshot():
            return "%d %d %r %r" % (first.returncode, second.returncode, before, snapshot())
        if [(path, text) for path, text, _ in before] != [("dest/d/f", "last"), ("dest/g", "")]:
            return repr(before)

    for check in (hard_link, permission_bits, long_name, entries_like_temporaries, leftovers, twice):
        case(work, check.__name__, check)
    return 0


sys.exit(main())
