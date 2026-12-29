"""Archives a tree with closed modes through both writers and prints what each member got."""
import os
import sys
import tarfile
import zipfile
from pathlib import Path

sys.path.insert(0, sys.argv[1])
from release import package as p  # noqa: E402

# the zip writer starts worker processes, which import this file again
if __name__ == "__main__":
    work = Path(sys.argv[2])
    top = work / "kairo-0.0.0"
    (top / "sysroot").mkdir(parents=True)
    for name, mode in (("sysroot/data.h", 0o600), ("sysroot/tool", 0o700)):
        (top / name).write_text("x\n")
        os.chmod(top / name, mode)
    os.chmod(top / "sysroot", 0o750)

    with tarfile.open(p.archive(top, "x86_64-linux-musl", work)) as t:
        for m in sorted(t.getmembers(), key=lambda m: m.name):
            print("tar", oct(m.mode), m.uid, m.gid, m.uname, m.gname, m.name)
    with zipfile.ZipFile(p.archive(top, "x86_64-windows-gnu", work)) as z:
        for i in sorted(z.infolist(), key=lambda i: i.filename):
            print("zip", oct(i.external_attr >> 16), i.filename)
