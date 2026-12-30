"""What the compile tables of a C library or a runtime are written and built with (the *_recipe and *_build modules)."""
import io
import os
import re
import shutil
import subprocess
import tarfile
from pathlib import Path


def q(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def arr(xs) -> str:
    return "[" + ", ".join(q(x) for x in xs) + "]"


def common_prefix(lists: list) -> list:
    n = 0
    for xs in zip(*lists):
        if any(x != xs[0] for x in xs):
            break
        n += 1
    return list(lists[0][:n]) if lists else []


def compile_lines(compiles: list, langs: tuple, note: str = "") -> list[str]:
    """[flags], what every compile of a language starts with, and a [group] for each set of flags after it."""
    flags = {lang: common_prefix(fl) for lang in langs if (fl := [c["flags"] for c in compiles if c["lang"] == lang])}
    out = ["", "[flags]" + note] + [f"{k:<3} = {arr(v)}" for k, v in flags.items()]
    groups = {}
    for c in compiles:
        groups.setdefault((c["lang"], tuple(c["flags"][len(flags[c["lang"]]):])), []).append(c)
    for i, ((lang, rest), cs) in enumerate(sorted(groups.items())):
        out += ["", f"[group.g{i:03d}]", f"lang    = {q(lang)}", f"flags   = {arr(rest)}",
                "sources = " + arr(f"{c['source']}={c['obj']}" for c in sorted(cs, key=lambda c: c["obj"]))]
    return out


def git_source(repo: Path, rev: str, dst: Path, pin: Path, *paths: str) -> None:
    """dst holds repo's files (or `paths` of them) at rev; `pin` says which rev is there."""
    if pin.is_file() and pin.read_text() == rev:
        return
    if dst.exists():
        shutil.rmtree(dst)
    dst.mkdir(parents=True)
    tar = subprocess.run(["git", "-C", str(repo), "archive", "--format=tar", rev, *paths], check=True,
                         capture_output=True).stdout
    with tarfile.open(fileobj=io.BytesIO(tar)) as t:
        t.extractall(dst, filter="data")
    pin.write_text(rev)


def ship_files(src: Path, files: set[str], dst: Path) -> None:
    """dst holds exactly `files` of src."""
    if dst.exists():
        shutil.rmtree(dst)
    for r in sorted(files):
        (dst / r).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src / r, dst / r)


def deps_closure(src: Path, works: list[Path]) -> set[str]:
    """Every file under `src` that a reference build's -MD dependency files name."""
    src = Path(os.path.realpath(src))
    files = set()
    for w in works:
        for d, _, fs in os.walk(w):
            for f in fs:
                if not f.endswith(".d"):
                    continue
                txt = Path(d, f).read_text().replace("\\\n", " ")
                for tok in txt.split(":", 1)[1].split():
                    p = Path(os.path.realpath(tok if os.path.isabs(tok) else os.path.join(w, tok)))
                    if str(p).startswith(str(src) + os.sep):
                        files.add(p.relative_to(src).as_posix())
    return files


def template(**env):
    """The function that puts env's paths in the place of {src}, {build} and the like."""
    return lambda s: re.sub(r"\{(" + "|".join(env) + r")\}", lambda m: str(env[m.group(1)]), s)


def compile_one(base: list, t: dict, sub, src: Path, name: str, work: Path, deps: bool, g: dict, s: str, o: str) -> str | None:
    """Compiles source s of group g into work/o; the error text if it fails. The objects call src `name`."""
    (work / o).parent.mkdir(parents=True, exist_ok=True)
    cmd = base + [*map(sub, t["flags"][g["lang"]]), *map(sub, g["flags"]),
                  f"-ffile-prefix-map={src}={name}", f"-ffile-prefix-map={work}=kairo-work",
                  "-c", sub(s), "-o", str(work / o)]
    if deps:
        cmd += ["-MD", "-MF", str(work / (o + ".d"))]
    r = subprocess.run(cmd, capture_output=True, text=True)
    return None if r.returncode == 0 else f"{s}: {r.stderr.strip()[:600]}"
