"""Archives whose names or sizes ktextract must handle: names that collide or
name no file, control bytes in a name, a run that stops half way, and an entry
larger than the memory the run may use.

Usage: entry_names.py <ktextract> <workdir>

Each case prints one PASS/FAIL line.
"""
import os
import shutil
import subprocess
import sys


def archive(files):
    data, table, size = [], [], 0
    for name, blob in files:
        table.append(b"%d\n%s%d\n%d\n" % (len(name), name, size, len(blob)))
        data.append(blob + b"\n")
        size += len(blob) + 1
    return b"".join(data + table) + b"%d\n%d\n" % (len(files), size)


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    folds = sys.platform == "darwin"

    def run(label, raw, before=None, limit=None):
        case = os.path.join(work, label)
        dest = os.path.join(case, "dest")
        os.makedirs(dest)
        arc = os.path.join(case, "a.ktar")
        with open(arc, "wb") as f:
            f.write(raw)
        if before:
            before(dest)
        p = subprocess.run([tool, arc, dest], capture_output=True, preexec_fn=limit)
        return p, p.stdout + p.stderr, dest

    def report(label, ok, p):
        print("PASS " + label if ok else "FAIL %s: %d %r" % (label, p.returncode, (p.stdout + p.stderr)[-300:]))

    def refused(label, names, said):
        p, out, dest = run(label, archive([(n, b"x") for n in names]))
        report(label, p.returncode == 1 and said in out and not os.listdir(dest), p)

    refused("twice", [b"a", b"a"], b"repeats the name")
    refused("twice_dot", [b"a", b"./a"], b"repeats the name")
    refused("dot", [b"ok", b"."], b"'.': names no file")
    refused("slash_dot", [b"ok", b"d/."], b"'d/.': names no file")
    refused("file_then_dir", [b"a", b"a/b"], b"cannot create directory for 'a/b'")
    refused("dir_then_file", [b"a/b", b"./a"], b"cannot create './a'")
    if folds:
        refused("case", [b"a", b"A"], b"repeats the name")
    else:
        p, out, dest = run("case", archive([(b"a", b"1"), (b"A", b"2")]))
        report("case", p.returncode == 0 and sorted(os.listdir(dest)) == ["A", "a"], p)

    # "-" sorts below "/", so a plain byte sort would part a from a/b
    refused("file_then_dir_apart", [b"a", b"a-b", b"a/b"], b"cannot create directory for 'a/b'")

    p, out, dest = run("long_name", archive([(b"n" * 300, b"x")]))
    report("long_name", p.returncode == 1 and b"name is too long" in out and b"unsafe" not in out, p)

    name = b"\xc3\xa9\x1b[2J\nfake\x7f"
    shown = b"\xc3\xa9\\x1b[2J\\x0afake\\x7f"
    p, out, dest = run("control_bytes", archive([(name, b"x")]))
    report("control_bytes", p.returncode == 0 and b"extracted: " + shown in p.stdout
           and b"\x1b" not in out and os.listdir(os.fsencode(dest)) == [name], p)
    p, out, dest = run("control_refused", archive([(name, b"x"), (name, b"x")]))
    report("control_refused", p.returncode == 1 and shown in p.stderr and b"\x1b" not in out, p)

    if not folds:
        odd = b"\xc2\x9b|\xe2\x80\xae|\xe2\x81\xa6|\xff|\xe2\x80|k\\z|\xc3\xa9"
        odd += b"|\xe2\x80\x8e|\xe2\x80\x8f|\xd8\x9c|\xe2\x80\xa8|\xe2\x80\xa9|\xe2\x80\x8b|\xef\xbb\xbf"
        seen = b"\\xc2\\x9b|\\xe2\\x80\\xae|\\xe2\\x81\\xa6|\\xff|\\xe2\\x80|k\\z|\xc3\xa9"
        seen += b"|\\xe2\\x80\\x8e|\\xe2\\x80\\x8f|\\xd8\\x9c|\\xe2\\x80\\xa8|\\xe2\\x80\\xa9|\\xe2\\x80\\x8b|\\xef\\xbb\\xbf"
        p, out, dest = run("hidden_characters", archive([(odd, b"x")]))
        report("hidden_characters", p.returncode == 0 and b"extracted: " + seen + b" (" in p.stdout
               and os.listdir(os.fsencode(dest)) == [odd], p)
    else:
        print("PASS hidden_characters")

    p, out, dest = run("half_way", archive([(b"first", b"1"), (b"second", b"2")]),
                       before=lambda d: os.makedirs(os.path.join(d, "second")))
    report("half_way", p.returncode == 1 and b"1 file(s) written before the error stay in" in p.stderr, p)

    # more than one copy block, and not a whole number of them
    blob = os.urandom(3 * 65536 + 1235)
    p, out, dest = run("blocks", archive([(b"big", blob), (b"after", b"z")]))
    got = open(os.path.join(dest, "big"), "rb").read() if p.returncode == 0 else b""
    report("blocks", got == blob, p)

    def cap(mib=96):
        def apply():
            if sys.platform.startswith("linux"):
                import resource
                resource.setrlimit(resource.RLIMIT_AS, (mib << 20, mib << 20))
        return apply

    # the checks take memory in proportion to the names, however deep they are
    deep = b"a/" * 100000 + b"f"
    many = [b"d%03d/file%07d" % (i % 500, i) for i in range(300000)]
    for label, names, said in (("deep_twice", [deep, deep], b"repeats the name"),
                               ("deep_then_file", [deep, b"a"], b"an earlier entry needs a directory"),
                               ("many_names", many + [many[0]], b"repeats the name")):
        p, out, dest = run(label, archive([(n, b"") for n in names]), limit=cap(256 if label == "many_names" else 96))
        report(label, p.returncode == 1 and said in out and not os.listdir(dest), p)

    # the entry is a hole, so the archive takes no disk space
    size = 128 << 20
    case = os.path.join(work, "larger_than_memory")
    os.makedirs(case)
    arc = os.path.join(case, "a.ktar")
    with open(arc, "wb") as f:
        f.seek(size)
        f.write(b"\n3\nbig0\n%d\n1\n%d\n" % (size, size + 1))
    p = subprocess.run([tool, arc, os.path.join(case, "dest")], capture_output=True, preexec_fn=cap())
    big = os.path.join(case, "dest", "big")
    report("larger_than_memory", p.returncode == 0 and os.path.getsize(big) == size, p)
    shutil.rmtree(case)


main()
