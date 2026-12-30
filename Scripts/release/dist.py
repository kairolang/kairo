"""One-run release: build the 14 hosts, package them, smoke the host archive, write SHA256SUMS
and fill the checksums into the release notes.

    python3 Scripts/release.py dist 0.3.3                       # every step, all 14 targets
    python3 Scripts/release.py dist 0.3.3 --dry-run             # print the plan (preflight reads only), run nothing
    python3 Scripts/release.py dist 0.3.3 --targets x86_64-linux-musl,i686-windows-gnu
    python3 Scripts/release.py dist 0.3.3 --resume              # skip what a stamp says was done at this commit
    python3 Scripts/release.py dist 0.3.3 --bump                # first: set the version in build.py, one signed commit
    python3 Scripts/release.py dist --rehearse build/rehearse1 --targets aarch64-linux-musl   # real steps, one target,
                                                        # all under build/rehearse1, no lock, no dist/
    python3 Scripts/release.py dist --self-check                # unit checks of the notes fill and the stamps

Steps, in order:
  preflight   release branch, version strings, clean tracked tree, CI seed, every target's cross LLVM
              at the fork commit the tree pins, the sysroot share, free disk and RAM; takes
              build/EXCLUSIVE.lock for the whole run
  build       the host first, then the other targets in --jobs lanes: build.py --single --release
              --version-kind release --stale-llvm=use, each into build/dist-<version>/<triple>
              (a cross LLVM tree is linked as it is, never rebuilt); log per target in
              build/dist-<version>/logs/
  symbolizer  a host whose tree and cross LLVM lack llvm-symbolizer takes the previous release's
              (from dist/<prev>/, same LLVM pin)
  package     Scripts/release.py package, one host at a time, then SHA256SUMS
  smoke       unpack the host archive, kairo --version, Scripts/release.py smoke, and each archive's
              file list against the previous release's
  notes       checksum table between <!-- dist:checksums:begin --> and <!-- dist:checksums:end -->
              in <out>/RELEASE_NOTES.md (idempotent), and <out>/GITHUB_RELEASE.md

Nothing is pushed, tagged or uploaded. The release date, the tag and "gh release create" stay manual.
Once the archives are up as a pre-release, .github/workflows/archive-smoke.yml tests the nine hosts
no CI job runs: gh workflow run archive-smoke.yml -f version=<version>.
Output: dist/<version> (--out), build trees and logs: build/dist-<version>.
"""
import argparse
import contextlib
import io
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from common import ROOT, version_key
from common import git as git_out
from llvm import component_ld as bcl, cross
from release import package as pkg

HOST = "x86_64-linux-musl"
TOOLS = ["kairo", "kcc", "kld", "kfmt", "ksys", "kals", "ktextract"]
BEGIN = "<!-- dist:checksums:begin -->"
END = "<!-- dist:checksums:end -->"
# Fork commit of the LLVM the previous release's archives (and their llvm-symbolizer) came from.
PREV_LLVM_PIN = "e64a70a85b5a"
BUILD_PEAK = 8 << 30        # the largest build process
GiB = 1 << 30
LANES_CAP = 3
PLATFORM = {
    "x86_64-linux-musl": "Linux, x86-64", "i686-linux-musl": "Linux, 32-bit x86 (Pentium 4 class or newer)",
    "aarch64-linux-musl": "Linux, 64-bit Arm", "armv7-linux-musl": "Linux, 32-bit Arm (ARMv7 or newer)",
    "riscv64-linux-musl": "Linux, RISC-V 64", "x86_64-unknown-freebsd": "FreeBSD, x86-64",
    "aarch64-unknown-freebsd": "FreeBSD, 64-bit Arm", "x86_64-unknown-netbsd": "NetBSD, x86-64",
    "x86_64-windows-gnu": "Windows, x86-64", "i686-windows-gnu": "Windows, 32-bit x86",
    "aarch64-windows-gnu": "Windows, 64-bit Arm", "armv7-windows-gnu": "Windows, 32-bit Arm",
    "x86_64-apple-macosx10.15": "macOS 10.15 or newer, Intel",
    "arm64-apple-macosx11.0": "macOS 11 or newer, Apple silicon",
}
LOCK = ROOT / "build" / "EXCLUSIVE.lock"
DRY = False
COUNT = {"cmd": 0, "py": 0}    # "view": the Apple seed view was already planned (dry run)
PROCS: set[subprocess.Popen] = set()
STOP = False               # a signal came: run() starts nothing more
PLOCK = threading.RLock()


def say(m: str) -> None:
    print(f"[{time.strftime('%H:%M:%S')}] {m}", flush=True)


def die(m: str) -> None:
    say(f"ERROR: {m}")
    sys.exit(1)


def rel(p) -> str:
    try:
        return str(Path(p).relative_to(ROOT))
    except ValueError:
        return str(p)


def py_step(m: str) -> None:
    """A step done in this process: printed in a dry run, counted apart from external commands."""
    COUNT["py"] += 1
    if DRY:
        say(f"  # {m}")


def run(argv: list, label: str, log: Path | None = None) -> int:
    """One external command in the repo root, output to log (or ours). A dry run prints it."""
    line = shlex.join(str(x) for x in argv) + (f" > {rel(log)} 2>&1" if log else "")
    COUNT["cmd"] += 1
    if DRY:
        say(f"  {label}$ {line}")
        return 0
    say(f"{label}$ {line}")
    lf = open(log, "wb") if log else None
    try:
        # own process group: stop_children() takes build.py's compiler children down with it
        with PLOCK:
            stopped()
            p = subprocess.Popen([str(x) for x in argv], cwd=ROOT, stdout=lf, stderr=subprocess.STDOUT if lf else None,
                                 start_new_session=True)
            PROCS.add(p)
            if STOP:
                stop_children()     # the signal came while p started
        rc = p.wait()
        with PLOCK:
            PROCS.discard(p)
        stopped()
        return rc
    finally:
        if lf:
            lf.close()


def stop_children(*_) -> None:
    """SIGINT and SIGTERM handler: every running build gets SIGTERM and none starts after it. It does not raise:
    whoever waits for a build sees it end first, then stopped() exits (the finally in main() drops the lock)."""
    global STOP
    STOP = True
    with PLOCK:
        for p in PROCS:
            try:
                os.killpg(p.pid, signal.SIGTERM)
            except OSError:
                pass


