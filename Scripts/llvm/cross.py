"""Build the SHIPPING LLVM (clang + lld, our patched fork) for one target with kcc.

    python3 Scripts/llvm.py cross x86_64-linux-musl
    python3 Scripts/llvm.py cross x86_64-linux-musl --step llvm     # deps already built

Everything is compiled by our own kcc against our own vendored sysroot, so a shipped
tree depends on nothing from the build host: no host glibc floor, no Visual Studio, no
Homebrew. One Linux machine produces every target.

Output: build/cross-llvm/<triple>/ (--out-root names another root, --src another LLVM
source tree and --native-bin another directory of host tablegens, so a second LLVM
version builds beside the shipping one without touching it)
    deps/prefix/        zlib, zstd (static) and mimalloc (override object), built first
    llvm/               the LLVM build tree (static .a, ThinLTO bitcode)

Shipping profile (max optimization, generic CPU, mimalloc):
    -O3, ThinLTO, -march=<floor> (x86-64-v2 by default: every x86-64 CPU since ~2009),
    --gc-sections + --icf=safe, static, mimalloc replacing the libc allocator in every
    executable (musl's own malloc is the slow part of a static musl compiler).

Host tools: the tablegens and clang come from this host's own shipping tree
(build/cross-llvm/<host_tree()>, linked into <out-root>/.tools/native; or --native-bin), so no
native sub-build runs. Where that tree does not exist yet, kcc builds the two tablegens first, into
<out-root>/.tools/tablegen. The tablegens must be the same LLVM version as the source. Archives use the llvm-ar beside kcc:
the objects are bitcode, and one from PATH may be an older LLVM that cannot index them.

Every compile, C, C++ and assembly, goes through kcc (LLVM is always
built by kcc; kcc assembles in-process). The default kcc is the one beside the
compiler build.py uses (find_kcc). build.py --release rewrites build/<host>/release, so a
release run passes --kcc rather than reading that tree.
"""
import argparse
import os
import platform
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# One backend list for every LLVM we build: the host build and each cross host must
# agree, or a tree for one host refuses a --target another accepts.
from llvm.host import EXPERIMENTAL_TARGETS, TARGETS, TOOL_HINTS

from common import ROOT, reporter

log, die = reporter("cross-llvm")

HOST_TRIPLE = "x86_64-linux-gnu"
# The shipping trees are the only LLVM builds kept: host tools come from the tree that runs here.
SHIPPING_ROOT = ROOT / "build" / "cross-llvm"
EXE = ".exe" if os.name == "nt" else ""
# What the LLVM cmake takes from LLVM_NATIVE_TOOL_DIR when cross-compiling (CLANG, clang_exe,
# the two TABLEGENs); with these present no NATIVE sub-build runs.
NATIVE_TOOLS = ("llvm-tblgen", "clang-tblgen", "clang")
# LLVM_BUILD_TOOLS=OFF and CLANG_BUILD_TOOLS=OFF leave every tool out of `all`, so each one
# the release needs is named: the clang driver, the two tools the tests use (llvm.py host's
# TEST_TOOLS), llvm-ar (a tree archives with its own tools) and llvm-symbolizer, which
# release.py package ships in every archive
NINJA_TARGETS = ["all", "clang", "llvm-nm", "llvm-objdump", "llvm-ar", "llvm-symbolizer"]

def src_llvm_version(src: Path) -> str:
    """major.minor.patch of the LLVM source tree, from cmake/Modules/LLVMVersion.cmake."""
    import re
    f = src / "cmake" / "Modules" / "LLVMVersion.cmake"
    if not f.is_file():
        die(f"{src} is not an LLVM source tree: no {f.relative_to(src)}")
    t = f.read_text()
    parts = [re.search(rf"set\(LLVM_VERSION_{k} (\d+)\)", t) for k in ("MAJOR", "MINOR", "PATCH")]
    if not all(parts):
        die(f"cannot read the LLVM version from {f}")
    return ".".join(m.group(1) for m in parts)


