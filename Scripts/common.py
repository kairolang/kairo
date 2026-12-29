"""What more than one tool in Scripts/ needs: the subcommands of an entry point, the repository root, tagged
messages, file hashes, version order, the host's architecture, git, and a write that leaves an unchanged file alone.

A tool in a folder of Scripts/ puts Scripts/ on sys.path before it imports this.
`python3 Scripts/common.py` checks the module.
"""
import argparse
import hashlib
import importlib
import os
import platform
import subprocess
import sys
import sysconfig
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def run_command(doc: str, commands: dict[str, tuple[str, str, str]]) -> None:
    """Runs `<tool>.py <command> <arguments>` as main() of the command's module, which reads the arguments from
    sys.argv as a script would. commands: name -> (module, what it does in one line, the arguments of an example)."""
    prog, w = Path(sys.argv[0]).name, max(map(len, commands))
    table = "".join(f"  {name:{w}}  {what}\n  {'':{w}}    {prog} {name} {example}".rstrip() + "\n"
                    for name, (_, what, example) in commands.items())
    ap = argparse.ArgumentParser(usage="%(prog)s <command> [arguments]", description=doc, epilog="commands:\n" + table,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=commands, metavar="command", help="one of the commands below")
    ap.add_argument("arguments", nargs=argparse.REMAINDER, help="the command's own; `<command> --help` lists them")
    a = ap.parse_args(sys.argv[1:2])  # argparse would drop a leading "--" of the command's own arguments
    sys.argv = [f"{sys.argv[0]} {a.command}", *sys.argv[2:]]
    sys.exit(importlib.import_module(commands[a.command][0]).main())


def help_if_asked(doc: str) -> None:
    """For a command that reads sys.argv by hand: a lone -h or --help prints doc and exits, and is never taken
    for a file or a path."""
    if sys.argv[1:] in (["-h"], ["--help"]):
        print(doc.strip())
        sys.exit(0)


def reporter(tag: str, word: str = "error", log_to: str = "stdout", die_to: str = "stderr"):
    """The pair (log, die) of a tool: `[tag] message` lines, and `[tag] word: message` with an exit.
    The streams are named, not passed: a caller may replace sys.stdout later."""
    def log(msg: str = "") -> None:
        print(f"[{tag}] {msg}" if msg else "", file=getattr(sys, log_to), flush=True)

    def die(msg: str, code: int = 1) -> None:
        print(f"[{tag}] {word}: {msg}", file=getattr(sys, die_to), flush=True)
        sys.exit(code)
    return log, die