def stopped() -> None:
    if STOP:
        sys.exit(143)


def git(*args: str) -> str:
    return git_out(*args, check=False).strip()


# --- version, previous release ---------------------------------------------------------

def build_version() -> str:
    m = re.search(r'^KAIRO_VERSION = "([^"]+)"', (ROOT / "build.py").read_text(), re.M)
    return m.group(1) if m else ""


def previous_release(ver: str) -> str:
    """The newest dist/<x.y.z> below ver that holds the host archive."""
    found = [d.name for d in (ROOT / "dist").glob("[0-9]*.[0-9]*.[0-9]*")
             if re.fullmatch(r"\d+\.\d+\.\d+", d.name) and version_key(d.name) < version_key(ver)
             and (d / archive_name(HOST, d.name)).is_file()]
    return max(found, key=version_key, default="")


def archive_name(t: str, ver: str) -> str:
    return f"kairo-{ver}-{t}{pkg.archive_suffix(t)}"


def bump(ver: str) -> None:
    cur = build_version()
    if not cur:
        die("build.py has no KAIRO_VERSION line")
    py_step(f"set KAIRO_VERSION {cur} -> {ver}")
    py_step(f'git commit -S -m "[Build] Version {ver}" -- build.py')
    if DRY or cur == ver:
        return
    b = ROOT / "build.py"
    b.write_text(re.sub(r'^KAIRO_VERSION = "[^"]+"', f'KAIRO_VERSION = "{ver}"', b.read_text(), count=1, flags=re.M))
    if subprocess.run(["git", "-C", str(ROOT), "commit", "-S", "-q", "-m", f"[Build] Version {ver}", "--",
                       "build.py"]).returncode:
        die("the version commit failed (signing key?)")
    say(f"committed {git('log', '-1', '--format=%h %s')}")


# --- stamps (--resume) -----------------------------------------------------------------

def read_stamp(path: Path) -> dict:
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return {}


def stage_done(stamp: dict, stage: str, commit: str, present: bool) -> bool:
    """A stage is done when its stamp names this commit and its product is still on disk."""
    return bool(stamp.get(stage)) and stamp.get("commit") == commit and present


def write_stamp(path: Path, commit: str, **fields) -> None:
    """Sets fields in the stamp, keeping the others of the same commit (a stamp of another commit starts over)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    old = read_stamp(path)
    keep = old if old.get("commit") == commit else {}
    path.write_text(json.dumps({**keep, "commit": commit, **fields}) + "\n")


# --- release notes ---------------------------------------------------------------------

def read_sums(path: Path) -> dict[str, str]:
    """SHA256SUMS as {archive name: hex digest}."""
    pairs = (l.split(None, 1) for l in path.read_text().splitlines() if l.strip())
    return {n.strip(): h for h, n in pairs}


def checksum_table(ver: str, targets: list[str], sums: dict[str, str], out: Path) -> str:
    rows = ["| Archive | Host | Size | SHA-256 |", "| --- | --- | ---: | --- |"]
    for t in targets:
        n = archive_name(t, ver)
        size = f"{(out / n).stat().st_size / (1 << 20):.1f} MiB" if (out / n).is_file() else "-"
        rows.append(f"| `{n}` | {PLATFORM.get(t, t)} | {size} | `{sums.get(n, 'missing')}` |")
    return "\n".join(rows)


def fill_notes(text: str, table: str) -> str:
    """Puts table between the markers; adds the markers once (before "## Features", else the
    first "## " heading, else at the end) when the notes have none. Running it again changes nothing."""
    block = f"{BEGIN}\n{table}\n{END}"
    if (BEGIN in text) != (END in text):
        die("the release notes hold one dist:checksums marker without the other")
    if BEGIN in text:
        return re.sub(re.escape(BEGIN) + ".*?" + re.escape(END), lambda m: block, text, count=1, flags=re.S)
    section = f"## Downloads and checksums\n\n{block}\n\n"
    m = re.search(r"^## Features$", text, re.M) or re.search(r"^## ", text, re.M)
    return text[:m.start()] + section + text[m.start():] if m else text.rstrip("\n") + "\n\n" + section


def write_notes(ver: str, targets: list[str], out: Path) -> None:
    notes = out / "RELEASE_NOTES.md"
    py_step(f"fill {rel(notes)} between the dist:checksums markers; write {rel(out / 'GITHUB_RELEASE.md')}")
    if DRY:
        return
    src = ROOT / "dist" / ver / "RELEASE_NOTES.md"
    if not notes.is_file():
        if src.is_file():
            shutil.copyfile(src, notes)
        else:       # a rehearsal of a version with no notes yet
            notes.write_text("## Features\n")
    sums = read_sums(out / "SHA256SUMS")
    table = checksum_table(ver, targets, sums, out)
    new = fill_notes(notes.read_text(), table)
    notes.write_text(new)
    sumtext = "".join(f"{h}  {n}\n" for n, h in sorted(sums.items()))
    (out / "GITHUB_RELEASE.md").write_text(new.rstrip("\n") + f"\n\n## SHA256SUMS\n\n~~~\n{sumtext}~~~\n")


# --- preflight -------------------------------------------------------------------------

def du(p: Path) -> int:
    r = subprocess.run(["du", "-sb", str(p)], capture_output=True, text=True)
    return int(r.stdout.split()[0]) if r.returncode == 0 and r.stdout.split() else 0


def estimate(ctx: dict) -> int:
    """Bytes the run adds: per target its tree, its object cache and its archive (staging is
    hard-linked), sized from the last build of that target and the previous release's archive.
    A target whose build a --resume keeps counts its archive only."""
    need = 5 * GiB
    for t in ctx["targets"]:
        old = ROOT / "build" / t / "release"
        tree = du(old) if old.is_dir() else 3 * GiB
        prev = ROOT / "dist" / ctx["prev"] / archive_name(t, ctx["prev"]) if ctx["prev"] else None
        arc = prev.stat().st_size if prev and prev.is_file() else GiB * 7 // 10
        built = stage_done(read_stamp(ctx["work"] / "stamps" / f"{t}.json"), "built", ctx["commit"],
                           (ctx["work"] / t / "bin").is_dir()) if ctx["resume"] else False
        need += arc + (0 if built else tree + tree * 15 // 100)
    return need


def rehearse_dir(p: Path) -> Path:
    """A rehearsal's directory: it must lie under build/, so nothing of it can reach dist/ or the tree."""
    p = p.resolve()
    if (ROOT / "build").resolve() not in p.parents:
        die(f"--rehearse {p}: the directory must be under {rel(ROOT / 'build')}/")
    return p