def tblgen_version(native_bin: Path) -> str:
    """The version `native_bin/llvm-tblgen` reports ("" when it cannot run)."""
    import re
    try:
        r = subprocess.run([str(native_bin / ("llvm-tblgen" + EXE)), "--version"], stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, text=True)
    except OSError:
        return ""
    m = re.search(r"LLVM version (\d+\.\d+\.\d+)", r.stdout)
    return m.group(1) if m else ""


def host_tree() -> "str | None":
    """The FAMILIES triple whose tree runs on this machine, or None when no shipping tree
    does. Its LLVM is the host's: tablegens for every cross build, lit's helper tools."""
    s, m = platform.system(), platform.machine()
    same = {m, {"arm64": "aarch64", "aarch64": "arm64"}.get(m, m)}
    return next((t for t, (system, arch, *_) in FAMILIES.items() if system == s and arch in same), None)


def source_id(src: Path) -> str:
    """The version and commit of an LLVM source tree."""
    r = subprocess.run(["git", "-C", str(src), "rev-parse", "HEAD"], capture_output=True, text=True)
    return f"{src_llvm_version(src)} {r.stdout.strip()}"


def build_tablegens(src: Path, triple: str, kcc: Path, out_root: Path, jobs: int) -> Path:
    """The two tablegens for a host with no LLVM tree yet, compiled by kcc for `triple`, which runs here. A
    plain build, not a cross one: LLVM's CMake would otherwise ask for tablegens to build tablegens with."""
    work = out_root / ".tools" / "tablegen"
    bld, logf = work / "build", work / "build.log"
    bld.mkdir(parents=True, exist_ok=True)
    ar, ranlib = (out_root / ".tools" / n for n in ("llvm-ar", "llvm-ranlib"))
    run(["cmake", "-G", "Ninja", "-S", src / "llvm", "-B", bld, "-DCMAKE_BUILD_TYPE=Release",
         *(f"-DCMAKE_{l}_COMPILER={kcc}" for l in ("C", "CXX", "ASM")),
         *(f"-DCMAKE_{l}_COMPILER_TARGET={triple}" for l in ("C", "CXX", "ASM")),
         f"-DCMAKE_ASM_FLAGS=--target={triple}", f"-DCMAKE_AR={ar}", f"-DCMAKE_RANLIB={ranlib}",
         *(["-DCMAKE_EXE_LINKER_FLAGS=-static"] if FAMILIES[triple][0] == "Linux" else []),
         *(["-DCMAKE_OSX_SYSROOT="] if FAMILIES[triple][0] == "Darwin" else []),
         "-DLLVM_ENABLE_PROJECTS=clang", "-DLLVM_TARGETS_TO_BUILD=X86", f"-DLLVM_HOST_TRIPLE={triple}",
         "-DLLVM_INCLUDE_TESTS=OFF", "-DLLVM_INCLUDE_EXAMPLES=OFF", "-DLLVM_INCLUDE_BENCHMARKS=OFF",
         "-DLLVM_ENABLE_ZLIB=OFF", "-DLLVM_ENABLE_ZSTD=OFF", "-DLLVM_ENABLE_LIBXML2=OFF",
         "-DLLVM_ENABLE_LIBEDIT=OFF", "-DLLVM_ENABLE_PLUGINS=OFF"], logfile=logf)
    run(["ninja", "-C", bld, f"-j{jobs}", "llvm-tblgen", "clang-tblgen"], logfile=logf)
    (work / "SOURCE").write_text(source_id(src))
    return bld / "bin"


