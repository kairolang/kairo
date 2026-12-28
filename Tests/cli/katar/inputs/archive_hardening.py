"""Hostile and malformed KTAR archives that ktextract must refuse cleanly.

Usage: archive_hardening.py <ktextract> <workdir>

Each case prints one PASS/FAIL line. A refusal is exit status 1 with a message;
a crash (signal, abort) or an exit 0 on a bad archive is a FAIL. Archive layout:
  data (each blob + '\\n') | table (<namelen>\\n<name><offset>\\n<length>\\n)* |
  <count>\\n<table_offset>\\n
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


def extract(tool, work, label, raw, dest=None):
    case = os.path.join(work, label)
    os.makedirs(case)
    arc = os.path.join(case, "a.ktar")
    with open(arc, "wb") as f:
        f.write(raw)
    dest = dest or os.path.join(case, "dest")
    p = subprocess.run([tool, arc, dest], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return case, dest, p


def check_refused(tool, work, label, raw, reason, dest=None):
    case, dest, p = extract(tool, work, label, raw, dest)
    problems = []
    if p.returncode != 1:
        problems.append("exit %d" % p.returncode)
    if reason not in p.stdout:
        problems.append("no '%s' in: %s" % (reason, p.stdout.strip().replace("\n", " | ")))
    print(("FAIL " if problems else "PASS ") + label + (": " + "; ".join(problems) if problems else ""))
    return case, dest


def main():
    tool, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    blob = b"x"
    unsafe = "refusing unsafe entry"

    # Trailer: fewer than three newlines is no table, so only an archive of no
    # files may look like that; a count the file cannot hold is forged.
    case, dest, p = extract(tool, work, "empty_archive", build_archive([]))
    ok = p.returncode == 0 and "0 files written" in p.stdout
    print("PASS empty_archive" if ok else "FAIL empty_archive: %d %s" % (p.returncode, p.stdout))
    check_refused(tool, work, "bare_trailer_offset", b"0\n7\n", "malformed archive trailer")
    check_refused(tool, work, "bare_trailer_count", b"1\n0\n", "malformed archive")
    check_refused(tool, work, "huge_count", b"\n99999999999999\n0\n", "malformed archive trailer")

    # A file and a directory of one name: refused, not an uncaught exception.
    check_refused(tool, work, "file_then_dir",
                  build_archive([(b"a", blob), (b"a/b", blob)]), "cannot create directory")
    case = os.path.join(work, "root_is_file")
    os.makedirs(case)
    rootfile = os.path.join(case, "rootfile")
    open(rootfile, "w").write("x")
    check_refused(tool, work, "dest_is_file", build_archive([(b"f", blob)]), "cannot create '", dest=rootfile)

    # Windows names: refused on every host, because an archive made here is
    # extracted there.
    refused = [
        ("ads", b"ab:stream", "':' in name"),
        ("ads_nested", b"d/a.txt:s", "':' in name"),
        ("ads_default", b"d/a::$DATA", "':' in name"),
        ("dev_con", b"CON", "reserved device name"),
        ("dev_nul_ext", b"nul.txt", "reserved device name"),
        ("dev_nested", b"dir/Com1", "reserved device name"),
        ("dev_lpt", b"LPT9.log", "reserved device name"),
        ("dev_prn_dir", b"prn/x", "reserved device name"),
        ("dev_conin", b"CONIN$", "reserved device name"),
        ("dev_space_ext", b"con .txt", "reserved device name"),
        ("dev_aux_dot", b"aux.", "component ends with a dot or a space"),
        ("trailing_dot", b"a.", "component ends with a dot or a space"),
        ("trailing_space", b"a /b", "component ends with a dot or a space"),
        ("dots", b"a/.../b", "component ends with a dot or a space"),
    ]
    for label, name, reason in refused:
        case, dest = check_refused(tool, work, label, build_archive([(name, blob)]), unsafe + " '" + name.decode() + "': " + reason)

    # Names that only look close to those still extract.
    good = [b"console.txt", b"com10", b"COM0", b"lpt", b"nulx/a", b"dir/.hidden", b"a.b", b"./x", b"conf", b"CONIN"]
    case, dest, p = extract(tool, work, "near_misses", build_archive([(n, n) for n in good]))
    missing = [n.decode() for n in good if not os.path.isfile(os.path.join(dest, n.decode()))]
    print("PASS near_misses" if p.returncode == 0 and not missing else "FAIL near_misses: %d missing %s %s" % (p.returncode, missing, p.stdout))
    return 0


sys.exit(main())
