"""Compile the LLVM, clang and lld archives of a cross LLVM to machine code, once.

    python3 Scripts/llvm.py fast x86_64-linux-musl
    python3 Scripts/llvm.py fast x86_64-linux-musl arm64-apple-macosx11.0 -j 8

The archives in build/cross-llvm/<triple>/llvm/lib hold ThinLTO bitcode, so each link of kairo or kcc
compiles LLVM again. This command compiles every member and writes a second set of archives to
build/cross-llvm/<triple>/fast. build.py links that set when it is there and its STAMP fits the tree;
build.py --fast-llvm runs this command first when it has to. LLVM itself is not built again.

A program linked from the ready archives behaves the same. Its LLVM part is somewhat slower (about 5 %,
measured once), because LLVM's files are not optimized together. A release archive never holds such a program: build.py
writes into each program which archives it was linked from, and Scripts/release.py package reads it.

The clang and llvm-ar that do the work are those of this machine's own LLVM tree
(build/cross-llvm/<host triple>/llvm/bin).
"""
import argparse
import json
import mmap
import os
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from common import ROOT, reporter
from llvm import cross
from llvm.host import cpu_count

log, die = reporter("fast-llvm")

FOLDER = "fast"
FLAGS = ["-O2", "-ffunction-sections", "-fdata-sections"]  # as lld compiles bitcode in a link
# the first bytes of a machine code object, by CMAKE_SYSTEM_NAME; every other system is ELF
OBJECT = {"Darwin": (b"\xcf\xfa\xed\xfe",),
          "Windows": (b"\x64\x86", b"\x4c\x01", b"\x64\xaa", b"\xc4\x01")}
# where clang and FAMILIES name a target differently, clang's name decides the float ABI
CLANG_TRIPLE = {"armv7-linux-musl": "armv7-linux-musleabihf"}
BITCODE = (b"BC\xc0\xde", b"\xde\xc0\x17\x0b")  # raw, and in Apple's wrapper
LINKED_FROM = b"kairo-llvm-link:"  # build.py write_meta puts it into every program, followed by one of the words below
WORDS = ("bitcode", "fast", "shared")


def flags(triple: str) -> list:
    """The code generation words for a target. An ELF tree of ours is a static program at a fixed address, for
    which lld picks the static relocation model itself; clang's default for some of them is PIE."""
    return FLAGS + ([] if cross.FAMILIES[triple][0] in OBJECT else ["-fno-pic"])


def linked_from(program: Path) -> str:
    """The LLVM a program of ours was linked from, one of WORDS; "" when the program does not say."""
    with open(program, "rb") as f:
        if not os.fstat(f.fileno()).st_size:
            return ""
        with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as m:
            at = m.find(LINKED_FROM)
            word = m[at + len(LINKED_FROM):at + len(LINKED_FROM) + 16].split(b"\0")[0] if at >= 0 else b""
    return next((w for w in WORDS if w.encode() == word), "")


def host_tools() -> Path | None:
    """The bin/ of this machine's own LLVM tree, None when there is none."""
    t = cross.host_tree()
    d = cross.SHIPPING_ROOT / t / "llvm" / "bin" if t else None
    return d if d and all((d / (n + cross.EXE)).is_file() for n in ("clang", "llvm-ar")) else None


def clang_line(tools: Path | None) -> str:
    """clang's version with its fork commit, "" when it is not there or does not run here."""
    if tools is None:
        return ""
    try:
        r = subprocess.run([str(tools / ("clang" + cross.EXE)), "--version"], capture_output=True, text=True)
    except OSError:
        return ""
    return r.stdout.splitlines()[0].strip() if r.returncode == 0 and r.stdout else ""


def archives(lib: Path) -> dict:
    """name -> [size, time] of the archives in lib. Whole seconds: an unpacked tree has no finer time."""
    return {p.name: [p.stat().st_size, int(p.stat().st_mtime)] for p in sorted(lib.glob("*.a"))}


