#!/usr/bin/env python3
"""Pack sysroot roots for the ci-deps releases that CI unpacks.

    pack_sysroots.py --from DIR --out DIR --lit NAME root...    one archive of every root
                                                                 (Scripts/ci/lit_sysroots.py)
    pack_sysroots.py --from DIR --out DIR root...               sysroot-<root>-llvm<major>.tar.zst
                                                                 each (ci-target.yml's sysroot input)

Every root must record the LLVM major Lib/llvm-runtimes pins (package_release.check_roots_version):
a root from another LLVM links with the compiler under test and is refused by it. Archives hold
regular files and directories only, symlinks resolved to files and no hard links, so a Windows
runner unpacks them like a Linux one; a link with no target is left out and counted. Paths start
at <root>/. Writes SHA256SUMS beside the archives.
"""
import argparse
import hashlib
import io
import os
import subprocess
import sys
import tarfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import package_release  # noqa: E402
import cross_llvm  # noqa: E402


def add_root(tar: tarfile.TarFile, base: Path, name: str) -> int:
    """Adds base/name as regular files; returns the dangling links left out."""
    dangling = 0
    for dirpath, dirnames, filenames in os.walk(base / name, followlinks=True):
        dirnames.sort()
        rel_dir = Path(dirpath).relative_to(base)
        info = tarfile.TarInfo(rel_dir.as_posix())
        info.type, info.mode, info.mtime = tarfile.DIRTYPE, 0o755, 0
        tar.addfile(info)
        for f in sorted(filenames):
            p = Path(dirpath) / f
            if not p.exists():
                dangling += 1
                continue
            data = p.read_bytes()
            info = tarfile.TarInfo((rel_dir / f).as_posix())
            info.size, info.mtime = len(data), 0
            info.mode = 0o755 if os.access(p, os.X_OK) else 0o644
            tar.addfile(info, io.BytesIO(data))
    return dangling


def pack(out: Path, base: Path, names: list[str]) -> None:
    dangling = 0
    with open(out, "wb") as f:
        z = subprocess.Popen(["zstd", "-19", "-T0", "-q", "-c"], stdin=subprocess.PIPE, stdout=f)
        with tarfile.open(fileobj=z.stdin, mode="w|", format=tarfile.PAX_FORMAT) as tar:
            for n in names:
                dangling += add_root(tar, base, n)
        z.stdin.close()
        if z.wait() != 0:
            sys.exit(f"zstd failed writing {out}")
    print(f"{out.name}: {len(names)} roots, {out.stat().st_size / (1 << 20):.1f} MiB, "
          f"{dangling} dangling links left out")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="src", required=True, help="the dir holding the roots")
    ap.add_argument("--out", required=True)
    ap.add_argument("--lit", help="one archive NAME.tar.zst of every root, instead of one per root")
    ap.add_argument("roots", nargs="+")
    a = ap.parse_args()
    src, out = Path(a.src).resolve(), Path(a.out)
    package_release.check_roots_version(src, a.roots)
    out.mkdir(parents=True, exist_ok=True)
    major = cross_llvm.src_llvm_version(package_release.ROOT / "Lib" / "llvm-runtimes").split(".")[0]
    made = []
    if a.lit:
        made.append(out / f"{a.lit}.tar.zst")
        pack(made[-1], src, a.roots)
    else:
        for n in a.roots:
            made.append(out / f"sysroot-{n}-llvm{major}.tar.zst")
            pack(made[-1], src, [n])
    with open(out / "SHA256SUMS", "a") as sums:
        for m in made:
            sums.write(f"{hashlib.sha256(m.read_bytes()).hexdigest()}  {m.name}\n")


if __name__ == "__main__":
    main()