def lanes_for(jobs: int) -> int:
    m = pkg.meminfo()
    avail = m.get("MemAvailable", 0)
    fit = max(1, int((avail - 4 * GiB) // BUILD_PEAK)) if avail else 1
    return jobs or max(1, min(LANES_CAP, (os.cpu_count() or 1) // 8, fit))


def component_ld_preflight(ctx: dict, check) -> None:
    """What llvm.py component-ld needs for each host that still lacks wasm-component-ld."""
    stamp = lambda t: read_stamp(ctx["work"] / "stamps" / f"{t}.json")
    need = [t for t in ctx["targets"] if not (ctx["resume"] and stage_done(stamp(t), "component_ld", ctx["commit"], component_ld_exe(ctx, t).is_file()))]
    if not need:
        return
    unmapped = [t for t in need if not cld_buildable(t)]
    check("wasm-component-ld buildable for every host", not unmapped or ctx["allow_no_component_ld"],
          f"llvm.py component-ld has no Rust target for {', '.join(unmapped)} (rustc has no mingw arm32 target); "
          f"--allow-missing-component-ld ships them without it")
    mapped = [t for t in need if cld_buildable(t)]
    if not mapped:
        return
    check("cargo on PATH", shutil.which("cargo") is not None, "wasm-component-ld is built with cargo")
    r = subprocess.run(["rustc", "--print", "sysroot"], capture_output=True, text=True)
    libs = Path(r.stdout.strip()) / "lib" / "rustlib" if r.returncode == 0 else None
    absent = [f"{bcl.TARGETS[t][0]} (rustup target add {bcl.TARGETS[t][0]})" for t in mapped
              if bcl.linker_kind(t) != "darwin" and (not libs or not (libs / bcl.TARGETS[t][0]).is_dir())]
    check("Rust targets installed", not absent, "missing " + "; ".join(absent))
    viakcc = [t for t in mapped if bcl.linker_kind(t) == "kcc"]
    if viakcc:
        kcc = component_ld_kcc(ctx)
        check("kcc to link the BSD and macOS wasm-component-ld", HOST in ctx["targets"] or kcc.is_file(),
              f"{kcc} is missing and {HOST} is not among the targets that build it", str(kcc))
    win = [t for t in mapped if bcl.TARGETS[t][1] == "mingw"]
    if win:
        mingw = Path(ctx["llvm_mingw"]) if ctx["llvm_mingw"] else None
        miss = [t for t in win if not (mingw and (mingw / "bin" / f"{bcl.TARGETS[t][0].split('-')[0]}-w64-mingw32-clang").is_file())]
        check("llvm-mingw for the Windows hosts", not miss,
              f"no clang for {', '.join(miss)} in --llvm-mingw / $LLVM_MINGW ({ctx['llvm_mingw']})")


def share_preflight(share: Path, triple: str, check) -> None:
    """Stages the share the way an archive does (registry hashes, links, one license dir per input)
    and runs the license collection over it, so a missing input or license fails before any build."""
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="dist-preflight-") as d:
        try:
            pkg.stage_share_tree(Path(d), share, overlays=False)
        except SystemExit:
            return check("share staging", False, "see the line above")
        check("share staging", True)
        errs = pkg.licenses.collect(Path(d), triple)
        check("share licenses", not errs, "; ".join(errs))


def stale_llvm(targets: list, cross: Path | None = None) -> str:
    """Which of `targets` have a cross LLVM of another fork commit than the tree pins, and the
    command that fixes it; "" when none has. The tools compile against the pinned fork's headers
    (build.py cross_llvm_args), so an older library in the link is a mixed LLVM in the archive."""
    sys.path.insert(0, str(ROOT))
    import build
    pinned = build.pinned_llvm_commit()
    if not pinned:
        return "git does not say which fork commit Lib/llvm-runtimes pins"
    built = {t: build.cross_llvm_built_commit(t, cross) for t in targets}
    stale = [t for t in targets if built[t] != pinned]
    if not stale:
        return ""
    return (f"the tree pins {pinned[:12]}, built are "
            + ", ".join(f"{t} at {built[t][:12] or 'an unknown commit'}" for t in stale)
            + f"; run python3 Scripts/llvm.py cross {' '.join(stale)}")


def preflight(a, ctx: dict) -> list[str]:
    ver, targets = ctx["ver"], ctx["targets"]
    bad: list[str] = []

    def check(name: str, ok: bool, detail: str = "", info: str = "") -> None:
        """detail says what is wrong (shown on failure only), info what was found (shown on success)."""
        shown = detail if not ok else info
        say(f"  {'ok  ' if ok else 'FAIL'} {name}" + (f": {shown}" if shown else ""))
        if not ok:
            bad.append(f"{name}: {detail}" if detail else name)

    if ctx["rehearse"]:
        say(f"  --    branch, version strings and clean tree are not checked: a rehearsal (version {ver} from build.py)")
    else:
        want_branch = "release/" + ".".join(ver.split(".")[:2]) + ".x"
        check("branch", git("branch", "--show-current") == want_branch, f"on {git('branch', '--show-current')!r}, want {want_branch}")
        if a.bump:
            check("version strings", True, info=f"--bump sets {ver} (build.py says {build_version()})")
        else:
            check("version strings", build_version() == ver, f"build.py says {build_version()!r} (run with --bump)")
        dirty = git("status", "--porcelain", "--untracked-files=no", "--ignore-submodules=all", "--", ".", ":!Compiler/Spec")
        check("tracked tree clean", not dirty, dirty.replace("\n", "; ")[:200])
        why = pkg.installer_key_problem(pkg.INSTALLER.read_text())
        check("installer signing key", not why, why or "")
    untracked = git("ls-files", "--others", "--exclude-standard", "--", "Lib/builtin", "Lib/std", "Lib/rt")
    check("no untracked file that would ship in lib/", not untracked or a.allow_untracked,
          untracked.replace("\n", "; ")[:200] + " (--allow-untracked ships them)")
    seed = ctx["seed"]
    check("CI seed", seed.is_file() and os.access(seed, os.X_OK), f"{seed} is not executable", str(seed))
    check("no EXCLUSIVE.lock", not LOCK.exists(), f"{rel(LOCK)} exists: another exclusive build is running")
    missing = [t for t in targets if not (ROOT / "build" / "cross-llvm" / t / "llvm" / "lib" / "libLLVMCore.a").is_file()]
    check("cross LLVM trees", not missing, "missing build/cross-llvm/" + ", ".join(missing) + " (this script never builds one)")
    stale = stale_llvm([t for t in targets if t not in missing])
    check("cross LLVM commit", not stale, stale)
    share = ctx["share"]
    check("sysroot share", share.is_dir(), f"{share} is missing", str(share))
    check("sdk overlays", (ROOT / "build" / "sdk-overlays").is_dir(), "build/sdk-overlays")
    if share.is_dir():
        try:
            pkg.check_share_version(share)
            check("share LLVM version", True)
        except SystemExit:
            check("share LLVM version", False, "see the line above")
        else:
            share_preflight(share, targets[0], check)
    try:
        check("llvm-objcopy", True, info=pkg.objcopy())
    except SystemExit:
        check("llvm-objcopy", False, "release.py package strips with it")
    for tool in ("xz", "tar"):
        check(f"{tool} on PATH", shutil.which(tool) is not None)
    if not ctx["rehearse"]:
        check("release notes", (ROOT / "dist" / ver / "RELEASE_NOTES.md").is_file() or (ctx["out"] / "RELEASE_NOTES.md").is_file(),
              f"dist/{ver}/RELEASE_NOTES.md")
    component_ld_preflight(ctx, check)
    lacking = [t for t in targets if not pkg.find_tool(t, "llvm-symbolizer", ctx["work"] / t)]
    if lacking:
        pin = git("-C", "Lib/llvm-runtimes", "rev-parse", "--short=12", "HEAD")
        no_arc = [t for t in lacking if not (ROOT / "dist" / ctx["prev"] / archive_name(t, ctx["prev"] or "-")).is_file()]
        check("llvm-symbolizer for " + ", ".join(lacking), pin == PREV_LLVM_PIN and not no_arc,
              f"taken from dist/{ctx['prev']}; LLVM pin {pin} must be {PREV_LLVM_PIN}; no archive for: {', '.join(no_arc) or 'none'}")
    check("license sources", pkg.licenses.DEB.is_dir(), f"{pkg.licenses.DEB} is missing (KAIRO_SYSROOTS_DIR names the kairo-sysroots checkout)")
    check("sysroot roots", (ctx["roots"] / "manifest.json").is_file(), f"no manifest.json in {ctx['roots']} (--roots)", str(ctx["roots"]))
    if any("apple" in t for t in targets) and not (ROOT / "build" / "seed-ci-darwin" / "bin" / "kairo").exists():
        check("Apple root for the seed view", (ctx["roots"] / "x86_64-apple-macosx").is_dir(), str(ctx["roots"]))
    # The build trees are most of the estimate, and build/dist-<version> may be a link to another disk.
    free = shutil.disk_usage(ctx["work"] if ctx["work"].exists() else ROOT).free
    need = estimate(ctx)
    check("disk", free >= need, f"{free / GiB:.0f} GiB free, about {need / GiB:.0f} GiB needed (free space or drop old build trees)",
          f"{free / GiB:.0f} GiB free, about {need / GiB:.0f} GiB needed")
    m = pkg.meminfo()
    avail = m.get("MemAvailable", 0)
    ram = f"{avail / GiB:.0f} GiB available, {ctx['lanes']} lane(s) x {BUILD_PEAK / GiB:.0f} GiB + 4 GiB"
    check("RAM", not avail or avail >= ctx["lanes"] * BUILD_PEAK + 4 * GiB, ram, ram)
    busy = subprocess.run(["pgrep", "-f", f"{ctx['work']}/"], capture_output=True).returncode == 0
    check("nothing runs from the build trees", not busy, f"a process runs from {ctx['work']}")
    return bad


# --- build -----------------------------------------------------------------------------

def seed_for(ctx: dict, t: str) -> Path:
    """The CI seed ships no Apple root (an SDK is never redistributed), so an Apple host builds with
    a hard-linked view of the seed whose sysroot is the local roots, which hold the Apple ones."""
    if "apple" not in t:
        return ctx["seed"]
    view = ROOT / "build" / "seed-ci-darwin"
    if not (view / "bin" / "kairo").exists() and not (DRY and "view" in COUNT):
        COUNT["view"] = 1
        py_step(f"make {rel(view)}: hard-linked copy of {rel(ctx['seed'].parent.parent)} with sysroot -> {rel(ctx['roots'])}")
        if not DRY:
            shutil.copytree(ctx["seed"].parent.parent, view, symlinks=True, copy_function=os.link)
            (view / "sysroot").rename(view / "sysroot.seed")
            (view / "sysroot").symlink_to(os.path.relpath(ctx["roots"], view))
    return view / "bin" / "kairo"


def ensure_symbolizer(ctx: dict, t: str) -> None:
    """llvm-symbolizer of the previous release's archive, for a host whose cross LLVM never built one."""
    tree = ctx["work"] / t
    if pkg.find_tool(t, "llvm-symbolizer", tree):
        return
    exe = pkg.exe_suffix(t)
    arc = ROOT / "dist" / ctx["prev"] / archive_name(t, ctx["prev"])
    member = f"kairo-{ctx['prev']}-{t}/bin/llvm-symbolizer{exe}"
    py_step(f"{t}: llvm-symbolizer{exe} from {rel(arc)}")
    if DRY:
        return
    dst = tree / "bin" / f"llvm-symbolizer{exe}"
    if arc.suffix == ".zip":
        with zipfile.ZipFile(arc) as z, z.open(member) as src, open(dst, "wb") as f:
            shutil.copyfileobj(src, f)
    else:
        xz = subprocess.Popen(["xz", "-T0", "-dc", str(arc)], stdout=subprocess.PIPE)
        with tarfile.open(fileobj=xz.stdout, mode="r|") as tf:
            for m in tf:
                if m.name == member:
                    with open(dst, "wb") as f:
                        shutil.copyfileobj(tf.extractfile(m), f)
                    break
            else:
                die(f"{member} is not in {arc.name}")
        xz.kill()
        xz.wait()
    dst.chmod(0o755)


def cld_buildable(t: str) -> bool:
    """llvm.py component-ld can build it here: the tree has a Rust target (armv7-windows-gnu has none)."""
    return t in bcl.TARGETS


def component_ld_kcc(ctx: dict) -> Path:
    """The kcc that links the BSD and macOS builds: the host tree this run builds, else the installed one."""
    built = ctx["work"] / HOST / "bin" / "kcc"
    return built if HOST in ctx["targets"] else bcl.HOST_KCC


def component_ld_exe(ctx: dict, t: str) -> Path:
    return ctx["work"] / t / "bin" / ("wasm-component-ld" + pkg.exe_suffix(t))


def ensure_component_ld(ctx: dict, t: str, lane: str) -> bool:
    """wasm-component-ld (kld links a wasm32-wasip2 component with it) built for the host by
    Scripts/llvm.py component-ld, then copied into the tree's bin/ where release.py package looks.
    A host with no Rust target of its own (and --allow-missing-component-ld) ships without it."""
    if not cld_buildable(t) and ctx["allow_no_component_ld"]:
        return True
    stamp, exe = ctx["work"] / "stamps" / f"{t}.json", component_ld_exe(ctx, t)
    if ctx["resume"] and stage_done(read_stamp(stamp), "component_ld", ctx["commit"], exe.is_file()):
        say(f"{t}: wasm-component-ld kept (--resume)")
        return True
    out = ctx["work"] / "component-ld" / t
    cmd = [sys.executable, "Scripts/llvm.py", "component-ld", t, "--out", out]
    if ctx["llvm_mingw"]:
        cmd += ["--llvm-mingw", ctx["llvm_mingw"]]
    if cld_buildable(t) and bcl.linker_kind(t) == "kcc":
        cmd += ["--kcc", component_ld_kcc(ctx)]
    log = ctx["work"] / "logs" / f"component-ld-{t}.log"
    if run(cmd, lane, log):
        say(f"{t}: wasm-component-ld FAILED, see {rel(log)}")
        return False
    py_step(f"{t}: copy {rel(out / 'bin' / exe.name)} into {rel(exe.parent)}")
    if not DRY:
        shutil.copy2(out / "bin" / exe.name, exe)
        write_stamp(stamp, ctx["commit"], component_ld=True)
    return True


def reports_version(text: str, ver: str) -> bool:
    """`kairo --version` names the release on its "installed version:" line; a dev or rc build adds a suffix."""
    return any(l.strip().endswith(f"kairo-{ver}") for l in text.splitlines())


def build_tree(ctx: dict, t: str, lane: str) -> bool:
    work, commit = ctx["work"], ctx["commit"]
    stamp = work / "stamps" / f"{t}.json"
    tree = work / t
    start = time.time()
    log = work / "logs" / f"{t}.log"
    cmd = [sys.executable, "build.py", "--single", "--release", "--version-kind", "release", "--no-prebuild",
           "--target", t, "--stale-llvm=use", "--no-fast-llvm", "--kairo", seed_for(ctx, t), "--out", tree,
           "--cache-dir", work / "cache" / t, *TOOLS]
    if run(cmd, lane, log):
        say(f"{t}: FAILED, see {rel(log)}")
        print("".join("    " + l for l in log.read_text(errors="replace").splitlines(True)[-6:]), flush=True)
        return False
    if t == HOST and not DRY:
        v = subprocess.run([str(tree / "bin" / "kairo"), "--version"], capture_output=True, text=True)
        if not reports_version(v.stdout + v.stderr, ctx['ver']):
            say(f"{t}: {rel(tree / 'bin' / 'kairo')} reports {(v.stdout + v.stderr).strip()!r}, not the bare kairo-{ctx['ver']}")
            return False
    if not DRY:
        write_stamp(stamp, commit, built=True, packaged=False, component_ld=False)
        say(f"{t}: built ({(time.time() - start) / 60:.0f} min)")
    return True


def link_roots(ctx: dict, t: str) -> None:
    """build.py links a tree outside build/<triple>/release to that tree's sysroot, else to the compiler's
    own, which in the CI seed holds only the host roots; release.py package ships the roots from the link."""
    link = ctx["work"] / t / "sysroot"
    if link.exists() and link.resolve() == ctx["roots"]:
        return
    py_step(f"{t}: point {rel(link)} at {rel(ctx['roots'])}")
    if not DRY:
        link.unlink(missing_ok=True)
        link.symlink_to(os.path.relpath(ctx["roots"], link.parent))


def build_one(ctx: dict, t: str, lane: str) -> bool:
    """The tree (unless --resume keeps it), then what the tree needs besides build.py's output."""
    stopped()
    stamp = ctx["work"] / "stamps" / f"{t}.json"
    if ctx["resume"] and stage_done(read_stamp(stamp), "built", ctx["commit"], (ctx["work"] / t / "bin").is_dir()):
        say(f"{t}: built at {ctx['commit'][:12]}, kept (--resume)")
    elif not build_tree(ctx, t, lane):
        return False
    ensure_symbolizer(ctx, t)
    link_roots(ctx, t)
    return ensure_component_ld(ctx, t, lane)


def build_all(ctx: dict) -> list[str]:
    """The host first and alone (a bad host build stops the run before 13 more), then the rest in lanes."""
    targets, lanes = ctx["targets"], ctx["lanes"]
    failed = []
    if HOST in targets and not build_one(ctx, HOST, "host"):
        return [HOST]
    rest = [t for t in targets if t != HOST]
    if any("apple" in t for t in rest):
        seed_for(ctx, next(t for t in rest if "apple" in t))     # once, before the lanes start
    if DRY:
        for i, t in enumerate(rest):
            build_one(ctx, t, f"lane{i % lanes + 1}")
        return []
    with ThreadPoolExecutor(lanes) as pool:
        futs = {t: pool.submit(build_one, ctx, t, "build") for t in rest}
        failed = [t for t, f in futs.items() if not f.result()]
    return failed


# --- package, smoke --------------------------------------------------------------------

def package_cmd(ctx: dict, t: str) -> list:
    """release.py package for one target's tree; the command's options follow its name, or release.py refuses them."""
    work = ctx["work"]
    cmd = [sys.executable, "Scripts/release.py", "package", "--share", ctx["share"], "--tree", work / t,
           "--out", ctx["out"], "--work", work / "stage" / t, "-j", "1", t]
    if not cld_buildable(t) and ctx["allow_no_component_ld"]:
        cmd[3:3] = ["--allow-missing", "wasm-component-ld"]
    if ctx["rehearse"]:
        cmd[3:3] = ["--no-installer"]
    return cmd


def package_all(ctx: dict) -> None:
    work, out, commit = ctx["work"], ctx["out"], ctx["commit"]
    for t in ctx["targets"]:
        stamp = work / "stamps" / f"{t}.json"
        if ctx["resume"] and stage_done(read_stamp(stamp), "packaged", commit, (out / archive_name(t, ctx["ver"])).is_file()):
            say(f"{t}: packaged at {commit[:12]}, kept (--resume)")
            continue
        if run(package_cmd(ctx, t), "package", work / "logs" / f"package-{t}.log"):
            die(f"packaging {t} failed, see {rel(work / 'logs' / f'package-{t}.log')}; fix it and rerun with --resume")
        if not DRY:
            write_stamp(stamp, commit, built=True, packaged=True)
    py_step(f"write {rel(out / 'SHA256SUMS')}")
    if not DRY:
        pkg.write_sums(out)


def member_names(arc: Path) -> list[str]:
    if arc.suffix == ".zip":
        with zipfile.ZipFile(arc) as z:
            names = z.namelist()
    else:
        names = subprocess.run(["tar", "-I", "xz -T0", "-tf", str(arc)], capture_output=True, text=True, check=True).stdout.split("\n")
    return sorted({re.sub(r"^kairo-[\d.]+-", "kairo-X-", n) for n in names if n})


def smoke(ctx: dict) -> None:
    work, out, ver, prev = ctx["work"], ctx["out"], ctx["ver"], ctx["prev"]
    if HOST in ctx["targets"]:
        fresh = work / "smoke" / "fresh"
        py_step(f"empty {rel(fresh)}")
        if not DRY:
            shutil.rmtree(fresh, ignore_errors=True)
            fresh.mkdir(parents=True)
        run(["tar", "-I", "xz -T0", "-xf", out / archive_name(HOST, ver), "-C", fresh], "smoke")
        tree = fresh / f"kairo-{ver}-{HOST}"
        if run([tree / "bin" / "kairo", "--version"], "smoke", work / "logs" / "smoke-version.log"):
            die("the unpacked host archive's kairo does not run")
        if not DRY and not reports_version((work / "logs" / "smoke-version.log").read_text(), ver):
            die(f"the unpacked host archive does not report kairo-{ver}")
        if run([sys.executable, "Scripts/release.py", "smoke", tree, "--scratch", work / "smoke" / "scratch"], "smoke",
               work / "logs" / "smoke.log"):
            die(f"release.py smoke failed, see {rel(work / 'logs' / 'smoke.log')}")
    else:
        say("smoke skipped: the host target is not selected")
    py_step(f"file list of each archive against dist/{prev}'s, into {rel(work / 'logs')}/filelist-<triple>.diff")
    if DRY or not prev:
        return
    for t in ctx["targets"]:
        old = ROOT / "dist" / prev / archive_name(t, prev)
        if not old.is_file():
            continue
        stopped()
        a, b = set(member_names(old)), set(member_names(out / archive_name(t, ver)))
        lines = [f"- {n}" for n in sorted(a - b)] + [f"+ {n}" for n in sorted(b - a)]
        (work / "logs" / f"filelist-{t}.diff").write_text("\n".join(lines) + "\n")
        say(f"  {t}: {len(b - a)} added, {len(a - b)} removed against {prev}")


# --- self-check ------------------------------------------------------------------------

def self_check() -> int:
    notes = "Intro.\n\n## Features\n\n- one\n\n## Breaking Changes and Notices\n\n- two\n"
    table = "| a | b |\n| --- | --- |\n| 1 | 2 |"
    once = fill_notes(notes, table)
    assert once.index(BEGIN) < once.index("## Features") and table in once, once
    assert fill_notes(once, table) == once, "a second fill changed the notes"
    t2 = table.replace("2", "3")
    twice = fill_notes(once, t2)
    assert t2 in twice and table not in twice and twice.count(BEGIN) == 1 and twice.count(END) == 1
    assert twice.replace(t2, table) == once, "text outside the markers moved"
    assert fill_notes("# Title\n", table).endswith(END + "\n\n") and fill_notes("## X\n\ny\n", table).startswith("## Downloads")
    real = ROOT / "dist" / (build_version() or "0") / "RELEASE_NOTES.md"
    (ROOT / "build").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="dist-selfcheck-") as d:
        d = Path(d)
        scratch = d / "RELEASE_NOTES.md"
        # a dist run leaves the filled table in the real notes: start from the notes without it
        base = real.read_text() if real.is_file() else notes
        scratch.write_text(re.sub(f"(## Downloads and checksums\n\n)?{re.escape(BEGIN)}.*?{re.escape(END)}\n*", "", base, flags=re.S))
        orig = scratch.read_text()
        for _ in range(2):
            scratch.write_text(fill_notes(scratch.read_text(), table))
        assert scratch.read_text() == fill_notes(orig, table) and scratch.read_text().replace(f"{BEGIN}\n{table}\n{END}\n\n", "").replace("## Downloads and checksums\n\n", "") == orig
        (d / "SHA256SUMS").write_text("abc  kairo-1.0.0-x.zip\ndef  kairo-1.0.0-y.tar.xz\n")
        assert read_sums(d / "SHA256SUMS") == {"kairo-1.0.0-x.zip": "abc", "kairo-1.0.0-y.tar.xz": "def"}
        st = d / "stamps" / "t.json"
        assert read_stamp(st) == {} and not stage_done({}, "built", "c1", True)
        write_stamp(st, "c1", built=True, packaged=False)
        s = read_stamp(st)
        assert stage_done(s, "built", "c1", True) and not stage_done(s, "built", "c2", True)
        assert not stage_done(s, "built", "c1", False) and not stage_done(s, "packaged", "c1", True)
        write_stamp(st, "c1", built=True, packaged=True)
        assert stage_done(read_stamp(st), "packaged", "c1", True)
        write_stamp(st, "c1", component_ld=True)      # sets one field, keeps the rest
        assert stage_done(read_stamp(st), "packaged", "c1", True) and read_stamp(st)["component_ld"]
        write_stamp(st, "c2", built=True)             # another commit starts over
        assert read_stamp(st) == {"commit": "c2", "built": True}
    with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="dist-selfcheck-") as d:
        out = Path(d)
        ts = ["x86_64-linux-musl", "i686-windows-gnu"]
        (out / "RELEASE_NOTES.md").write_text(notes)
        for t in ts:
            (out / archive_name(t, "9.9.9")).write_bytes(b"x" * (1 << 20))
        pkg.write_sums(out)
        write_notes("9.9.9", ts, out)
        first = (out / "RELEASE_NOTES.md").read_text(), (out / "GITHUB_RELEASE.md").read_text()
        write_notes("9.9.9", ts, out)
        assert first == ((out / "RELEASE_NOTES.md").read_text(), (out / "GITHUB_RELEASE.md").read_text())
        n, g = first
        digest = read_sums(out / "SHA256SUMS")["kairo-9.9.9-i686-windows-gnu.zip"]
        assert digest in n and "| 1.0 MiB |" in n and g.startswith(n.rstrip("\n")) and "## SHA256SUMS" in g, n
    assert rehearse_dir(ROOT / "build" / "x" / "y") == (ROOT / "build" / "x" / "y").resolve()
    for bad in (ROOT / "dist" / "x", ROOT / "build", Path("/tmp/x")):
        try:
            rehearse_dir(bad)
        except SystemExit:
            continue
        raise AssertionError(f"{bad} accepted as a rehearsal directory")
    assert version_key("0.3.10") > version_key("0.3.2")
    ctx = {"work": Path("w"), "out": Path("o"), "share": Path("s"), "allow_no_component_ld": True, "rehearse": True}
    for t in ("x86_64-linux-musl", "armv7-windows-gnu"):
        cmd = package_cmd(ctx, t)
        assert cmd[1:3] == ["Scripts/release.py", "package"] and "--no-installer" in cmd[3:] and cmd[-1] == t, cmd
        assert ("--allow-missing" in cmd[3:]) == (not cld_buildable(t)), cmd
    with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="dist-selfcheck-") as d:
        # a share whose registry names an input that is not there fails in staging, naming it
        share = Path(d) / "share"
        share.mkdir()
        (share / "registry.toml").write_text('[inputs]\n"edk2" = "0"\n[licenses]\n"edk2" = "BSD-2-Clause"\n')
        saved = pkg.stage_runtimes, pkg.check_share_version
        pkg.check_share_version = lambda s: None
        def fake_runtimes(dst):
            (dst / "share" / "kairo" / "runtimes").mkdir(parents=True)
            (dst / "share" / "kairo" / "runtimes" / "REVISION").write_text("x")
        pkg.stage_runtimes = fake_runtimes
        seen = []
        try:
            share_preflight(share, "x86_64-linux-musl", lambda n, ok, detail="": seen.append((n, ok)))
        finally:
            pkg.stage_runtimes, pkg.check_share_version = saved
        assert seen == [("share staging", False)], seen
    v = "installed version: kairo-0.3.3\ntarget triple:     x86_64-unknown-linux-gnu\n"
    assert reports_version(v, "0.3.3") and not reports_version(v.replace("0.3.3", "0.3.3+dev.20261214"), "0.3.3")
    from llvm import rust_linker
    rust_linker.self_check()
    assert bcl.linker_kind("x86_64-unknown-freebsd") == "kcc" and bcl.linker_kind("x86_64-linux-musl") == "musl"
    assert cld_buildable("arm64-apple-macosx11.0") and not cld_buildable("armv7-windows-gnu")
    check_stop()
    print("release.py dist self-check: ok")
    return 0