def sha256(path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(1 << 20):
            h.update(chunk)
    return h.hexdigest()


def version_key(v: str) -> tuple[int, ...]:
    """Sorts "2.6" below "2.44"; as text it is the other way round."""
    return tuple(int(x) for x in v.split("."))


def host_arch() -> str | None:
    """x86_64 or aarch64, None for any other host."""
    # on Windows both come from the environment, which a test may trim, the python's own platform is what is left.
    # PROCESSOR_ARCHITEW6432 is the real machine under a 32-bit or emulated python
    a = os.environ.get("PROCESSOR_ARCHITEW6432") or platform.machine() or sysconfig.get_platform().rpartition("-")[2]
    return {"x86_64": "x86_64", "amd64": "x86_64", "aarch64": "aarch64", "arm64": "aarch64"}.get(a.lower())


def git(*args: str, root=ROOT, check: bool = True) -> str:
    """git's stdout in `root`. A failure exits with git's own message, unless check=False."""
    # a linked worktree may have its submodules as symlinks, git then warns about each one it recurses into
    r = subprocess.run(["git", "-C", str(root), "-c", "submodule.recurse=false", *args], capture_output=True, text=True)
    if check and r.returncode != 0:
        sys.exit(f"{Path(sys.argv[0]).name}: git {' '.join(args)} failed: {r.stderr.strip()}")
    return r.stdout


def main_checkout() -> Path:
    """The checkout a linked worktree belongs to, which holds build/ and the submodules; else ROOT."""
    d = git("rev-parse", "--path-format=absolute", "--git-common-dir", check=False).strip()
    return Path(d).parent if d else ROOT


def host_build(triple: str) -> bool:
    """Whether build/<triple> is for the machine this runs on: a cross build can still start (through an emulator)
    and be days older than the host's. The triple names Darwin `apple` and every Windows `windows`."""
    arch, _, rest = triple.partition("-")
    word = {"darwin": "apple", "win32": "windows"}.get(sys.platform, sys.platform.rstrip("0123456789"))
    return {"arm64": "aarch64"}.get(arch, arch) == host_arch() and word in rest.split("-")


def newest_build(name: str, *modes: str) -> Path | None:
    """The newest build/<triple>/<mode>/bin/<name> for this machine, here or in the main checkout; None without one."""
    exe = name + (".exe" if os.name == "nt" else "")
    found = [p for c in {ROOT, main_checkout()} for m in modes for p in c.glob(f"build/*/{m}/bin/{exe}")]
    # a cross build may be newer, only one of this machine's runs
    found = [p for p in found if host_build(p.parts[-4])] or found
    return max(found, key=lambda p: p.stat().st_mtime, default=None)


def find_kairo(arg: str | None, *modes: str) -> Path:
    """The compiler a tool runs: its --kairo, else $KAIRO_BIN, else the newest build; exits without one.
    Never the PATH's, which may be any version."""
    named = arg or os.environ.get("KAIRO_BIN")
    kairo = Path(named).resolve() if named else newest_build("kairo", *modes)
    if not kairo or not kairo.is_file():
        at = named or "build/<triple>/{" + ",".join(modes) + "}/bin/kairo"
        sys.exit(f"{Path(sys.argv[0]).name}: no compiler at {at}; pass --kairo or KAIRO_BIN")
    return kairo


def write_if_changed(path, text: str) -> bool:
    """Writes `text` with LF ends; an unchanged file keeps its time, so nothing that depends on it is rebuilt."""
    path = Path(path)
    if path.is_file() and not path.is_symlink() and path.read_bytes() == text.encode():
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f"{path.name}.{os.getpid()}.tmp")  # per process: two builds may write the same file
    tmp.write_bytes(text.encode())
    os.replace(tmp, path)
    return True


def self_check() -> None:
    import contextlib
    import io
    import tempfile
    import types

    argv, seen = sys.argv, []
    sys.modules["fake_tool"] = types.SimpleNamespace(main=lambda: seen.extend(sys.argv) or 3)
    try:
        sys.argv = ["d/tool.py", "one", "--", "--help", "-x", "f"]
        run_command("", {"one": ("fake_tool", "", "")})
    except SystemExit as e:
        assert e.code == 3 and seen == ["d/tool.py one", "--", "--help", "-x", "f"]
    finally:
        sys.argv = argv
    out, err = io.StringIO(), io.StringIO()
    log, die = reporter("t", word="FAIL")
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        log("a")
        log()
        try:
            die("b", 3)
        except SystemExit as e:
            assert e.code == 3
    assert (out.getvalue(), err.getvalue()) == ("[t] a\n\n", "[t] FAIL: b\n")
    assert max(["2.6", "2.44", "2.9.1"], key=version_key) == "2.44"
    real, sys.platform = sys.platform, "darwin"
    try:
        assert host_build(f"{'arm64' if host_arch() == 'aarch64' else host_arch()}-apple-macosx11.0")
        assert not host_build(f"{host_arch()}-linux-musl")
        sys.platform = "win32"
        assert host_build(f"{host_arch()}-windows-gnu") and not host_build("wasm32-wasip1")
    finally:
        sys.platform = real
    with tempfile.TemporaryDirectory() as d:
        f = Path(d) / "sub" / "f.txt"
        assert write_if_changed(f, "x\n") and not write_if_changed(f, "x\n") and write_if_changed(f, "y\n")
        assert [p.name for p in f.parent.iterdir()] == ["f.txt"] and f.read_bytes() == b"y\n"
        assert sha256(f) == hashlib.sha256(b"y\n").hexdigest()
        assert git("rev-parse", "HEAD", root=d, check=False) == ""
    assert (ROOT / "build.py").is_file() and (main_checkout() / "build.py").is_file()
    print("common: ok")


if __name__ == "__main__":
    self_check()
