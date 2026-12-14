#!/usr/bin/env python3
"""Pack sysroot roots for the ci-deps releases that CI unpacks.

    pack_sysroots.py --from DIR --out DIR --lit NAME root...    one archive of every root
                                                                 (Scripts/ci/lit_sysroots.py)
    pack_sysroots.py --from DIR --out DIR root...               sysroot-<root>-llvm<major>.tar.zst
                                                                 each (ci-target.yml's sysroot input)
    pack_sysroots.py --share DIR --out DIR                      kairo-share-llvm<major>.tar.zst: the
                                                                 share/kairo/{runtimes,sdk-overlays,sysroot}
                                                                 a release carries, staged from the ksys
                                                                 input tree DIR (package_release.stage_share_tree)

Every root must record the LLVM major Lib/llvm-runtimes pins (package_release.check_roots_version):
a root from another LLVM links with the compiler under test and is refused by it. Each root is
staged the way a release copies it (package_release.copy_root: links made relative or dropped,
ld scripts naming host paths rewritten), then archived as regular files and directories only,
symlinks resolved to files and no hard links, so a Windows runner unpacks them like a Linux one.
Paths start at <root>/. Writes SHA256SUMS beside the archives.
"""
import argparse
import hashlib
import io
import os
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import package_release  # noqa: E402
import cross_llvm  # noqa: E402


def add_root(tar: tarfile.TarFile, base: Path, name: str) -> int:
    """Adds base/name (a copy_root copy: no dangling links) as regular files. A directory link
    back to the directory holding it or an ancestor (an Apple SDK's Ruby.framework/Headers/ruby)
    has no regular-file form, and walking it never ends: it is left out. Returns how many were."""
    loops = 0
    for dirpath, dirnames, filenames in os.walk(base / name, followlinks=True):
        here = os.path.realpath(dirpath)
        keep = []
        for d in sorted(dirnames):
            t = os.path.realpath(os.path.join(dirpath, d))
            if here == t or here.startswith(t + os.sep):
                loops += 1
            else:
                keep.append(d)
        dirnames[:] = keep
        rel_dir = Path(dirpath).relative_to(base)
        info = tarfile.TarInfo(rel_dir.as_posix())
        info.type, info.mode, info.mtime = tarfile.DIRTYPE, 0o755, 0
        tar.addfile(info)
        for f in sorted(filenames):
            p = Path(dirpath) / f
            data = p.read_bytes()
            info = tarfile.TarInfo((rel_dir / f).as_posix())
            info.size, info.mtime = len(data), 0
            info.mode = 0o755 if os.access(p, os.X_OK) else 0o644
            tar.addfile(info, io.BytesIO(data))
    return loops


def archive(out: Path, base: Path, names: list[str]) -> None:
    dropped = 0
    with open(out, "wb") as f:
        z = subprocess.Popen(["zstd", "-19", "-T0", "-q", "-c"], stdin=subprocess.PIPE, stdout=f)
        with tarfile.open(fileobj=z.stdin, mode="w|", format=tarfile.PAX_FORMAT) as tar:
            for n in names:
                dropped += add_root(tar, base, n)
        z.stdin.close()
        if z.wait() != 0:
            sys.exit(f"zstd failed writing {out}")
    print(f"{out.name}: {len(names)} roots, {out.stat().st_size / (1 << 20):.1f} MiB, "
          f"{dropped} links with no target, or looping back to an ancestor, left out")


def pack(out: Path, base: Path, names: list[str]) -> None:
    # staged beside the output: copy_root hard-links, so the staging costs no copy on one disk
    with tempfile.TemporaryDirectory(dir=out.parent, prefix=".stage-") as tmp:
        for n in names:
            package_release.copy_root(base / n, Path(tmp) / n)
        archive(out, Path(tmp), names)


SHARE_DIRS = ["runtimes", "sdk-overlays", "sysroot"]


def pack_share(out: Path, share: Path) -> None:
    with tempfile.TemporaryDirectory(dir=out.parent, prefix=".stage-") as tmp:
        dst = Path(tmp)
        package_release.stage_share_tree(dst, share)
        package_release.check_banned(dst)
        archive(out, dst / "share" / "kairo", SHARE_DIRS)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="src", help="the dir holding the roots")
    ap.add_argument("--share", help="the ksys input tree to archive as the release's share/kairo (no roots)")
    ap.add_argument("--out", required=True)
    ap.add_argument("--lit", help="one archive NAME.tar.zst of every root, instead of one per root")
    ap.add_argument("roots", nargs="*")
    a = ap.parse_args()
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    major = cross_llvm.src_llvm_version(package_release.ROOT / "Lib" / "llvm-runtimes").split(".")[0]
    made = []
    if a.share:
        made.append(out / f"kairo-share-llvm{major}.tar.zst")
        pack_share(made[-1], Path(a.share).resolve())
    else:
        if not a.src or not a.roots:
            ap.error("--from and at least one root are needed without --share")
        src = Path(a.src).resolve()
        package_release.check_roots_version(src, a.roots)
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