def native_tools_dir(src: Path, native_bin: "Path | None", out_root: Path, kcc: Path, jobs: int) -> Path:
    """The host tool directory for building `src`. An explicit one must match the source
    version (a tblgen of another major reconfigures and wrecks the tree: dies). With none
    given, NATIVE_TOOLS of this host's shipping tree, linked into <out_root>/.tools/native; where
    there is no such tree, tablegens built here."""
    want = src_llvm_version(src)
    if native_bin is None:
        t = host_tree()
        have = SHIPPING_ROOT / t / "llvm" / "bin" if t else None
        own = out_root / ".tools" / "tablegen"
        # a tree that was built with these keeps them: ninja runs every tablegen step again for a newer binary
        if (own / "SOURCE").is_file() and (own / "SOURCE").read_text() == source_id(src):
            return own / "build" / "bin"
        if have is None or not (have / ("llvm-tblgen" + EXE)).exists() or tblgen_version(have) != want:
            if t is None:
                die(f"no host llvm-tblgen of LLVM {want} for {src}: no shipping tree runs on this host; "
                    "pass --native-bin")
            log(f"no llvm-tblgen of LLVM {want} for this host yet: building it with {kcc}")
            return build_tablegens(src, t, kcc, out_root, jobs)
        # links, never the tree's own files: rebuilding the host tree relinks them (lld writes a
        # new file and renames it), and the links keep the inodes a running tablegen reads
        native_bin = out_root / ".tools" / "native"
        native_bin.mkdir(parents=True, exist_ok=True)
        for n in NATIVE_TOOLS:
            s, d = have / (n + EXE), native_bin / (n + EXE)
            if d.exists() or d.is_symlink():
                d.unlink()
            try:
                os.link(s, d)
            except OSError:
                shutil.copy2(s, d)
    if not (native_bin / ("llvm-tblgen" + EXE)).exists():
        die(f"no llvm-tblgen in {native_bin}")
    got = tblgen_version(native_bin)
    if got != want:
        die(f"{native_bin}/llvm-tblgen is LLVM {got or '?'} but {src} is LLVM {want}: "
            "pass --native-bin with the tablegens built from that source")
    return native_bin


def point_link(link: Path, target: Path) -> None:
    """Makes `link` a symlink to `target`, leaving it alone when it already is one."""
    link.parent.mkdir(parents=True, exist_ok=True)
    if link.is_symlink() and os.readlink(link) == str(target):
        return
    if link.is_symlink() or link.exists():
        link.unlink()
    link.symlink_to(target)


def find_kcc() -> Path:
    """The kcc that builds LLVM: the one beside the seed (build.py find_kairo: $KAIRO_SEED,
    else build/<host>/release, else build/<host>/N-1, else PATH), else kcc on PATH. A
    release run rewrites build/<host>/release, so it passes --kcc."""
    sys.path.insert(0, str(ROOT))
    import build
    kairo = build.find_kairo(None, build.host_triple())
    kcc = kairo.parent / ("kcc" + build.EXE)
    if not kcc.exists():
        found = shutil.which("kcc")
        if not found:
            die(f"no kcc beside {kairo} and none on PATH; build one: python3 build.py kcc")
        kcc = Path(found)
    return kcc

# triple -> (CMAKE_SYSTEM_NAME, CMAKE_SYSTEM_PROCESSOR, CPU floor flags, unused)
#
# The floors are what a shipped binary may assume (generic, max
# optimized): x86-64-v2 (every x86-64 since ~2009), pentium4 for 32-bit x86 (SSE2),
# armv8-a, rv64gc, the sysroot's own armv7 hard-float default, apple-m1 for Apple
# silicon (every arm64 Mac).
#
# mimalloc needs nothing here: kcc links the Kairo runtime (Lib/rt, mimalloc inside) into
# every program it links, and on ELF that replaces malloc itself, so clang and lld get it
# like any kcc-built program; Windows keeps the CRT heap and Apple its malloc zones, the
# runtime's own policy (Lib/rt/mimalloc.c). A separate override object was a duplicate.
FAMILIES = {
    "x86_64-linux-musl":        ("Linux",   "x86_64",  ["-march=x86-64-v2"], True),
    "i686-linux-musl":          ("Linux",   "i686",    ["-march=pentium4", "-mtune=generic"], True),
    "aarch64-linux-musl":       ("Linux",   "aarch64", ["-march=armv8-a"], True),
    "armv7-linux-musl":         ("Linux",   "armv7",   [], True),
    "riscv64-linux-musl":       ("Linux",   "riscv64", ["-march=rv64gc"], True),
    "x86_64-windows-gnu":       ("Windows", "AMD64",   ["-march=x86-64-v2"], False),
    "i686-windows-gnu":         ("Windows", "X86",     ["-march=pentium4", "-mtune=generic"], False),
    "aarch64-windows-gnu":      ("Windows", "ARM64",   ["-march=armv8-a"], False),
    "armv7-windows-gnu":        ("Windows", "ARM",     [], False),
    "x86_64-unknown-freebsd":   ("FreeBSD", "amd64",   ["-march=x86-64-v2"], True),
    "aarch64-unknown-freebsd":  ("FreeBSD", "aarch64", ["-march=armv8-a"], True),
    "x86_64-unknown-netbsd":    ("NetBSD",  "x86_64",  ["-march=x86-64-v2"], True),
    "arm64-apple-macosx11.0":   ("Darwin",  "arm64",   ["-mcpu=apple-m1"], False),
    "x86_64-apple-macosx10.15": ("Darwin",  "x86_64",  ["-march=x86-64-v2"], False),
}