def problem(tree: Path, triple: str, commit: str) -> str:
    """Why tree/fast cannot be linked in place of tree/llvm/lib, as the end of a sentence; "" when it can.
    commit: the fork commit the tree was built from."""
    fast = tree / FOLDER
    if not fast.is_dir():
        return "is not made yet"
    try:
        stamp = json.loads((fast / "STAMP").read_text())
        made = stamp["archives"]
        said = {k: stamp[k] for k in ("llvm", "triple", "flags", "clang", "from")}
        gone = [n for n, size in made.items() if not (fast / n).is_file() or (fast / n).stat().st_size != size]
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return "has no readable STAMP"
    if gone or not made:
        return f"is incomplete ({gone[0] if gone else 'no archive'})"
    if said["triple"] != triple:
        return f"is for {said['triple']}"
    if said["llvm"] != commit:
        return f"was made from LLVM {str(said['llvm'])[:12]}, the tree is at {commit[:12] or 'an unknown commit'}"
    if said["flags"] != " ".join(flags(triple)):
        return "was made with other flags"
    have = archives(tree / "llvm" / "lib")
    if have and said["from"] != have:  # a downloaded tree has the ready archives alone
        return "does not match the LLVM build beside it"
    clang = clang_line(host_tools())
    if clang and said["clang"] != clang:
        return "was made by another clang"
    return ""


def members(path: Path):
    """(name, bytes) of each member of an ar archive in GNU, BSD or COFF form, without its symbol tables."""
    with open(path, "rb") as f:
        if f.read(8) != b"!<arch>\n":
            die(f"{path} is not an archive")
        names = b""
        while len(head := f.read(60)) == 60:
            name, size = head[:16].rstrip(), int(head[48:58])
            body = f.read(size)
            f.seek(size & 1, os.SEEK_CUR)
            if len(body) != size:
                die(f"{path} is cut short")
            if name in (b"/", b"/SYM64/"):
                continue
            if name == b"//":
                names = body
                continue
            if name.startswith(b"#1/"):
                n = int(name[3:])
                name, body = body[:n].rstrip(b"\0"), body[n:]
            elif name.startswith(b"/"):
                name = names[int(name[1:]):].split(b"\n", 1)[0].split(b"\0", 1)[0]
            name = name.removesuffix(b"/")
            if not name.startswith(b"__.SYMDEF"):
                yield name.decode(), body


def compile_member(clang: Path, triple: str, empty: Path, obj: Path) -> bool:
    """Compiles the bitcode in obj in place. False: obj is machine code already and stays as it is."""
    with open(obj, "rb") as f:
        if f.read(4) not in BITCODE:
            return False
    bc = obj.with_name(obj.name + ".bc")
    os.replace(obj, bc)
    # an empty index means that nothing is imported from other files. A triple that is not the member's own
    # changes its ABI, so it is an error
    r = subprocess.run([str(clang), f"--target={CLANG_TRIPLE.get(triple, triple)}", *flags(triple), "-c", "-x", "ir",
                        str(bc), f"-fthinlto-index={empty}", "-Werror=override-module", "-o", str(obj)],
                       capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"{obj.parent.name}, {obj.name}: {(r.stderr or r.stdout).strip()[:800]}")
    bc.unlink()
    return True


