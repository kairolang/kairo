"""Runs Scripts/release.py smoke on a made-up archive tree whose kairo and kcc fail."""
import struct
import subprocess
import sys
from pathlib import Path

scripts, work, triple = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), sys.argv[3]
tree = work / f"kairo-9.9.9-{triple}"
(tree / "bin").mkdir(parents=True)
for name, body in {
    "kairo": '[ "$1" = --version ] && { echo kairo-9.9.9; exit 0; }\n'
             'i=1; while [ $i -le 50 ]; do echo "line $i" >&2; i=$((i+1)); done; exit 7',
    "kcc": "exit 3",
    "kld": "exit 0",
    "ktextract": "echo ktextract-9.9.9",
}.items():
    f = tree / "bin" / name
    f.write_text(f"#!/bin/sh\n{body}\n")
    f.chmod(0o755)
# the header check wants one program of the archive's host
osname = b"FreeBSD\0" if "freebsd" in triple else b""
(tree / "bin" / "prog").write_bytes(b"\x7fELF\x02\x01" + bytes(12) + struct.pack("<H", 62) + bytes(44) + osname)
# the BSD archives are tested on a BSD, where the LLVM build scripts stop at import
start = ("import platform, runpy, sys; system = sys.argv.pop(1); platform.system = lambda: system; "
         "sys.path.insert(0, sys.argv[1]); sys.argv = sys.argv[2:]; runpy.run_path(sys.argv[0], run_name='__main__')")
r = subprocess.run([sys.executable, "-B", "-c", start, "FreeBSD" if "freebsd" in triple else "Linux", scripts,
                    scripts / "release.py", "smoke", tree, "--tier", "archive", "--scratch", work / "scratch"],
                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
print(r.stdout + f"exit {r.returncode}")