MUSL_THREAD_STACK = 8 << 20   # glibc's default; see write_toolchain


def run(argv, cwd=None, logfile=None) -> None:
    log(" ".join(map(str, argv)) if len(argv) < 12 else f"{argv[0]} ... ({len(argv)} args)")
    if logfile:
        with open(logfile, "a") as f:
            r = subprocess.run(list(map(str, argv)), cwd=cwd, stdout=f, stderr=subprocess.STDOUT)
    else:
        r = subprocess.run(list(map(str, argv)), cwd=cwd)
    if r.returncode != 0:
        die(f"command failed ({r.returncode}){f'; log {logfile}' if logfile else ''}")


def write_toolchain(path: Path, triple: str, kcc: Path, cpu_flags: list, extra_exe_ld: str) -> None:
    system, proc, _, _ = FAMILIES[triple]
    ar, ranlib = kcc.parent / ".tools" / "llvm-ar", kcc.parent / ".tools" / "llvm-ranlib"
    cpu = " ".join(cpu_flags)
    flags = f"{cpu} -ffunction-sections -fdata-sections".strip()
    ld = "-Wl,--gc-sections -Wl,--icf=safe" if system != "Darwin" else "-Wl,-dead_strip"
    if system in ("Linux", "FreeBSD", "NetBSD"):
        ld += " -static"
    if system == "Linux":
        # musl gives a new thread 128 KiB of stack (glibc: 8 MiB), and LLVM runs its
        # ThinLTO backend and pass pipelines on pool threads that recurse deep (BasicAA's
        # aliasCheck/aliasPHI/aliasGEP chain): a static musl kcc SIGSEGVed linking lld.
        # musl takes its default thread stack size from PT_GNU_STACK, which this sets.
        ld += f" -Wl,-z,stack-size={MUSL_THREAD_STACK}"
    # ASM gets --target spelled out: CMake does not identify kcc as an assembler ("ASM
    # compiler identification is unknown"), so it never applies CMAKE_ASM_COMPILER_TARGET,
    # and the BLAKE3 .S files came out as the host's ELF in a Windows build.
    path.write_text(f"""# generated by Scripts/llvm.py cross; do not edit
set(CMAKE_SYSTEM_NAME {system})
set(CMAKE_SYSTEM_PROCESSOR {proc})
set(CMAKE_C_COMPILER "{kcc}")
set(CMAKE_CXX_COMPILER "{kcc}")
set(CMAKE_ASM_COMPILER "{kcc}")
set(CMAKE_C_COMPILER_TARGET {triple})
set(CMAKE_CXX_COMPILER_TARGET {triple})
set(CMAKE_ASM_COMPILER_TARGET {triple})
set(CMAKE_ASM_FLAGS_INIT "--target={triple} {cpu}")
set(CMAKE_AR "{ar}")
set(CMAKE_RANLIB "{ranlib}")
set(CMAKE_C_FLAGS_INIT "{flags}")
set(CMAKE_CXX_FLAGS_INIT "{flags}")
set(CMAKE_EXE_LINKER_FLAGS_INIT "{extra_exe_ld} {ld}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
""")