def make(tree: Path, triple: str, commit: str, jobs: int = 0) -> None:
    """Writes tree/fast. It is made in a folder beside and renamed, so a stopped run leaves the old state."""
    lib, tools = tree / "llvm" / "lib", host_tools()
    source = archives(lib)
    if "libLLVMCore.a" not in source:
        die(f"no LLVM archives in {lib}; build them: python3 Scripts/llvm.py cross {triple}")
    if tools is None:
        t = cross.host_tree()
        die("no clang and llvm-ar for this machine" + (f"; build its LLVM: python3 Scripts/llvm.py cross {t}" if t else ""))
    clang, ar = tools / ("clang" + cross.EXE), tools / ("llvm-ar" + cross.EXE)
    jobs, start = jobs or cpu_count(), time.monotonic()
    with tempfile.TemporaryDirectory(dir=tree, prefix=FOLDER + ".tmp-") as tmp:
        work, new = Path(tmp) / "work", Path(tmp) / FOLDER
        work.mkdir()
        new.mkdir()
        empty = work / "empty"
        empty.touch()
        objs = {}
        for name in source:
            d = work / name
            d.mkdir()
            objs[name] = []
            for i, (member, body) in enumerate(members(lib / name)):
                # numbered: one archive may hold two members of one name
                objs[name].append(d / f"{i:04}_{member.replace(chr(92), '/').rsplit('/', 1)[-1]}")
                objs[name][-1].write_bytes(body)
        todo = sorted((o for l in objs.values() for o in l), key=lambda o: o.stat().st_size, reverse=True)
        log(f"{triple}: {len(todo)} files in {len(source)} archives, {jobs} at a time")

        def pack(name: str) -> None:
            # the names go through a file, a Windows command line does not hold them
            rsp = work / f"{name}.rsp"
            rsp.write_text("".join(f'"{o.as_posix()}"\n' for o in objs[name]))
            r = subprocess.run([str(ar), "rcs", str(new / name), f"@{rsp}"], capture_output=True, text=True)
            if r.returncode:
                raise RuntimeError(f"{name}: {r.stderr.strip()[:800]}")

        made = 0
        with ThreadPoolExecutor(jobs) as pool:
            try:
                for i, done in enumerate(pool.map(lambda o: compile_member(clang, triple, empty, o), todo), 1):
                    made += done
                    if i % max(1, len(todo) // 10) == 0:
                        log(f"{triple}: {i} of {len(todo)}, {time.monotonic() - start:.0f} s")
                list(pool.map(pack, source))
            except RuntimeError as e:
                pool.shutdown(cancel_futures=True)
                die(str(e))
        if archives(lib) != source:
            die(f"{lib} changed during the run, so nothing was kept; run it again")
        code = OBJECT.get(cross.FAMILIES[triple][0], (b"\x7fELF",))
        for name in source:
            out = [(m, body[:4]) for m, body in members(new / name)]
            bad = [m for m, head in out if not head.startswith(code)]
            if bad or len(out) != len(objs[name]):
                die(f"{name}: {bad[0] + ' is not machine code' if bad else f'{len(out)} of {len(objs[name])} members'}"
                    ", so nothing was kept")
        sizes = {p.name: p.stat().st_size for p in sorted(new.glob("*.a"))}
        (new / "STAMP").write_text(json.dumps({
            "llvm": commit, "triple": triple, "clang": clang_line(tools), "flags": " ".join(flags(triple)),
            "from": source, "archives": sizes}, indent=1) + "\n")
        if (tree / FOLDER).exists():
            os.replace(tree / FOLDER, Path(tmp) / "old")
        os.replace(new, tree / FOLDER)
    log(f"{triple}: {made} files compiled, {sum(sizes.values()) / 1e6:.0f} MB, {time.monotonic() - start:.0f} s, "
        f"{tree / FOLDER}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("triples", nargs="+", metavar="triple", choices=sorted(cross.FAMILIES),
                    help="the targets of build/cross-llvm to do")
    ap.add_argument("-j", "--jobs", type=int, default=0, help="files compiled at once (default: every CPU)")
    ap.add_argument("--force", action="store_true", help="make the set again even when the one there fits")
    a = ap.parse_args()
    sys.path.insert(0, str(ROOT))
    import build
    for t in a.triples:
        tree, commit = build.cross_dir(t), build.cross_llvm_built_commit(t)
        if not a.force and not problem(tree, t, commit):
            log(f"{t}: {tree / FOLDER} is up to date")
            continue
        make(tree, t, commit, a.jobs)
        if why := problem(tree, t, commit):
            die(f"{t}: the set just made {why}")
