"""Tests an UNPACKED release archive with a stripped environment.

    python3 Scripts/release.py smoke build/ship/fresh [--scratch DIR]
    python3 Scripts/release.py smoke TREE --tier archive [--triple T] [--emulator CMD | --no-run]

Environment is only the tree's bin and the system directories (no KAIRO_* variables). Every
program is started by its path in the tree, so nothing on PATH stands in for it.

Both tiers first read the header of every executable in bin/ and refuse one built for another
format or architecture than the archive's host triple (--triple, or the tree's directory name
kairo-<version>-<triple>), so a wrong-architecture archive fails without running anything.

--tier archive, the tier for an archive whose host is not this machine's: kairo --version,
a Kairo hello with an f-string built and run, a program importing sys::env, a C++ hello through kcc built and run, and
ksys validate on the host root, where the archive ships one. --emulator prefixes every program the tier starts (qemu-arm,
qemu-riscv64); --no-run stops after the header check.

--tier full (default; the host archive in Scripts/release.py dist): the header check, Kairo hello,
a program importing sys::env, C and C++ hello through kcc, the README's mixed packet.k/main.cpp, cross links (no run), a
llvm-ar static library, the Apple refusal, and (with strace) a check that nothing execs clang
or ld.lld.

One line per step: PASS, FAIL or SKIP and the step; under a failed program its command, its
exit code and the last 40 lines of its output. Exit 1 if any step fails (the Apple refusal is reported, never fatal).
"""
import argparse
import os
import re
import shlex
import shutil
import struct
import subprocess
from pathlib import Path

from common import ROOT
from release.host_roots import HOST_ROOTS

HELLO_K = ('import std::io\n\nfn main() -> i32 {\n    var n = 2\n'
           '    io::println(f"Hello from Kairo, {n} + {n} = {n + n}")\n    return 0\n}\n')
HELLO_OUT = "Hello from Kairo, 2 + 2 = 4"
# reads PATH, which the environment of the tests sets; lib/sys is found beside lib/std with no flag
SYSENV_K = ('import std::io\nimport sys::env\nimport sys::os_str::*\n\nfn main() -> i32 {\n'
            '    if env::get(OsStr::of("PATH")) == null { return 1 }\n'
            '    io::println("sys ok")\n    return 0\n}\n')

# arch of a triple: (ELF e_machine, ELF class 1=32 2=64, PE machine, Mach-O cputype)
ARCH = {
    "x86_64": (62, 2, 0x8664, 0x01000007),
    "i686": (3, 1, 0x014C, 7),
    "aarch64": (183, 2, 0xAA64, 0x0100000C),
    "arm64": (183, 2, 0xAA64, 0x0100000C),
    "armv7": (40, 1, 0x01C4, 12),
    "riscv64": (243, 2, 0x5064, None),
}


def expected_header(triple: str) -> tuple[str, int, int, str]:
    """(format, machine, ELF class, ELF OS note) every executable of a host archive for triple
    carries."""
    elf, cls, pe, macho = ARCH[triple.split("-")[0]]
    if "windows" in triple:
        return ("PE", pe, 0, "")
    if "apple" in triple:
        return ("Mach-O", macho, 0, "")
    return ("ELF", elf, cls, "FreeBSD" if "freebsd" in triple else "NetBSD" if "netbsd" in triple else "")


def read_header(head: bytes) -> list[tuple[str, int, int, str]] | None:
    """The (format, machine, ELF class, ELF OS note) of an executable from its first 64 KiB; a
    fat Mach-O gives one per slice. None: not an ELF, PE or Mach-O file."""
    if head[:4] == b"\x7fELF" and len(head) >= 20:
        cls, data = head[4], head[5]
        # EI_OSABI is 0 on aarch64 FreeBSD too: the ABI note near the start names the OS
        osn = "FreeBSD" if b"FreeBSD\0" in head else "NetBSD" if b"NetBSD\0" in head else ""
        return [("ELF", struct.unpack("<H" if data == 1 else ">H", head[18:20])[0], cls, osn)]
    if head[:2] == b"MZ" and len(head) >= 64:
        off = struct.unpack("<I", head[60:64])[0]
        if head[off:off + 4] == b"PE\0\0":
            return [("PE", struct.unpack("<H", head[off + 4:off + 6])[0], 0, "")]
        return None
    magic = struct.unpack("<I", head[:4])[0] if len(head) >= 8 else 0
    if magic in (0xFEEDFACE, 0xFEEDFACF):
        return [("Mach-O", struct.unpack("<i", head[4:8])[0] & 0xFFFFFFFF, 0, "")]
    if head[:4] == b"\xca\xfe\xba\xbe":
        n = struct.unpack(">I", head[4:8])[0]
        return [("Mach-O", struct.unpack(">I", head[8 + 20 * i:12 + 20 * i])[0], 0, "") for i in range(min(n, 8))]
    return None