def cmake_build(src: Path, bld: Path, toolchain: Path, args: list, targets: list, jobs: int, logfile: Path) -> None:
    bld.mkdir(parents=True, exist_ok=True)
    # The compilers come from the toolchain file, which CMake reads only into an EMPTY
    # cache: a cache from an older toolchain (the native-clang assembler, a
    # different kcc) silently keeps its compilers. Reconfigure from scratch when the
    # toolchain or the args changed; objects stay, and ninja rebuilds what they touch.
    key = toolchain.read_text() + "\0" + "\0".join(map(str, args))
    stamp = bld / ".kairo-configure"
    cache = bld / "CMakeCache.txt"
    if cache.exists() and (not stamp.exists() or stamp.read_text() != key):
        log(f"{bld.name}: toolchain or args changed since the last configure: clearing the CMake cache")
        cache.unlink()
        shutil.rmtree(bld / "CMakeFiles", ignore_errors=True)
    run(["cmake", "-G", "Ninja", "-S", src, "-B", bld, f"-DCMAKE_TOOLCHAIN_FILE={toolchain}",
         "-DCMAKE_BUILD_TYPE=Release", *args], logfile=logfile)
    stamp.write_text(key)
    run(["ninja", "-C", bld, f"-j{jobs}", *targets], logfile=logfile)


def build_deps(triple: str, out: Path, kcc: Path, march: list, jobs: int) -> None:
    prefix = out / "deps" / "prefix"
    (prefix / "lib").mkdir(parents=True, exist_ok=True)
    (prefix / "include").mkdir(parents=True, exist_ok=True)
    tc = out / "deps" / "toolchain.cmake"
    write_toolchain(tc, triple, kcc, march, "")
    logf = out / "deps" / "deps.log"

    # zlib 1.3.1's CMake always adds a shared target, which a static-only sysroot (musl)
    # cannot link: build just the static archive and copy it out.
    z = out / "deps" / "zlib"
    cmake_build(ROOT / "Lib/third_party/zlib", z, tc, [], ["zlibstatic"], jobs, logf)
    # libz.a on Unix, libzlibstatic.a under MinGW (zlib names its static target per OS).
    built = [p for p in (z / "libz.a", z / "libzlibstatic.a") if p.exists()]
    if not built:
        die(f"zlib built no static archive in {z}")
    shutil.copy2(built[0], prefix / "lib" / "libz.a")
    for h in ("zlib.h",):
        shutil.copy2(ROOT / "Lib/third_party/zlib" / h, prefix / "include" / h)
    shutil.copy2(z / "zconf.h", prefix / "include" / "zconf.h")

    zs = out / "deps" / "zstd"
    cmake_build(ROOT / "Lib/third_party/zstd/build/cmake", zs, tc,
                [f"-DCMAKE_INSTALL_PREFIX={prefix}", "-DZSTD_BUILD_SHARED=OFF", "-DZSTD_BUILD_STATIC=ON",
                 "-DZSTD_BUILD_PROGRAMS=OFF", "-DZSTD_BUILD_TESTS=OFF", "-DZSTD_BUILD_CONTRIB=OFF",
                 "-DZSTD_MULTITHREAD_SUPPORT=ON", "-DZSTD_LEGACY_SUPPORT=OFF"], ["install"], jobs, logf)

    log(f"deps ready in {prefix}")


