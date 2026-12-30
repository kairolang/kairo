"""Damaged and cut KTAR archives that ktextract must refuse whole.

Usage: damaged_archive.py <ktextract> <workdir>

Each case prints one PASS/FAIL line. A refusal is exit status 1 with a message
and a destination that holds nothing; a crash or an exit 0 is a FAIL.
"""
import os
import shutil
import subprocess
import sys


def table(entries):
    return b"".join(b"%d\n%s%d\n%d\n" % (len(n), n, off, length) for n, off, length in entries)


def archive(data, entries, count=None, at=None):
    count = len(entries) if count is None else count
    at = len(data) if at is None else at
    return data + table(entries) + b"%d\n%d\n" % (count, at)


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    data = b"hello\nworld\n"
    good = archive(data, [(b"a", 0, 5), (b"b", 6, 5)])
    last_empty = archive(b"x\n\n", [(b"a", 0, 1), (b"e", 2, 0)])
    cases = {
        "empty_file": b"",
        "not_an_archive": b"just some text\nwith lines\nand more\nof them\n",
        "binary_junk": bytes(range(256)) * 4,
        "cut_last_byte": good[:-1],
        "cut_after_empty_file": last_empty[:-1],
        "cut_trailer": good[: good.rindex(b"2\n")],
        "cut_table": good[: len(data) + 4],
        "cut_front": good[3:],
        "appended": good + b"tail\n",
        "length_short": archive(data, [(b"a", 0, 4), (b"b", 6, 5)]),
        "length_long": archive(data, [(b"a", 0, 7), (b"b", 6, 5)]),
        "length_last_short": archive(data, [(b"a", 0, 5), (b"b", 6, 2)]),
        "length_huge": archive(data, [(b"a", 0, 18446744073709551615), (b"b", 6, 5)]),
        "offset_shared": archive(data, [(b"a", 0, 5), (b"b", 0, 5)]),
        "count_short": archive(data, [(b"a", 0, 5), (b"b", 6, 5)], count=1),
        "count_long": archive(data, [(b"a", 0, 5), (b"b", 6, 5)], count=3),
        "table_past_end": archive(data, [(b"a", 0, 5)], at=10000),
        "dot_dot": archive(data, [(b"a", 0, 5), (b"../b", 6, 5)]),
        "absolute": archive(data, [(b"a", 0, 5), (b"/b", 6, 5)]),
    }

    def run(label, raw):
        case = os.path.join(work, label)
        os.makedirs(os.path.join(case, "dest"))
        arc = os.path.join(case, "a.ktar")
        with open(arc, "wb") as f:
            f.write(raw)
        p = subprocess.run([tool, arc, os.path.join(case, "dest")], capture_output=True, text=True, errors="replace")
        return p, os.listdir(os.path.join(case, "dest"))

    p, made = run("good", good)
    print("PASS good" if p.returncode == 0 and sorted(made) == ["a", "b"] else "FAIL good: %d %s" % (p.returncode, p.stdout))
    for label, raw in cases.items():
        p, made = run(label, raw)
        ok = p.returncode == 1 and "Error: " in p.stdout + p.stderr and not made
        print("PASS " + label if ok else "FAIL %s: %d %s %s" % (label, p.returncode, made, p.stdout.strip()))


main()