def check_headers(tree: Path, triple: str) -> tuple[bool, str]:
    """Every program in bin/ (no suffix, .exe or .dll; not a symlink or a script) must carry
    triple's header, and kairo, kcc and kld must be there."""
    want = expected_header(triple)
    exe = ".exe" if "windows" in triple else ""
    bad, seen = [], 0
    missing = [t for t in ("kairo", "kcc", "kld") if not (tree / "bin" / f"{t}{exe}").is_file()]
    for f in sorted((tree / "bin").iterdir()):
        if f.is_symlink() or not f.is_file() or f.suffix not in ("", ".exe", ".dll"):
            continue
        with open(f, "rb") as fh:
            head = fh.read(65536)
        if head[:2] == b"#!":
            continue
        got = read_header(head)
        # an unzip without symlink support leaves a link as a file holding its target's name
        if got is None and len(head) < 256 and (f.parent / head.decode("latin-1").strip()).is_file():
            continue
        seen += 1
        if not got or want not in got:
            bad.append(f"{f.name}: {got[0] if got else 'not an executable'}")
    if missing:
        return False, "missing " + ", ".join(missing)
    if bad:
        return False, f"want {want}; " + "; ".join(bad[:4])
    return seen > 0, f"{seen} executables are {want[0]} for {triple.split('-')[0]}" + (f" ({want[3]})" if want[3] else "")