def check_stop() -> None:
    """One signal, sent by the first build: alone as the host's is, then with others running and queued."""
    global build_tree, STOP
    saved = build_tree, signal.getsignal(signal.SIGINT)
    signal.signal(signal.SIGINT, stop_children)
    try:
        for targets, lanes in ([HOST, "a"], 1), (list("abcde"), 2):
            with tempfile.TemporaryDirectory(dir=ROOT / "build", prefix="dist-selfcheck-") as d:
                build = f"cd {d}; echo $$ >> pids; mkdir sent 2>/dev/null && kill -INT $PPID; exec sleep 5"
                build_tree = lambda ctx, t, lane: run(["sh", "-c", build], lane) == 0
                code = None
                with contextlib.redirect_stdout(io.StringIO()):
                    try:
                        build_all({"targets": targets, "lanes": lanes, "resume": False, "work": Path(d)})
                    except SystemExit as e:
                        code = e.code
                pids = (Path(d) / "pids").read_text().split()
                left = [p for p in pids if Path(f"/proc/{p}").exists()]
                assert code == 143 and len(pids) <= lanes and not left, (code, pids, left)
            STOP = False
    finally:
        build_tree, STOP = saved[0], False
        signal.signal(signal.SIGINT, saved[1])


# --- main ------------------------------------------------------------------------------