def build_llvm(triple: str, out: Path, kcc: Path, march: list, jobs: int, link_jobs: int,
               src: Path, native_bin: Path,
               targets: list = None) -> None:
    system = FAMILIES[triple][0]
    prefix = out / "deps" / "prefix"
    if not (prefix / "lib" / "libzstd.a").exists():
        die("deps missing; run with --step deps first")
    bld = out / "llvm"
    tc = out / "llvm-toolchain.cmake"
    write_toolchain(tc, triple, kcc, march, "")
    lib = "lib"
    args = [
        "-DLLVM_ENABLE_PROJECTS=clang;lld",
        f"-DLLVM_TARGETS_TO_BUILD={TARGETS}",
        f"-DLLVM_EXPERIMENTAL_TARGETS_TO_BUILD={EXPERIMENTAL_TARGETS}",
        f"-DLLVM_HOST_TRIPLE={triple}",
        f"-DLLVM_DEFAULT_TARGET_TRIPLE={triple}",
        "-DLLVM_ENABLE_RTTI=ON", "-DLLVM_ENABLE_EH=ON",
        "-DLLVM_INCLUDE_TESTS=OFF", "-DLLVM_INCLUDE_EXAMPLES=OFF", "-DLLVM_INCLUDE_BENCHMARKS=OFF",
        "-DLLVM_BUILD_TOOLS=OFF", "-DCLANG_BUILD_TOOLS=OFF", "-DCLANG_TOOL_C_INDEX_TEST_BUILD=OFF",
        "-DLLVM_ENABLE_BINDINGS=OFF",
        "-DLLVM_BUILD_LLVM_DYLIB=OFF", "-DLLVM_LINK_LLVM_DYLIB=OFF", "-DBUILD_SHARED_LIBS=OFF",
        "-DLIBCLANG_BUILD_STATIC=ON",
        "-DLLVM_ENABLE_LTO=Thin", "-DLLVM_USE_LINKER=lld",
        f"-DLLVM_PARALLEL_LINK_JOBS={link_jobs}",
        # host tools from the native build: no NATIVE sub-build
        f"-DLLVM_NATIVE_TOOL_DIR={native_bin}",
        f"-DLLVM_TABLEGEN={native_bin / 'llvm-tblgen'}",
        f"-DCLANG_TABLEGEN={native_bin / 'clang-tblgen'}",
        "-DLLVM_ENABLE_ZLIB=FORCE_ON", "-DLLVM_ENABLE_ZSTD=FORCE_ON", "-DLLVM_USE_STATIC_ZSTD=ON",
        f"-DZLIB_INCLUDE_DIR={prefix / 'include'}", f"-DZLIB_LIBRARY={prefix / lib / 'libz.a'}",
        f"-Dzstd_INCLUDE_DIR={prefix / 'include'}", f"-Dzstd_LIBRARY={prefix / lib / 'libzstd.a'}",
        f"-Dzstd_STATIC_LIBRARY={prefix / lib / 'libzstd.a'}",
        f"-DCMAKE_FIND_ROOT_PATH={prefix}",
        "-DLLVM_ENABLE_LIBXML2=OFF", "-DLLVM_ENABLE_LIBEDIT=OFF", "-DLLVM_ENABLE_LIBPFM=OFF",
        "-DLLVM_ENABLE_FFI=OFF", "-DLLVM_ENABLE_CURL=OFF", "-DLLVM_ENABLE_HTTPLIB=OFF",
        "-DLLVM_ENABLE_TERMINFO=OFF",
    ]
    if system in ("Linux", "Windows", "FreeBSD", "NetBSD"):
        # Fully static executables; Apple has no static libSystem, and needs PIC.
        args += ["-DLLVM_BUILD_STATIC=ON", "-DLLVM_ENABLE_PIC=OFF"]
    if system == "Darwin":
        ver = triple.split("macosx", 1)[1]
        args += [f"-DCMAKE_OSX_DEPLOYMENT_TARGET={ver}", f"-DCMAKE_OSX_ARCHITECTURES={FAMILIES[triple][1]}"]
        # Plugin support exports the executables' symbols, which LLVM spells
        # --export-dynamic once it sees an lld linker; ld64.lld only knows -export_dynamic
        # ("unknown argument", the clang-22 link). A static LLVM loads no plugins anyway.
        args += ["-DLLVM_ENABLE_PLUGINS=OFF", "-DCLANG_PLUGIN_SUPPORT=OFF"]
        # lli's child target links with -rdynamic, which kcc still spells as ELF's
        # --export-dynamic for ld64; the toolchain ships no lli.
        args += ["-DLLVM_TOOL_LLI_BUILD=OFF"]
    if system in ("Darwin", "Windows"):
        # libLTO / libRemarks are shared libraries a static toolchain never loads, and kcc
        # does not yet take Apple's -dynamiclib: libLTO.dylib linked as an
        # executable ("undefined symbol: main").
        args += ["-DLLVM_TOOL_LTO_BUILD=OFF", "-DLLVM_TOOL_REMARKS_SHLIB_BUILD=OFF"]
    cmake_build(src / "llvm", bld, tc, args, targets or NINJA_TARGETS, jobs, out / "llvm.log")
    log(f"llvm ready in {bld}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("triple", choices=sorted(FAMILIES))
    ap.add_argument("triples", nargs="*", help="more triples, built in order after the first")
    ap.add_argument("--kcc", help="the kcc that compiles everything (default: the one beside build.py's seed: "
                                  "$KAIRO_SEED, else build/<host>/release/bin, else build/<host>/N-1/bin, "
                                  "else kcc on PATH)")
    ap.add_argument("--march", help="override the CPU floor flags, e.g. '-march=x86-64-v3'")
    ap.add_argument("--step", choices=["all", "deps", "llvm"], default="all")
    ap.add_argument("--src", default=str(ROOT / "Lib" / "llvm-runtimes"),
                    help="the LLVM source tree (the llvm-project root; default Lib/llvm-runtimes)")
    ap.add_argument("--out-root", default=str(ROOT / "build" / "cross-llvm"),
                    help="where <triple>/ is built (default build/cross-llvm)")
    ap.add_argument("--native-bin", default=None,
                    help="host llvm-tblgen / clang-tblgen / clang of the SAME LLVM version as --src; refused "
                         "when the version differs (default: this host's shipping tree, "
                         "build/cross-llvm/<triple>/llvm/bin, else built first)")
    ap.add_argument("-j", "--jobs", type=int, default=os.cpu_count() or 8,
                    help="the TOTAL job budget; with --parallel N each build gets jobs/N")
    ap.add_argument("--link-jobs", type=int, default=None,
                    help="concurrent links per build (default 2, or 1 with --parallel > 1); each "
                         "ThinLTO link is itself multi-threaded and large")
    ap.add_argument("--parallel", type=int, default=3, metavar="N",
                    help="build up to N triples at once, splitting -j between them (default 3); "
                         "1 builds them in order, as before")
    ap.add_argument("--ninja-targets", default=",".join(NINJA_TARGETS),
                    help="comma-separated ninja targets of the LLVM step (default: %(default)s); "
                         "with --out-root, builds one tool without touching the shipping LLVM")
    ap.add_argument("--log-dir", default=None,
                    help="with --parallel > 1: one <triple>.log per build here")
    a = ap.parse_args()
    out_root = Path(os.path.abspath(a.out_root))
    src = Path(os.path.abspath(a.src))
    missing = [t for t in ("cmake", "ninja") if not shutil.which(t)]
    if missing:
        die(f"{' and '.join(missing)} not found on PATH:\n{TOOL_HINTS.get(platform.system(), '')}")
    empty = [d for d in ("Lib/llvm-runtimes", "Lib/third_party/zlib", "Lib/third_party/zstd")
             if not any((ROOT / d).glob("*"))]
    if empty and a.src == ap.get_default("src"):
        die(f"not checked out: {', '.join(empty)}. Run python3 Scripts/ci.py submodules {' '.join(empty)}")
    if a.log_dir is None:
        a.log_dir = str(out_root / "logs")
    # the real file, not a link on PATH: llvm-ar is beside it
    real = Path(os.path.realpath(a.kcc or find_kcc()))
    if not real.exists():
        die(f"no kcc at {real}")
    # CMake bakes the compiler path into the configure (and cmake_build's stamp), so a
    # kcc that moved between runs (another release tree, a --kcc) would rebuild all of LLVM. Every
    # build goes through one fixed link instead, repointed at whichever kcc this run
    # uses; kcc finds its tree from the real binary, not the link.
    kcc = out_root / ".kcc"
    point_link(kcc, real)
    # the archiver comes from kcc's own tree, through links fixed the same way; llvm-ar is
    # ranlib when its name says so (stem, so a leading-dot name would not count)
    ar = real.parent / ("llvm-ar" + (".exe" if real.suffix == ".exe" else ""))
    if not ar.exists():
        die(f"no llvm-ar beside {real}")
    point_link(out_root / ".tools" / "llvm-ar", ar)
    point_link(out_root / ".tools" / "llvm-ranlib", ar)
    log(f"kcc: {real}")
    native_bin = native_tools_dir(src, Path(os.path.abspath(a.native_bin)) if a.native_bin else None, out_root, kcc,
                                  a.jobs)
    triples = list(dict.fromkeys([a.triple] + a.triples))
    for t in triples:
        if t not in FAMILIES:
            die(f"unknown triple {t} (known: {', '.join(FAMILIES)})")
    n = max(1, min(a.parallel, len(triples)))
    if n > 1:
        run_parallel(triples, n, a, real, src, out_root, native_bin)
        return
    link_jobs = a.link_jobs if a.link_jobs is not None else 2
    for t in triples:
        march = a.march.split() if a.march else FAMILIES[t][2]
        out = out_root / t
        out.mkdir(parents=True, exist_ok=True)
        log(f"{t}: kcc {kcc}, floor {' '.join(march) or '(sysroot default)'}, -j{a.jobs}, link jobs {link_jobs}")
        if a.step in ("all", "deps"):
            build_deps(t, out, kcc, march, a.jobs)
        if a.step in ("all", "llvm"):
            build_llvm(t, out, kcc, march, a.jobs, link_jobs, src, native_bin,
                       [x for x in a.ninja_targets.split(",") if x])


def run_parallel(triples: list, n: int, a, kcc: Path, src: Path, out_root: Path, native_bin: Path) -> None:
    """N builds at once, each a child run of this command for one triple with jobs/N
    compile jobs. The budget is split, not multiplied: three -j24 ninjas on 24 threads
    thrash, and three ThinLTO links at full width are what exhausts RAM. Links default
    to one per build here for the same reason. Each child writes its own log, so a
    failure names its triple and the others keep going; the run fails at the end if
    any did."""
    jobs = max(1, a.jobs // n)
    link_jobs = a.link_jobs if a.link_jobs is not None else 1
    logs = Path(a.log_dir)
    logs.mkdir(parents=True, exist_ok=True)
    log(f"{len(triples)} builds, {n} at a time, -j{jobs} and {link_jobs} link job(s) each; logs in {logs}")

    def one(t: str):
        argv = [sys.executable, str(ROOT / "Scripts" / "llvm.py"), "cross", t, "--parallel", "1", "--kcc", str(kcc),
                "--step", a.step, "-j", str(jobs), "--link-jobs", str(link_jobs),
                "--src", str(src), "--out-root", str(out_root), "--native-bin", str(native_bin),
                "--ninja-targets", a.ninja_targets]
        if a.march:
            argv.append(f"--march={a.march}")
        logfile = logs / f"{t}.log"
        log(f"{t}: started (log {logfile})")
        t0 = time.monotonic()
        with open(logfile, "w") as f:
            rc = subprocess.run(argv, stdout=f, stderr=subprocess.STDOUT).returncode
        secs = time.monotonic() - t0
        log(f"{t}: {'done' if rc == 0 else f'FAILED ({rc})'} in {secs / 60:.1f} min")
        return t, rc, secs

    with ThreadPoolExecutor(max_workers=n) as pool:
        results = list(pool.map(one, triples))
    log("summary:")
    for t, rc, secs in results:
        log(f"  {t:28} {'ok' if rc == 0 else f'FAILED ({rc})':12} {secs / 60:6.1f} min")
    failed = [t for t, rc, _ in results if rc != 0]
    if failed:
        die(f"{len(failed)} build(s) failed: {', '.join(failed)} (logs in {logs})")