def tree_triple(tree: Path) -> tuple[str, str]:
    """(version, triple) from an unpacked archive's directory name, or ('', '')."""
    m = re.fullmatch(r"kairo-(\d+\.\d+\.\d+[^-]*)-(.+)", tree.name)
    return (m.group(1), m.group(2)) if m else ("", "")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("tree")
    ap.add_argument("--scratch", default=str(ROOT / "build" / "ship" / "smoke"))
    ap.add_argument("--tier", choices=("full", "archive"), default="full")
    ap.add_argument("--triple", help="the archive's host triple (default: from the tree's directory name)")
    ap.add_argument("--emulator", default="", help="command put before every program started (qemu-arm)")
    ap.add_argument("--no-run", action="store_true", help="the header check only, for a host no runner executes")
    ap.add_argument("--timeout", type=int, default=1800, help="seconds per command")
    a = ap.parse_args()
    tree = Path(a.tree).resolve()
    sc = Path(a.scratch).resolve()
    ver, named = tree_triple(tree)
    triple = a.triple or named
    if a.tier == "archive" and not triple:
        ap.error("--tier archive needs --triple: the tree's directory name is not kairo-<version>-<triple>")
    if triple and triple.split("-")[0] not in ARCH:
        ap.error(f"no header table for {triple}")
    shutil.rmtree(sc, ignore_errors=True)
    sc.mkdir(parents=True)
    exe = ".exe" if "windows" in triple else ""
    if os.name == "nt":
        sysroot = os.environ.get("SYSTEMROOT", r"C:\Windows")
        env = {"PATH": f"{tree / 'bin'};{sysroot}\\System32", "SYSTEMROOT": sysroot,
               "TEMP": str(sc), "TMP": str(sc), "USERPROFILE": str(sc)}
    else:
        env = {"PATH": f"{tree}/bin:/usr/bin:/bin", "HOME": str(sc)}
    emu = shlex.split(a.emulator)
    failed = []

    def case(name, ok, detail="", fatal=True, show=False):
        ran = isinstance(detail, subprocess.CompletedProcess)
        lines = ((detail.stdout + detail.stderr) if ran else detail).strip().splitlines()
        print(f"{'PASS' if ok else 'FAIL'}  {name}" + (f"  ({lines[-1][:160]})" if lines and (show or not fatal or not (ok or ran)) else ""), flush=True)
        if fatal and not ok:
            failed.append(name)
            if ran:
                print(f"      exit {detail.returncode}: {shlex.join(detail.args)}")
                print("".join(f"      | {l}\n" for l in lines[-40:] or ["no output"]), end="", flush=True)

    def skip(name, why):
        print(f"SKIP  {name}  ({why})", flush=True)

    def run(cmd, **kw):
        cmd = [str(c) for c in cmd]
        if cmd[0] in ("kairo", "kcc", "ksys", "ktextract", "llvm-ar", "llvm-ranlib"):
            cmd = emu + [str(tree / "bin" / f"{cmd[0]}{exe}")] + cmd[1:]
        elif cmd[0].startswith("./"):
            cmd = emu + [str(sc / cmd[0][2:])] + cmd[1:]
        try:
            return subprocess.run(cmd, cwd=sc, env=env, capture_output=True, encoding="utf-8",
                                  errors="replace", timeout=a.timeout, **kw)
        except (OSError, subprocess.TimeoutExpired) as e:
            return subprocess.CompletedProcess(cmd, 127, "", f"{cmd[0]}: {e}")

    def ktextract_version():
        # releases before 0.3.5 ship no ktextract, and their archives are tested all the same
        older = bool(ver) and tuple(map(int, re.findall(r"\d+", ver)[:3])) < (0, 3, 5)
        if older and not (tree / "bin" / f"ktextract{exe}").is_file():
            skip("ktextract --version", "the tree has no bin/ktextract")
            return
        r = run(["ktextract", "--version"])
        case("ktextract --version", r.returncode == 0 and (not ver or r.stdout.strip() == f"ktextract-{ver}"), r)

    def build_run(name, build, prog, want):
        r = run(build)
        o = run([f"./{prog}{exe}"]) if r.returncode == 0 else r
        case(name, r.returncode == 0 and o.returncode == 0 and want in o.stdout, r if r.returncode else o)

    (sc / "hello.k").write_text(HELLO_K)
    (sc / "sysenv.k").write_text(SYSENV_K)
    # Every sys module a program imports on this host, so a partial lib/sys fails here and not in a user's first
    # build. module.k is the package's own file; the _v<N> and _neon files are the variants sys::text picks from.
    sys_mods = sorted(p.stem for p in (tree / "lib" / "sys").glob("*.k")
                      if p.stem != "module" and not re.search(r"_(v\d+|neon)$", p.stem))
    (sc / "sysall.k").write_text("".join(f"import sys::{m}\n" for m in sys_mods)
                                 + 'import std::io\n\nfn main() -> i32 {\n    io::println("sys all ok")\n    return 0\n}\n')
    (sc / "h.cc").write_text('#include <iostream>\nint main(){ std::cout << "hello c++\\n"; return 0; }\n')

    if triple:
        ok, detail = check_headers(tree, triple)
        case(f"header check of bin/ for {triple}", ok, detail, show=True)
    else:
        skip("header check", "no --triple and the directory name names none")
    if a.no_run:
        for n in ("kairo --version", "ktextract --version", "kairo hello", "kcc C++ hello", "ksys validate"):
            skip(n, "--no-run: the header check is this host's whole test")
        return 1 if failed else 0

    if a.tier == "archive":
        r = run(["kairo", "--version"])
        named_ok = not ver or any(l.strip().endswith(f"kairo-{ver}") for l in r.stdout.splitlines())
        case("kairo --version" + (f" names kairo-{ver}" if ver else ""), r.returncode == 0 and named_ok, r)
        ktextract_version()
        build_run("kairo hello (io::println, f-string)", ["kairo", "hello.k", "-o", f"hello{exe}"], "hello", HELLO_OUT)
        build_run("kairo import sys::env", ["kairo", "sysenv.k", "-o", f"sysenv{exe}"], "sysenv", "sys ok")
        case(f"lib/sys holds the sys modules ({len(sys_mods)})", len(sys_mods) > 0, str(tree / "lib" / "sys"))
        build_run("kairo import every sys module", ["kairo", "sysall.k", "-o", f"sysall{exe}"], "sysall", "sys all ok")
        build_run("kcc C++ hello", ["kcc", "h.cc", "-o", f"hcc{exe}"], "hcc", "hello c++")
        root = tree / "sysroot" / re.sub(r"[\d.]+$", "", triple)
        if not root.is_dir():
            if "apple" in triple:
                skip("ksys validate", "an Apple archive ships no host root: the SDK is the root")
            elif HOST_ROOTS.get(triple) == []:
                skip("ksys validate", "the archive ships no host root: ksys builds it on first use")
            else:
                case("ksys validate", False, f"no host root {root}")
        else:
            r = run(["ksys", "validate", root])
            # a release archive ships the share tree the validate/ programs build from, so it
            # must pass whole; a staged build tree has none, and there exit 2 P009E after
            # "structure: ok" is the most it can show
            share_missing = not ver and r.returncode == 2 and "P009E" in r.stdout + r.stderr
            case(f"ksys validate sysroot/{root.name}" + (" (structure; no share tree shipped)" if share_missing else ""),
                 "structure:    ok" in r.stdout and (r.returncode == 0 or share_missing), r)
        return 1 if failed else 0

    readme = (ROOT / "README.md").read_text()
    (sc / "h.c").write_text('#include <stdio.h>\nint main(void){ puts("hello c"); return 0; }\n')
    (sc / "lib.c").write_text("int add(int a,int b){return a+b;}\n")
    (sc / "m.c").write_text('#include <stdio.h>\nint add(int,int);\nint main(void){ printf("%d\\n", add(2,3)); return 0; }\n')
    for name in ("main.cpp", "packet.k"):
        m = re.search(r"```\w*\n//> " + re.escape(name) + r"\n(.*?)```", readme, re.S)
        (sc / name).write_text(m.group(1))

    ktextract_version()
    build_run("1 kairo hello", ["kairo", "hello.k", "-o", "hello"], "hello", HELLO_OUT)
    build_run("1b kairo import sys::env", ["kairo", "sysenv.k", "-o", "sysenv"], "sysenv", "sys ok")
    case(f"1c lib/sys holds the sys modules ({len(sys_mods)})", len(sys_mods) > 0, str(tree / "lib" / "sys"))
    build_run("1d kairo import every sys module", ["kairo", "sysall.k", "-o", "sysall"], "sysall", "sys all ok")
    build_run("2a kcc C hello", ["kcc", "-x", "c", "h.c", "-o", "hc"], "hc", "hello c")
    build_run("2b kcc C++ hello", ["kcc", "h.cc", "-o", "hcc"], "hcc", "hello c++")
    build_run("3 mixed packet.k + main.cpp", ["kcc", "main.cpp", "-std=c++23", "-o", "mixed"], "mixed", "[C++] total")
    for t, magic in (("x86_64-windows-gnu", b"MZ"), ("aarch64-linux-musl", b"\x7fELF"),
                     ("wasm32-wasi", b"\0asm"), ("x86_64-unknown-freebsd", b"\x7fELF")):
        r = run(["kairo", "--target", t, "hello.k", "-o", f"x_{t}"])
        f = sc / f"x_{t}"
        case(f"4 cross link {t}", r.returncode == 0 and f.is_file() and f.read_bytes()[:4].startswith(magic), r)
    r1 = run(["kcc", "-c", "lib.c", "-o", "lib.o"]); r2 = run(["llvm-ar", "rcs", "libadd.a", "lib.o"])
    r3 = run(["llvm-ranlib", "libadd.a"]); r4 = run(["kcc", "m.c", "-L.", "-ladd", "-o", "sl"])
    o = run(["./sl"]) if r4.returncode == 0 else r4
    case("5 llvm-ar static lib", all(x.returncode == 0 for x in (r1, r2, r3, r4)) and o.stdout.strip() == "5",
         next((x for x in (r1, r2, r3) if x.returncode), o))
    r = run(["kairo", "--target", "x86_64-apple-macosx", "hello.k", "-o", "ap"])
    names = "--sysroot" in r.stderr + r.stdout
    case("6 apple target (expect a refusal naming --sysroot)", r.returncode != 0 and names,
         f"exit {r.returncode}; names --sysroot: {names}; " + (r.stderr.strip().splitlines() or [""])[-1], fatal=False)
    if shutil.which("strace"):
        bad = []
        for label, cmd in (("kairo", ["kairo", "hello.k", "-o", "h1"]), ("kcc-c", ["kcc", "-x", "c", "h.c", "-o", "h2"]),
                           ("kcc-c++", ["kcc", "h.cc", "-o", "h3"])):
            run(["strace", "-f", "-e", "trace=execve", "-o", "st.txt", tree / "bin" / cmd[0]] + cmd[1:])
            ex = [l for l in (sc / "st.txt").read_text().splitlines() if "execve(" in l]
            bad += [f"{label}: {l.split('execve(')[1][:60]}" for l in ex[1:]]
        case("7 strace: no child execs", not bad, "; ".join(bad))
    return 1 if failed else 0