def main() -> int:
    global DRY
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("version", nargs="?", help="the release, e.g. 0.3.3")
    ap.add_argument("--targets", default="all", help="all, or a comma list of triples (default: all 14)")
    ap.add_argument("--out", type=Path, help="archives, SHA256SUMS and notes (default: dist/<version>)")
    ap.add_argument("--dry-run", action="store_true", help="print every command in order with its lane; run nothing, take no lock")
    ap.add_argument("--resume", action="store_true", help="keep a build or an archive whose stamp names this commit")
    ap.add_argument("--jobs", type=int, default=0, help="builds at once (default: from RAM and CPUs, at most %d)" % LANES_CAP)
    ap.add_argument("--bump", action="store_true", help="first set the version in build.py (one signed commit)")
    ap.add_argument("--prev", help="the previous release, for llvm-symbolizer and the file lists (default: newest dist/<x.y.z> below)")
    ap.add_argument("--seed", type=Path, default=ROOT / "build" / "seed-ci" / "bin" / "kairo")
    ap.add_argument("--share", type=Path, help="the ksys input tree to ship (default: release.py package's)")
    ap.add_argument("--roots", "--apple-roots", dest="roots", type=Path,
                    default=ROOT / "build" / "x86_64-linux-gnu" / "release" / "sysroot",
                    help="the full LLVM 23 sysroots: every tree's sysroot/ links to them (the roots it ships come "
                         "from there), and the macOS hosts' seed view takes its Apple roots from them")
    ap.add_argument("--allow-missing-component-ld", action="store_true",
                    help="ship the hosts with no wasm-component-ld build (llvm.py component-ld has no Rust target for "
                         "them: armv7-windows-gnu) without it")
    ap.add_argument("--llvm-mingw", default=os.environ.get("LLVM_MINGW"),
                    help="an llvm-mingw install, which links wasm-component-ld for the Windows hosts (default $LLVM_MINGW)")
    ap.add_argument("--allow-untracked", action="store_true", help="ship untracked files of Lib/builtin, Lib/std, Lib/rt")
    ap.add_argument("--rehearse", type=Path, metavar="DIR",
                    help="run the real steps for --targets under DIR (inside build/) with the version build.py says: "
                         "no --bump, no branch or clean-tree check, no EXCLUSIVE.lock (one that exists still stops it), "
                         "nothing written to dist/")
    ap.add_argument("--self-check", action="store_true")
    a = ap.parse_args()
    if a.self_check:
        return self_check()
    if a.rehearse:
        if a.bump or a.out:
            ap.error("--rehearse takes no --bump and no --out (everything goes under DIR)")
        if a.version and a.version != build_version():
            ap.error(f"--rehearse uses the version build.py says ({build_version()}); leave the version out")
        a.version = build_version()
    if not a.version or not re.fullmatch(r"\d+\.\d+\.\d+", a.version):
        ap.error("give the version as x.y.z")
    DRY = a.dry_run
    ver = a.version
    every = list(cross.FAMILIES)
    targets = every if a.targets == "all" else a.targets.split(",")
    if bad := [t for t in targets if t not in every]:
        ap.error(f"unknown target {', '.join(bad)}; known: {', '.join(every)}")
    rdir = rehearse_dir(a.rehearse) if a.rehearse else None
    out = rdir / "out" if rdir else (a.out or ROOT / "dist" / ver).resolve()
    ctx = {"ver": ver, "targets": [t for t in every if t in targets], "out": out, "rehearse": bool(rdir),
           "work": rdir / "work" if rdir else ROOT / "build" / f"dist-{ver}",
           "prev": a.prev or previous_release(ver), "seed": a.seed.resolve(), "resume": a.resume,
           "share": (a.share or pkg.default_share()).resolve(), "roots": a.roots.resolve(),
           "allow_no_component_ld": a.allow_missing_component_ld, "llvm_mingw": a.llvm_mingw,
           "commit": git("rev-parse", "HEAD")}
    ctx["lanes"] = min(len(ctx["targets"]), lanes_for(a.jobs))
    say(f"dist {ver}: {len(ctx['targets'])} target(s), {ctx['lanes']} build lane(s), previous release {ctx['prev'] or 'none'}, "
        f"commit {ctx['commit'][:12]}{' (dry run)' if DRY else ''}")
    if a.bump:
        bump(ver)
    say("preflight:")
    bad = preflight(a, ctx)
    if bad and not DRY:
        die("preflight failed, nothing was built:\n  " + "\n  ".join(bad))
    if DRY:
        say(f"preflight: {len(bad)} problem(s)" + (" (a real run would stop here)" if bad else ""))
        say(f"plan ({'no lock, a rehearsal' if rdir else 'lock ' + rel(LOCK)}, builds in {rel(ctx['work'])}, archives in {rel(out)}):")
        build_all(ctx)
        package_all(ctx)
        smoke(ctx)
        write_notes(ver, ctx["targets"], out)
        say(f"dry run: {COUNT['cmd']} command(s) and {COUNT['py']} in-process step(s) over {len(ctx['targets'])} target(s), "
            f"{ctx['lanes']} lane(s); nothing was run")
        return 0
    signal.signal(signal.SIGTERM, stop_children)
    signal.signal(signal.SIGINT, stop_children)
    if not rdir:
        try:
            fd = os.open(LOCK, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
        except FileExistsError:
            die(f"{rel(LOCK)} appeared: another exclusive build started")
        os.write(fd, f"release.py dist {ver} pid {os.getpid()}\n".encode())
        os.close(fd)
    try:
        for d in ("logs", "stamps", "smoke"):
            (ctx["work"] / d).mkdir(parents=True, exist_ok=True)
        out.mkdir(parents=True, exist_ok=True)
        failed = build_all(ctx)
        if failed:
            die(f"build failed for {', '.join(failed)}; fix it and rerun with --resume")
        package_all(ctx)
        smoke(ctx)
        write_notes(ver, ctx["targets"], out)
        stopped()
    finally:
        if not rdir:
            LOCK.unlink(missing_ok=True)
    say(f"done: {rel(out)} (SHA256SUMS, RELEASE_NOTES.md, GITHUB_RELEASE.md). Not done here: the release date, "
        f"the tag, the push, gh release create, and SHA256SUMS.minisig: sign with minisign -S -m "
        f"{rel(out / 'SHA256SUMS')} and upload it too, or the installer refuses the release")
    return 0
