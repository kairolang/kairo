"""build_musl_flags.py <fixture share> <dir>: <dir>/share is the fixture share with a musl tree of two
C files for x86_64 and arm; <dir>/bin holds a kcc that appends its arguments to <dir>/kcc.log and
copies a header named by -include to <dir>/included."""
import re
import shutil
import sys
from pathlib import Path

from ksys_env import tree_sha256

fixture, out = Path(sys.argv[1]), Path(sys.argv[2])
share = out / "share"
shutil.copytree(fixture, share)
(share / "runtimes").mkdir()

musl = share / "musl"
files = {"VERSION": "1\n", "include/alltypes.h.in": "", "crt/crt1.c": "", "src/string/strlen.c": ""}
for arch in ("x86_64", "arm"):
    files[f"arch/{arch}/bits/alltypes.h.in"] = files[f"arch/{arch}/bits/syscall.h.in"] = ""
for name, text in files.items():
    p = musl / name
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)

reg = share / "registry.toml"
reg.write_text(re.sub(r'(?m)^("musl" +=) "[0-9a-f]{64}"', rf'\1 "{tree_sha256(musl)}"', reg.read_text()))
with (share / "families" / "musl.toml").open("a") as f:
    f.write('\n[libc]\ntargets = ["lib/libc.a", "lib/crt1.o"]\nuapi = ["linux-uapi/generic"]\n')

kcc = out / "bin" / "kcc"
kcc.write_text(f"""#!/bin/sh
echo "$@" >> "{out}/kcc.log"
while [ $# -gt 0 ]; do
  case "$1" in
    -include) cp "$2" "{out}/included" ;;
    -o) : > "$2" ;;
  esac
  shift
done
""")
kcc.chmod(0o755)
for tool in ("kld", "llvm-ar"):
    (out / "bin" / tool).touch()
