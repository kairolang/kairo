#!/usr/bin/env python3
"""The os generator: harvest the C headers of every target, place every name in the most general os module whose
member targets all define it, and write Lib/os (constants, shim values, api.txt, layout pins, the lock).

    python3 Scripts/os_gen.py harvest [--targets L ...] [-j N]      headers -> <work>/harvest/<target>.json
    python3 Scripts/os_gen.py gen --out DIR                         harvest results -> a Lib/os tree in DIR
    python3 Scripts/os_gen.py check                                 gen into a scratch dir, diff against Lib/os
    python3 Scripts/os_gen.py oracle FILE.k -o t.cpp                the constants test's C++ side

Inputs (all named on the command line or in the environment, none read from the tree being generated):
  KAIRO_SYSROOT_SHARE / --share   the sysroot share: glibc/headers, glibc/api-headers/<release>, linux-uapi,
                                  linux-syscalls, and the sysroots kcc builds on demand
  --kairo                         a released compiler tree's bin/kairo (kcc, ksys and clang++ are taken beside it)
  --work                          scratch: ksys trees, per-release trees, harvest results

A name's placement follows Scripts/os_gen_manifest.py: the manifest's header lists are included per target, every
object-like integer macro defined by those headers (or the headers they include) is harvested with its value, and
the name goes to os::posix when every posix member target defines it, else to each family that has it.
Output goes through `layout()`: one function says which module and file a name lands in.
"""

import argparse
import collections
import concurrent.futures as cf
import contextlib
import glob
import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
import os_gen_manifest as M  # noqa: E402

NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
LABELS = {t[0]: t for t in M.TARGETS}


def main_checkout() -> Path:
    """The checkout that owns the installed tree: this one, or the main one when this is a worktree."""
    r = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--git-common-dir"], capture_output=True, text=True)
    return Path(r.stdout.strip()).resolve().parent if r.returncode == 0 else ROOT


class Env:
    """Where the tools and inputs are: set once from the command line."""
    kairo = main_checkout() / "build/x86_64-linux-musl/release/bin/kairo"
    share = Path(os.environ.get("KAIRO_SYSROOT_SHARE", ""))
    work = main_checkout() / "build/os-gen/work"
    api_headers = main_checkout() / "build/os-gen/share/glibc/api-headers"   # --api-headers; the share the release ships has none yet

    @classmethod
    def bin(cls, name):
        return cls.kairo.parent / name

    @classmethod
    def resource(cls):
        return sorted((cls.kairo.parent.parent / "lib/clang").glob("*/include"))[-1]

    @classmethod
    def ahdr(cls):
        return Path(cls.api_headers)

    @classmethod
    def env(cls):
        e = dict(os.environ)
        if cls.share != Path(""):   # no share given: leave it unset, "." is not a share and ksys has its own default
            e["KAIRO_SYSROOT_SHARE"] = str(cls.share)
        return e


def fail_text(out: str) -> str:
    """A failed command's output from its first error on, 600 characters: the tail alone can be warnings."""
    i = out.find("error")
    return out[i:i + 600] if i >= 0 else out[-600:]


def sh(cmd, **kw):
    kw.setdefault("capture_output", True)
    kw.setdefault("text", True)
    kw.setdefault("env", Env.env())
    return subprocess.run([str(c) for c in cmd], **kw)


# --- target trees -----------------------------------------------------------------------------------------------

def materialize(index_dir: Path, arch: str) -> dict:
    """{relpath: file} of one glibc release's installed headers for `arch`: generic/, an <arch>/ file replacing the
    generic one, minus [omit] (Scripts/glibc_headers.py's form)."""
    idx = tomllib.loads((index_dir / "index.toml").read_text())
    files = {}
    for layer in ("generic", arch):
        d = index_dir / layer
        if d.is_dir():
            for p in d.rglob("*"):
                if p.is_file() or p.is_symlink():
                    files[str(p.relative_to(d))] = p
    for r in idx.get("omit", {}).get(arch, []):
        files.pop(r, None)
    return files


def newest_glibc() -> str:
    return tomllib.loads((Env.share / "glibc/headers/index.toml").read_text())["release"]


@contextlib.contextmanager
def tree_lock(dst: Path):
    """Holds `<dst>.lock` exclusively while a tree is checked and built: a harvest, a check and the lit oracle
    tests share the work dir, and a reader must never see a half-built tree."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    with open(dst.parent / (dst.name + ".lock"), "a+") as f:
        if os.name == "nt":
            import msvcrt
            while True:
                try:
                    msvcrt.locking(f.fileno(), msvcrt.LK_LOCK, 1)
                    break
                except OSError:  # LK_LOCK gives up after 10 s; keep waiting like flock
                    continue
        else:
            import fcntl
            fcntl.flock(f, fcntl.LOCK_EX)
        yield



def ksys_tree(triple: str, glibc: str = "", full: bool = False) -> Path:
    """`ksys build <triple> --libc-only`: the include tree the harvest reads, built once into the work dir. With
    `full` the complete sysroot (libc++ and the runtime too), which `verify` compiles Kairo against."""
    out = Env.work / ("full" if full else "ksys") / (f"{triple}-{glibc}" if glibc else triple)
    with tree_lock(out):
        if not (out / "SYSROOT.toml").is_file():
            shutil.rmtree(out, ignore_errors=True)  # a build that died part way left no marker
            args = [Env.bin("ksys"), "--share", Env.share, "-q", "build", triple] + ([] if full else ["--libc-only"]) + ["--out", out]
            if glibc:
                args.append(f"--glibc={glibc}")
            r = sh(args)
            if r.returncode != 0:
                raise RuntimeError(f"ksys build {triple} failed: {r.stderr[-400:]}")
    return out


def release_tree(label: str, triple: str, arch: str, release: str, full: bool = False) -> Path:
    """The tree of a glibc target at an older release: the newest tree with its glibc headers swapped for the ones
    that release installs (glibc/api-headers/<release>), so a name the release lacks is absent. The kernel headers
    stay the share's: one uapi for every release."""
    newest = newest_glibc()
    base = ksys_tree(triple, newest, full)
    if release == newest:
        return base
    dst = Env.work / ("trees-full" if full else "trees") / label
    with tree_lock(dst):
        if not (dst / "SYSROOT.toml").is_file():
            _build_release_tree(dst, base, triple, arch, release)
    return dst


def _build_release_tree(dst: Path, base: Path, triple: str, arch: str, release: str) -> None:
    """release_tree's build, under its lock. SYSROOT.toml is the "built" marker, so it is copied last."""
    shutil.rmtree(dst, ignore_errors=True)
    dst.mkdir(parents=True)
    # symlink forest of the base include tree, then take the glibc-owned files out of it
    subprocess.run(["cp", "-as", str(base / "include"), str(dst / "include")], check=True)
    owned = materialize(Env.share / "glibc/headers", arch)
    for rel in owned:
        (dst / "include" / rel).unlink(missing_ok=True)
    multi = triple_dir(base)
    if multi:
        shutil.rmtree(dst / "include" / multi, ignore_errors=True)
        (dst / "include" / multi).mkdir()
    src = Env.ahdr() / release
    if not (src / "index.toml").is_file():
        raise RuntimeError(f"no glibc/api-headers/{release} in the share")
    got = materialize(src, arch)
    if not got:
        raise RuntimeError(f"glibc {release} has no headers for {arch}")
    for rel, p in got.items():
        d = dst / "include" / rel
        d.parent.mkdir(parents=True, exist_ok=True)
        d.unlink(missing_ok=True)
        d.symlink_to(p.resolve())
    shutil.copy(base / "SYSROOT.toml", dst / "SYSROOT.toml")


def api_tree(t, full: bool = False) -> Path:
    """The tree of an API_RELEASES target: the floor's ksys tree with usr/include swapped for the share's
    <family>/<release>/<arch>/usr/include, so a probe reads the newer release's headers over the floor's libraries."""
    label, triple, source, fams, arch, libc, release = t
    base = ksys_tree(re.sub(r"[\d.]+$", "", triple), "", full)
    dst = Env.work / ("trees-full" if full else "trees") / label
    with tree_lock(dst):
        if not (dst / "SYSROOT.toml").is_file():
            src = Env.share / libc / release / arch / "usr" / "include"
            if not (src / "stdio.h").is_file():
                raise RuntimeError(f"no {libc}/{release}/{arch}/usr/include in the share")
            shutil.rmtree(dst, ignore_errors=True)
            (dst / "usr").mkdir(parents=True)
            for p in [*base.iterdir(), *(base / "usr").iterdir()]:
                rel = p.relative_to(base)
                if str(rel) not in ("usr", "usr/include", "SYSROOT.toml"):
                    (dst / rel).symlink_to(p.resolve())
            (dst / "usr" / "include").symlink_to(src.resolve())
            shutil.copy(base / "SYSROOT.toml", dst / "SYSROOT.toml")
    return dst


def triple_dir(tree: Path):
    for d in tomllib.loads((tree / "SYSROOT.toml").read_text()).get("include_dirs", []):
        if re.fullmatch(r"include/[a-z0-9_]+-linux-\w+", d):
            return d.split("/", 1)[1]
    return None


def target_tree(t, full: bool = False) -> Path | None:
    label, triple, source, fams, arch, libc, release = t
    if source == "api":
        return api_tree(t, full)
    if source != "ksys":
        return None
    if libc == "glibc":
        return release_tree(label, triple, arch, release, full)
    return ksys_tree(triple, "", full)


# --- running clang ----------------------------------------------------------------------------------------------

def clang_cmd(t, args, inp):
    """The command that runs clang on `inp` for target `t`: the bundled clang++ over the target's tree (ksys targets)
    or kcc with its own on-demand sysroot. kcc pins -ferror-limit to 19 and ignores -ferror-limit=0, which hides every
    reject past the 19th: for a syntax-only run its cc1 job is taken from -### and run with the limit lifted."""
    label, triple, source, fams, arch, libc, release = t
    tree = target_tree(t)
    if tree is not None:
        inc = ["-isystem", Env.resource()]
        md = triple_dir(tree)
        if md and (tree / "include" / md).is_dir():
            inc += ["-isystem", tree / "include" / md]
        inc += ["-isystem", tree / "include" if (tree / "include").is_dir() else tree / "usr" / "include"]
        return [Env.bin("clang++"), f"--target={triple}", "-nostdinc", "-nostdinc++", *inc, *args, inp]
    kcc = Env.bin("kcc")
    if "-fsyntax-only" in args:
        dry = sh([kcc, f"--target={triple}", *args, "-###", inp])
        jobs = [l for l in (dry.stdout + dry.stderr).splitlines() if " -cc1 " in l]
        cc1 = shlex.split(jobs[-1])
        cc1[0] = str(Env.bin("clang++"))
        i = cc1.index("-ferror-limit")
        cc1[i + 1] = "0"
        if "-o" in cc1:
            i = cc1.index("-o")
            del cc1[i:i + 2]
        return [a for a in cc1 if a != "-emit-obj"] + ([] if "-ast-dump" in cc1 else ["-fsyntax-only"])
    return [kcc, f"--target={triple}", *args, inp]


def run_clang(t, args, inp):
    return sh(clang_cmd(t, args, inp), timeout=1800)


def family_headers(f) -> list:
    """The headers of family `f`: the manifest's list, then the share files its HEADER_GLOBS take."""
    out = list(M.HEADERS[f])
    g = M.HEADER_GLOBS.get(f)
    if g:
        root = Env.share / g["input"]
        for pat in g["take"]:
            out += [str(p.relative_to(root)) for p in sorted(root.glob(pat)) if str(p.relative_to(root)) not in g["skip"]]
    return out


def header_body(fams, defines_for=None, extra=()):
    seen, out = set(), []
    for f in fams:
        for h in [*family_headers(f), *(extra if f == fams[-1] else ())]:
            if h not in seen:
                seen.add(h)
                out.append(h)
    pre = ""
    for f in fams:
        for k, v in M.DEFINES.get(f, {}).items():
            v, unless = v if isinstance(v, tuple) else (v, None)
            pre += f"#ifndef {unless}\n#define {k} {v}\n#endif\n" if unless else f"#define {k} {v}\n"
    post = "".join(M.EPILOGUE.get(f, "") for f in fams)
    return pre + "".join(f"#if __has_include(<{h}>)\n#include <{h}>\n#endif\n" for h in out) + post, out


# --- the harvest ------------------------------------------------------------------------------------------------

def excluded(n: str):
    """Why `n` is never emitted, or None. Names are checked before the probe, so a rename is applied later."""
    if n in M.EXCLUDE_EXACT:
        return M.EXCLUDE_EXACT[n]
    for pat, why in M.EXCLUDE_PATTERNS:
        if re.fullmatch(pat, n):
            return why
    if n in M.KAIRO_RESERVED:
        return "Kairo keyword"
    if n in M.RENAME_EXACT:
        return None
    if n.startswith(M.RENAME_PREFIXES):
        return None if not re.search(r"[a-z]", n) else "lowercase"
    if n.startswith("_"):
        return "reserved"
    if "__" in n:
        return "reserved"
    if re.search(r"[a-z]", n):
        return "lowercase"
    return None


def probe_ints(t, td, body, names, depth=0) -> dict:
    """{name: (C type, value)} of the names that are integer constant expressions. One TU declares every name as a
    constexpr and the AST dump gives each value; a macro that unbalances the parser can swallow the declarations after
    it, so a name that is neither dumped nor reported is probed again in halves until each has an answer."""
    probe = os.path.join(td, f"probe{depth}_{hashlib.sha1(chr(10).join(names).encode()).hexdigest()[:10]}.cc")
    base = body.count("\n") + 1
    lines = [body]
    for i, n in enumerate(names):
        lines.append(f"constexpr auto kv_{i} = ({n});\nstatic_assert(__is_integral(decltype(+kv_{i})), \"\");\n")
    Path(probe).write_text("".join(lines))
    r = run_clang(t, ["-x", "c++", "-fsyntax-only", "-Wno-everything", "-Werror=multichar", "-ferror-limit=0", "-std=c++20", "-Xclang", "-ast-dump",
                      "-Xclang", "-ast-dump-filter=kv_", "-fno-color-diagnostics"], probe)
    out, decided, rejected = {}, set(), set()
    for m in re.finditer(r"probe\S*\.cc:(\d+):\d+: error", r.stderr):
        ln = int(m.group(1))
        if ln >= base and (ln - base) // 2 < len(names):
            decided.add((ln - base) // 2)
            rejected.add((ln - base) // 2)
    for blk in re.split(r"^Dumping kv_", r.stdout, flags=re.M)[1:]:
        m = re.match(r"(\d+):\n([^\n]*)\n\|-value: Int (-?\d+)", blk)
        idx = int(re.match(r"(\d+):", blk).group(1))
        decided.add(idx)
        if m and idx not in rejected:
            q = [x.replace("const ", "") for x in re.findall(r"'([^']+)'", m.group(2))]
            out[names[idx]] = (q[-1], int(m.group(3)), q[0])       # desugared type, value, type as written
    todo = [n for i, n in enumerate(names) if i not in decided]
    if todo and len(todo) == len(names) and len(names) == 1:
        return out                      # a single name nothing was said about: not an integer constant
    if todo and len(todo) == len(names):
        h = len(names) // 2
        todo_parts = [names[:h], names[h:]]
    elif todo:
        todo_parts = [todo]
    else:
        todo_parts = []
    for part in todo_parts:
        out.update(probe_ints(t, td, body, part, depth + 1))
    return out


FN_RE = re.compile(r"^(?:\|-|[|` ] [|`]-)FunctionDecl 0x[0-9a-f]+ (?:prev 0x[0-9a-f]+ )?<([^>]*)> (?:\S+ )*?(?:used |referenced )*(\w+) '([^']*)'")
LOC_FILE = re.compile(r"(/[^:<>,]+\.h[h]?|/[^:<>,]+/[^:<>,/]+):\d+:\d+")


def norm_type(ty):
    """One spelling per C type: no exception spec, attributes or restrict, and glibc's reserved twins of the public
    typedefs (__off_t) as the public name."""
    ty = re.sub(r"\s*\bnoexcept\b(\(\w+\))?", "", ty)
    ty = re.sub(r"\s*\b_(Nonnull|Nullable|Null_unspecified)\b", "", ty)
    ty = re.sub(r"\s*__attribute__\(\(.*?\)\)", "", ty)
    ty = re.sub(r"\s*\b__restrict\b", "", ty)
    ty = re.sub(r"\b__(\w+_t)\b", r"\1", ty)
    return re.sub(r"\s+", " ", ty).strip()


def c_functions(t, td, body) -> dict:
    """{name: [type, ...]}: the functions the manifest's headers declare at file scope (extern "C" blocks only), types
    as clang prints them, one entry per distinct type. Reserved names and compiler headers are left out."""
    tu = os.path.join(td, "api.cc")
    Path(tu).write_text(body)
    r = run_clang(t, ["-x", "c++", "-fsyntax-only", "-w", "-std=c++20", "-Xclang", "-ast-dump", "-fno-color-diagnostics"], tu)
    fns, cur, stack = {}, "", []
    for ln in r.stdout.splitlines():
        mf = LOC_FILE.findall(ln)
        if mf:
            cur = mf[-1]
        mk = re.match(r"^([| `]*)[|`]-(\w+)", ln)
        if not mk:
            continue
        depth = len(mk.group(1)) // 2
        del stack[depth:]
        stack.append(mk.group(2))
        if mk.group(2) != "FunctionDecl" or any(k != "LinkageSpecDecl" for k in stack[:-1]):
            continue
        m = FN_RE.match("|-" + ln[len(mk.group(1)) + 2:])
        if not m or "/clang/" in cur or "/c++/v1/" in cur:
            continue
        name, ty = m.group(2), m.group(3)
        if name.startswith("_") or "operator" in name:
            continue
        if ty.startswith("typeof"):
            fns.setdefault(name, [])
            continue
        fns.setdefault(name, [])
        nt = norm_type(ty)
        if nt not in fns[name]:
            fns[name].append(nt)
    return fns


TOP = re.compile(r"^[|`]-(\w+) 0x[0-9a-f]+ (?:prev 0x[0-9a-f]+ )?<[^>]*> (?:\S+:\d+(?::\d+)? )?(.*)$")
ANON = "\0"            # the struct of a `typedef struct { ... } NAME;`, until NAME is read
TYPE_NAME = re.compile(r"[A-Z][A-Z0-9_]*$")
ENUM_NAME = re.compile(r"[A-Za-z][A-Za-z0-9_]*$")


def c_types(t, td, body) -> dict:
    """For a TYPES_FROM family: {"types": {name: file}, "enums": {name: [enum type, file]}, "members": {"Struct.Field":
    type}} of the family's headers: file-scope typedefs with an all-capitals name, the enumerators of an enum that has
    such a name, and the function-pointer fields of each struct (a protocol's member functions)."""
    tu = os.path.join(td, "types.cc")
    Path(tu).write_text(body)
    r = run_clang(t, ["-x", "c++", "-fsyntax-only", "-w", "-std=c++20", "-Xclang", "-ast-dump", "-fno-color-diagnostics"], tu)
    types, enums, members, cur, rec = {}, {}, {}, "", None
    only = M.ONLY_FROM.get(t[3][-1])

    def rel(f):
        return re.sub(r"^.*?/(include|mingw|usr)/", "", f)

    def ok(name, rx):
        return rx.match(name) and "__" not in name and name not in M.TYPE_EXCLUDE

    for ln in r.stdout.splitlines():
        mf = LOC_FILE.findall(ln)
        if mf:
            cur = mf[-1]
        if "/clang/" in cur or not cur or (only and not re.search(only, cur)):
            continue
        top = TOP.match(ln)
        if top:
            kind, rest = top.groups()
            rec = None
            words = [w for w in rest.split(" '")[0].split() if w not in ("referenced", "used", "implicit")]
            if kind == "TypedefDecl" and "implicit" not in rest.split(" '")[0].split() and words and ok(words[-1], TYPE_NAME):
                types[words[-1]] = rel(cur)
                # `typedef struct { ... } NAME;`: the fields just read belong to this name
                for k in [k for k in members if k.startswith(ANON)]:
                    members[words[-1] + k[len(ANON):]] = members.pop(k)
            elif kind == "CXXRecordDecl" and "definition" in words and "struct" in words:
                nm = words[words.index("struct") + 1]
                rec = ANON if nm == "definition" else nm.lstrip("_")
            for k in [k for k in members if k.startswith(ANON)] if kind != "CXXRecordDecl" else []:
                del members[k]
            continue
        m = re.match(r"^\| [|`]-EnumConstantDecl 0x[0-9a-f]+ <[^>]*> \S+ (?:referenced )?(\w+) '(\w+)'", ln)
        if m and ok(m.group(1), ENUM_NAME) and ok(m.group(2), TYPE_NAME):
            enums[m.group(1)] = [m.group(2), rel(cur)]
            continue
        m = re.match(r"^\| [|`]-FieldDecl 0x[0-9a-f]+ <[^>]*> \S+ (?:referenced )?(\w+) '.*?'(?::'(.*)')?$", ln)
        if m and rec and "(*)" in ln:
            ty = (m.group(2) or re.findall(r"'([^']*)'", ln)[-1]).replace("(*)", "")
            members[f"{rec}.{m.group(1)}"] = norm_type(re.sub(r"\b(EFIAPI|__cdecl)\s*", "", ty))
    return {"types": types, "enums": enums, "members": members}


def guid_macros(t, td, body, macros, ints) -> dict:
    """{name: file} of the object-like macros that initialize a GUID: any that is no integer and compiles as one
    (a braced body, or the older name of such a macro)."""
    only = M.ONLY_FROM.get(t[3][-1])
    names = sorted(n for n, (f, v) in macros.items() if v and n not in ints and NAME_RE.match(n) and excluded(n) is None
                   and (only is None or re.search(only, f)))
    tu = os.path.join(td, "guids.cc")
    base = body.count("\n") + 1
    Path(tu).write_text(body + "".join(f"constexpr {M.GUID_TYPE} kg_{i} = {n};\n" for i, n in enumerate(names)))
    r = run_clang(t, ["-x", "c++", "-fsyntax-only", "-w", "-ferror-limit=0", "-std=c++20", "-fno-color-diagnostics"], tu)
    bad = {int(m.group(1)) - base for m in re.finditer(r"guids\.cc:(\d+):\d+: error", r.stderr)}
    return {n: re.sub(r"^.*?/(include|mingw|usr)/", "", macros[n][0]) for i, n in enumerate(names) if i not in bad}


def kairo_cmd(t, files, extra=(), tree_sysroot=True, full=False):
    """kairo --type-check-only on the target: with a ksys tree as its exact sysroot (a probe that needs only C headers),
    else on the target's own sysroot from the share."""
    label, triple, source, fams, arch, libc, release = t
    cmd = [Env.kairo, "--type-check-only", "--error-format=basic", "--cmax-errors=0", f"--target={triple}"]
    tree = target_tree(t, full) if tree_sysroot else None
    if tree is not None:
        cmd += [f"--sysroot={tree}", "--sysroot-exact"]
    return cmd + list(extra) + [str(f) for f in files]


def kairo_type(v: int) -> str:
    return "i64" if v < 2 ** 63 else "u64"


def namebang_refused(t, td, body, ints) -> dict:
    """{name: message} of the names NAME! cannot read on this target although clang reads them as integers: the
    expansion goes through a function-like macro (_IOW, CTL_CODE, __MSABI_LONG) or a cast to a non-integer type.
    One module of `pub eval P<i>: <type> = NAME!` per target, one line per name, errors keyed by line."""
    names = sorted(ints)
    Path(td, "probe.hh").write_text(body)
    lines = ['ffi "c++" import "probe.hh" as c']
    for i, n in enumerate(names):
        lines.append(f"pub eval P{i}: {kairo_type(ints[n]['v'])} = {n}!")
    f = Path(td, "probe.k")
    f.write_text("\n".join(lines) + "\n")
    r = sh(kairo_cmd(t, [f]))
    bad = {}
    for m in re.finditer(r"probe\.k:(\d+):\d+: error \[(\w+)\]: (.*)", r.stdout + r.stderr):
        ln = int(m.group(1))
        if ln < 2:
            raise RuntimeError(f"{t[0]}: probe module failed: {m.group(0)[:300]}")
        if ln - 2 < len(names):
            bad[names[ln - 2]] = m.group(2)
    return bad


def harvest_target(t) -> dict:
    """One target: every object-like macro of the manifest's headers with the file that defines it and the header
    that reached it, and for the integer ones the value and the C type."""
    label, triple, source, fams, arch, libc, release = t
    body, hdrs = header_body(fams, extra=M.API_RELEASES[fams[-1]]["headers"] if M.is_api(t) else ())
    with tempfile.TemporaryDirectory(prefix=f"osgen-{label}-") as td:
        tu = os.path.join(td, "tu.hh")
        Path(tu).write_text(body)
        r = run_clang(t, ["-x", "c++", "-E", "-dD", "-w", "-std=c++20"], tu)
        if r.returncode != 0:
            raise RuntimeError(f"{label}: preprocess failed: {fail_text(r.stderr)}")
        stack, owner_of, macros, fmacros = [], {}, {}, {}
        for line in r.stdout.splitlines():
            if line.startswith("# "):
                m = re.match(r'# \d+ "([^"]*)"((?: \d)*)', line)
                if not m:
                    continue
                f, flags = m.group(1), m.group(2).split()
                if "1" in flags:
                    stack.append(f)
                elif "2" in flags:
                    while stack and stack[-1] != f:
                        stack.pop()
                    if not stack:
                        stack.append(f)
                else:
                    if not stack:
                        stack.append(f)
                    else:
                        stack[-1] = f
                cur = stack[-1] if stack else f
                if cur not in owner_of:
                    own = None
                    for i, s in enumerate(stack):
                        if s == tu and i + 1 < len(stack):
                            own = stack[i + 1]
                            break
                    owner_of[cur] = own
                continue
            if line.startswith("#define "):
                m = re.match(r"#define (\w+)(\(?)(.*)$", line)
                if not m:
                    continue
                n, val = m.group(1), m.group(3).strip()
                cur = stack[-1] if stack else ""
                if cur in ("<built-in>", "<command line>", tu):
                    continue
                if m.group(2) == "(":
                    fmacros[n] = len(re.match(r"\(([^)]*)\)", "(" + m.group(3)).group(1).split(",")) if m.group(3) else 0
                    continue
                macros[n] = (cur, val)
            elif line.startswith("#undef "):
                n = line.split()[1]
                macros.pop(n, None)
                fmacros.pop(n, None)

        def spelled(path):
            if not path:
                return None
            for h in hdrs:
                if path.endswith("/" + h):
                    return h
            return os.path.basename(path)

        only = M.ONLY_FROM.get(fams[-1])
        cands = {n: v for n, v in macros.items() if NAME_RE.match(n) and v[1] != "" and excluded(n) is None
                 and not re.search(M.EXCLUDE_FILES, v[0]) and (only is None or re.search(only, v[0]))}
        raw = probe_ints(t, td, body, sorted(cands))
        ints = {}
        typed = fams[-1] in M.TYPES_FROM
        for n, (ctype, val, sugar) in raw.items():
            f, _ = cands[n]
            ints[n] = {"t": ctype, "v": val, "f": re.sub(r"^.*?/(include|mingw|usr)/", "", f),
                       "h": spelled(owner_of.get(f)) or "?"}
            if typed:
                ints[n]["s"] = sugar
        defined = sorted(n for n in cands)
        refused = namebang_refused(t, td, body, ints)
        # a typed family's functions are its structs' members; what its headers declare beside them are helper
        # libraries of the header's own project, which no image can link
        fns = {} if typed else c_functions(t, td, body)
        out = {"label": label, "defined": defined, "ints": ints, "fmacros": fmacros, "refused": refused, "fns": fns}
        if typed:
            out.update(c_types(t, td, body))
            out["guids"] = guid_macros(t, td, body, macros, ints)
    return out


def harvest_cmd(a):
    todo = [LABELS[l] for l in a.targets] if a.targets else M.TARGETS
    out = Env.work.parent / "harvest"
    out.mkdir(parents=True, exist_ok=True)
    t0 = time.time()
    for t in todo:
        target_tree(t)      # ksys builds share a stage cache: one at a time, before the pool

    def one(t):
        s = time.time()
        d = harvest_target(t)
        (out / f"{t[0]}.json").write_text(json.dumps(d, sort_keys=True))
        return f"{t[0]}: {len(d['defined'])} candidates, {len(d['ints'])} integers, {time.time() - s:.1f}s"

    with cf.ThreadPoolExecutor(a.j) as ex:
        for msg in ex.map(one, todo):
            print(msg, flush=True)
    print(f"harvest: {len(todo)} targets in {time.time() - t0:.0f}s")
    return 0


# --- gen --------------------------------------------------------------------------------------------------------

import os_gen_emit as G  # noqa: E402
import os_syscalls  # noqa: E402

HARVEST_DIR = lambda: Env.work.parent / "harvest"   # noqa: E731
GEN_STEMS_RESERVED = {"sys", "libc", "types", "nr", "module"}


def load_harvest(labels):
    H = {}
    for l in labels:
        f = HARVEST_DIR() / f"{l}.json"
        if not f.is_file():
            raise SystemExit(f"os_gen: no harvest for {l}: run `os_gen.py harvest` first")
        H[l] = json.loads(f.read_text())
    return H


def layout_sizes() -> tuple:
    """{arch: {struct: (size, align)}} the Linux targets of an arch agree on, and the structs they disagree on."""
    sizes, disagree = {}, {}
    exprs = [f"{k}(struct {s})" for s in M.LAYOUT_STRUCTS for k in ("sizeof", "alignof")]
    for arch in G.ARCH_GUARD:
        per = []
        for t in M.TARGETS:
            if t[5] in ("glibc", "musl") and t[4] == arch:
                body, _ = header_body(t[3])
                with tempfile.TemporaryDirectory(prefix="osgen-lay-") as td:
                    per.append(probe_ints(t, td, body, exprs))
        sizes[arch] = {}
        for s in M.LAYOUT_STRUCTS:
            vals = {(p.get(f"sizeof(struct {s})", (None, None))[1], p.get(f"alignof(struct {s})", (None, None))[1]) for p in per}
            if len(vals) == 1 and None not in next(iter(vals)):
                sizes[arch][s] = next(iter(vals))
            else:
                disagree.setdefault(s, []).append(arch)
    return sizes, disagree


def hand_files(libos: Path, mod: str, generated: set) -> list:
    d = libos / mod
    return [f for f in sorted(d.glob("*.k")) if f.stem not in generated and f.stem != "module"] if d.is_dir() else []


def kairo_part(files):
    """(entries, bound): what the hand-written files of a module export and the C names they call."""
    ents, bound = set(), set()
    for f in files:
        src = f.read_text()
        bound |= set(re.findall(r"\bc::(?!os::)([A-Za-z_]\w*)\s*\(", src))
        bound |= {"os::" + n for n in re.findall(r"\bc::os::([A-Za-z_]\w*)\s*\(", src)}
        r = sh([Env.kairo, "--type-check-only", "--print-ast=tree", f])
        own = False
        for ln in r.stdout.splitlines():
            # the dump has one section per file, the imports' (fid 1..) after this file's (fid 0)
            if ln.startswith("=============="):
                own = "for fid 0 =" in ln
                continue
            if not own:
                continue
            m = re.search(r"FunctionDecl pub\s+(\w+)\((.*)\)(?: -> (.+))?$", ln)
            if m:
                ents.add("fn %s(%s) -> %s" % (m.group(1), strip_names(m.group(2)), (m.group(3) or "void").strip()))
                continue
            m = re.search(r"TypeAliasDecl pub\s+(\w+)", ln)
            if m:
                ents.add("type " + m.group(1))
    return ents, bound


def strip_names(params):
    out, depth, cur = [], 0, ""
    for ch in params:
        if ch in "(<[":
            depth += 1
        elif ch in ")>]":
            depth -= 1
        if ch == "," and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    if cur.strip():
        out.append(cur)
    return ", ".join((p.split(":", 1)[1] if ":" in p else p).strip() for p in out)


def generate(libos_seed: Path, with_api=True, with_layout=True, partial=False) -> tuple:
    """Everything the generator writes, as ({relative path: text}, report)."""
    t0 = time.time()
    targets = [t for t in M.TARGETS if not partial or (HARVEST_DIR() / f"{t[0]}.json").is_file()]
    H = load_harvest([t[0] for t in targets])
    seed = G.read_seed(libos_seed)
    entries, rep = G.build_model(H, seed, targets, legacy_names())
    G.split_areas(entries)
    files = {}
    stems = collections.defaultdict(set)
    for mod, d in entries.items():
        by = collections.defaultdict(list)
        for e in d.values():
            m, stem = G.layout(e)
            assert stem not in GEN_STEMS_RESERVED, f"area {stem} of {m} is a hand-written file's name"
            by[(m, stem)].append(e)
        type_imports = (["self::types::*"] if (libos_seed / mod / "types.k").is_file() else []) + \
                       ([] if mod == "posix" else ["os::posix::types::*"])
        for (m, stem), es in by.items():
            files[f"Lib/os/{m}/{stem}.k"] = G.area_file(m, stem, es, M.SHIM[m], type_imports)
            stems[m].add(stem)
        files[f"Lib/os/{mod}/module.k"] = G.blank_module(mod)
    # one values and one GUID header per shim: os::legacy's EFI areas read os::uefi's
    for shim in sorted(set(M.SHIM[m] for m in entries)):
        mods = [m for m in sorted(entries) if M.SHIM[m] == shim]
        stem = shim.rsplit(".", 1)[0]
        vals = [e for m in mods for e in entries[m].values() if e.value]
        if vals:
            files[f"Lib/os/include/{stem}_values.hh"] = G.values_header(stem, vals, shim)
        guids = [e for m in mods for e in entries[m].values() if e.kind == "guid"]
        if guids:
            files[f"Lib/os/include/{stem}_guids.hh"] = G.guids_header(stem, guids, shim)
    for mod in sorted(M.TYPES_FROM):
        if mod in entries:
            files[f"Lib/os/include/{mod}_headers.hh"] = G.headers_header(mod, family_headers(mod), M.SHIM[mod])
    tab = os_syscalls.load(SYSCALLS_DIR())
    files["Lib/os/linux/nr.k"] = G.nr_file(tab["abi"])
    stems["linux"].add("nr")
    layout_report = {}
    if with_layout:
        sizes, disagree = layout_sizes()
        files["Lib/os/include/linux_layout.hh"] = G.layout_header(sizes)
        layout_report = {"pinned": {a: len(v) for a, v in sizes.items()}, "disagree": disagree}
    if with_api:
        files.update(api_files(H, entries, tab, libos_seed, stems))
    files.update(arch_files(libos_seed))
    files["Lib/os/gen.lock"] = lock_text(files, H, entries)
    rep["layout"] = layout_report
    rep["seconds"] = round(time.time() - t0, 1)
    rep["stems"] = {m: sorted(s) for m, s in stems.items()}
    return files, rep, entries


def legacy_names() -> set:
    """The C names of the LEGACY_FROM family that EDK2 marks as EFI 1.1's: defined in a header whose description
    carries LEGACY_MARK, or in the statement right under a comment that does."""
    out = set()
    mark = re.compile(M.LEGACY_MARK)
    g = M.HEADER_GLOBS[M.LEGACY_FROM]
    root = Env.share / g["input"]
    for h in family_headers(M.LEGACY_FROM):
        f = root / h
        if not f.is_file():
            continue
        lines = f.read_text(errors="replace").splitlines()
        head = "\n".join(lines[: next((i for i, l in enumerate(lines) if l.strip().startswith("**/")), 0)])
        whole = bool(mark.search(head))
        hot = False
        for l in lines:
            s = l.strip()
            if s.startswith("//"):
                hot = hot or bool(mark.search(s))
                continue
            if not s:
                continue
            m = re.match(r"#define\s+(\w+)", s) or re.match(r"typedef\s+[\w\s\*]+?\b(\w+)\s*;", s)
            if m and (hot or whole):
                out.add(m.group(1))
            hot = False
    return out


def SYSCALLS_DIR():
    """The share's derived syscall table: beside the api-headers of the staging share, else in the share itself."""
    near = Env.api_headers.parent.parent / "linux-syscalls"
    return near if near.is_dir() else Env.share / "linux-syscalls"


def api_files(H, entries, tab, libos, stems) -> dict:
    """Lib/os/<module>/api.txt for every module."""
    # an API release's functions are not callable at the floor: none is listed
    floor = [t for t in M.TARGETS if not M.is_api(t)]
    members = {"posix": [t[0] for t in floor if "posix" in t[3]]}
    for f in M.FAMILIES[1:]:
        members[f] = [t[0] for t in floor if (M.LEGACY_FROM if f == "legacy" else f) in t[3]]
    out = {}
    sig = tab["sig"]
    for mod, labels in members.items():
        per_f = [H[l]["fns"] for l in labels if l in H]
        per_m = [H[l]["fmacros"] for l in labels if l in H]
        if not per_f:
            continue
        if mod == "posix":
            names = set.intersection(*[set(f) for f in per_f])
            mnames = set.intersection(*[set(m) for m in per_m])
        else:
            names = set().union(*[set(f) for f in per_f])
            mnames = set().union(*[set(m) for m in per_m])
        fns, macros = {}, {}
        for f in per_f:
            for n in names & set(f):
                fns.setdefault(n, [])
                for ty in f[n]:
                    if ty not in fns[n]:
                        fns[n].append(ty)
        for m in per_m:
            for n in mnames & set(m):
                macros.setdefault(n, set()).add(m[n])
        hand = hand_files(libos, mod, stems.get(mod, set()))
        kents, bound = kairo_part(hand)
        if mod not in entries:
            continue
        for e in entries.get(mod, {}).values():
            kents.add(f"type {e.name}" if e.kind == "type" else f"eval {e.name}: {e.ty}")
        # a typed family's functions are its structs' members; each lands in the module that exports the struct
        if any(m in M.TYPES_FROM for m in (mod, M.LEGACY_FROM if mod == "legacy" else mod)):
            mine = {e.name for e in entries[mod].values() if e.kind == "type"}
            fns = {}
            for l in labels:
                for k, ty in H.get(l, {}).get("members", {}).items():
                    if k.split(".")[0] in mine and ty not in fns.setdefault(k, []):
                        fns[k].append(ty)
            macros = {} if mod == "legacy" else macros
        sys_ = {}
        if mod == "linux":
            src = "".join(f.read_text() for f in hand)
            seen = {}
            for abi, rows in tab["abi"].items():
                for name, (num, entry) in rows.items():
                    seen.setdefault(name, entry)
            for name, entry in seen.items():
                sys_[name] = (tab["sig"].get(entry, "?"), "+" if f"NR_{name.upper()}" in src else " ")
        out[f"Lib/os/{mod}/api.txt"] = G.api_text(kents, bound, fns, macros, sys_)
    return out


# --- os::arch -----------------------------------------------------------------------------------------------------

KAIRO_OF = {c: k for k, c in reversed(G.C_OF.items())} | {"bool": "bool", "void": "void"}


def kairo_of(cty: str) -> str:
    """The Kairo spelling of a shim header's parameter or result type: a scalar, or a pointer to one."""
    t = cty.replace("const ", "").strip()
    if t.endswith("*"):
        return "unsafe *" + kairo_of(t[:-1])
    if t not in KAIRO_OF:
        raise RuntimeError(f"os::arch: no Kairo type for C type '{cty}'")
    return KAIRO_OF[t]


def arch_ast(fam: str, libos: Path) -> list:
    """[(file, node)] of every declaration the shim header of `fam` brings in, its namespaces' members included, in
    source order. clang's JSON names a location's file only where it differs from the location before, so the file
    is carried along the walk."""
    hdr = libos / "include" / f"arch_{fam}.hh"
    with tempfile.TemporaryDirectory(prefix="osgen-arch-") as td:
        tu = Path(td, "tu.cc")
        tu.write_text(f'#include "{hdr}"\n')
        r = sh([Env.bin("kcc"), f"--target={M.ARCH[fam]['triple']}", "-fsyntax-only", "-Xclang", "-ast-dump=json", tu])
    if r.returncode != 0:
        raise RuntimeError(f"os::arch::{fam}: {hdr.name} does not compile: {fail_text(r.stdout + r.stderr)}")
    out, cur = [], [""]

    def see(loc):
        for part in (loc.get("spellingLoc"), loc.get("expansionLoc"), loc):
            if part and "file" in part:
                cur[0] = part["file"]

    def walk(node, ns):
        see(node.get("loc", {}))
        here = cur[0]
        for k in ("begin", "end"):
            see(node.get("range", {}).get(k, {}))
        if node.get("kind") == "FunctionDecl" and not node.get("isImplicit"):
            out.append((here, ns, node))
        inner_ns = ns + [node["name"]] if node.get("kind") == "NamespaceDecl" else ns
        for ch in node.get("inner", []):
            walk(ch, inner_ns)

    walk(json.loads(r.stdout), [])
    return out


def arch_files(libos: Path) -> dict:
    """Lib/os/arch/<family>.k for every architecture, os::arch's areas beside its hand-written cpu.k (an area, not a
    folder: os is four segments deep at most), and Lib/os/arch/api.txt. <family>.k wraps each function the shim
    header defines in namespace os::arch::<family>; api.txt's [c] lists the functions and function-like macros of
    every family's intrinsic headers, `+` on those a shim header calls."""
    files = {}
    res = Env.resource()
    all_kents, all_bound, all_fns, all_macros, stems = set(), set(), {}, {}, set()
    for fam, a in M.ARCH.items():
        hdr = libos / "include" / f"arch_{fam}.hh"
        text = hdr.read_text()
        decls = arch_ast(fam, libos)
        cfns, macros, shims = {}, {}, []
        for f, ns, n in decls:
            if Path(f).name in a["take"] and not ns:
                cfns.setdefault(n["name"], [])
                if n["type"]["qualType"] not in cfns[n["name"]]:
                    cfns[n["name"]].append(n["type"]["qualType"])
            elif ns == ["os", "arch", fam] and Path(f).resolve() == hdr.resolve():
                shims.append(n)
        for h in a["take"]:
            for m in re.finditer(r"^\s*#\s*define\s+(\w+)\(([^)]*)\)", (res / h).read_text(), re.M):
                macros.setdefault(m.group(1), set()).add(len([x for x in m.group(2).split(",") if x.strip()]))
        body = text.split("namespace " + fam, 1)[-1]
        bound = {n for n in set(cfns) | set(macros) if re.search(rf"\b{re.escape(n)}\b", body)}
        rows, kents = [], set()
        for n in shims:
            name = n["name"]
            params = [(p.get("name", f"a{i}"), kairo_of(p["type"]["qualType"]))
                      for i, p in enumerate(c for c in n.get("inner", []) if c.get("kind") == "ParmVarDecl")]
            ret = kairo_of(n["type"]["qualType"].split("(", 1)[0])
            unsafe = any(t.startswith("unsafe") for _, t in params)
            doc = re.search(rf"((?:^[ \t]*///.*\n)+)(?:^.*\n)??^.*\b{re.escape(name)}\(", text, re.M)
            rows += [f"    {d.strip()}" for d in (doc.group(1).splitlines() if doc else [])]
            sig = ", ".join(f"{p}: {t}" for p, t in params)
            tail = ("unsafe " if unsafe else "") + ("" if ret == "void" else f"-> {ret} ")
            call = f"c::os::arch::{fam}::{name}({', '.join(p for p, _ in params)})"
            # the header's target("...") goes on the wrapper too: a wrapper without it calls a function built
            # for features it lacks, which the target-feature check refuses (the caller checks CPUID first)
            feat = re.search(rf'__attribute__\(\(target\("([^"]+)"\)\)\)[^;{{(]*\b{re.escape(name)}\(', text)
            rows += ([f'    @target("{feat.group(1)}")'] if feat else [])
            rows += [f"    pub inline fn {name}({sig}) {tail}{{", f"        {'' if ret == 'void' else 'return '}{call}", "    }", ""]
            kents.add(f"fn {name}({', '.join(t for _, t in params)}) -> {ret}")
        path = f"Lib/os/arch/{fam}.k"
        files[path] = G.banner(path, f"os::arch::{fam}: the functions of include/arch_{fam}.hh.",
                               ["Generated by Scripts/os_gen.py from that header, which wraps the compiler's",
                                "intrinsics; a function exists only on the architecture that has it. Do not",
                                "edit: add the function to the header and regenerate."]) \
            + "\n" + "\n".join([f"eval if {a['guard']} {{", f'    ffi "c++" import "../include/arch_{fam}.hh" as c', ""] + rows[:-1] + ["}"]) + "\n"
        stems.add(fam)
        all_kents |= kents
        all_bound |= bound
        for n, tys in cfns.items():
            all_fns.setdefault(n, [])
            all_fns[n] += [t for t in tys if t not in all_fns[n]]
        for n, ar in macros.items():
            all_macros.setdefault(n, set()).update(ar)
    ents, hbound = kairo_part(hand_files(libos, "arch", stems))
    files["Lib/os/arch/api.txt"] = G.api_text(all_kents | ents, all_bound | hbound, all_fns, all_macros, {})
    return files


def lock_text(files: dict, H: dict, entries: dict) -> str:
    lines = ["# generated by Scripts/os_gen.py; do not edit. `os_gen.py check` regenerates and compares.",
             "schema = 1", "", "[harvest]"]
    for l in sorted(H):
        lines.append(f'"{l}" = "{G.sha(json.dumps(H[l], sort_keys=True).encode())}"')
    lines += ["", "[names]"]
    for mod in sorted(entries):
        lines.append(f"{mod} = {len(entries[mod])}")
    lines += ["", "[outputs]"]
    for p in sorted(files):
        if p != "Lib/os/gen.lock":
            lines.append(f'"{p}" = "{G.sha(files[p].encode())}"')
    return "\n".join(lines) + "\n"


def gen_cmd(a):
    libos = (a.seed or ROOT / "Lib/os").resolve()
    files, rep, entries = generate(libos, with_api=not a.no_api, with_layout=not a.no_layout, partial=a.partial)
    out = a.out.resolve()
    for p, text in files.items():
        f = out / p
        f.parent.mkdir(parents=True, exist_ok=True)
        f.write_text(text)
    (out / "report.json").write_text(json.dumps(rep, indent=1, default=list))
    print(f"gen: {len(files)} files in {rep['seconds']}s")
    for mod in sorted(entries):
        print(f"  {mod}: {len(entries[mod])} names, {len(rep['stems'].get(mod, []))} files")
    print(f"  moved {len(rep['moved'])}, dropped {len(rep['dropped'])}")
    return 0


# --- oracle -----------------------------------------------------------------------------------------------------

C_TYPES = {"i8": "signed char", "u8": "unsigned char", "i16": "short", "u16": "unsigned short", "i32": "int",
           "u32": "unsigned int", "i64": "long long", "u64": "unsigned long long", "isize": "long", "usize": "unsigned long",
           "ClockId": "clockid_t", "ModeT": "mode_t", "TcFlag": "tcflag_t"}
GUARDED_ROW = re.compile(r"^\s*eval if defined!\((\w+)\) \{ pub eval (\w+)\s*:\s*(\w+)\s*=\s*(.+?) \}\s*$")
PLAIN_ROW = re.compile(r"^\s*pub eval (\w+)\s*:\s*(\w+)\s*=\s*(.+?)\s*$")


def oracle_rows(f: Path) -> list:
    """[(Kairo name, Kairo type, C name, guarded)] of the rows of a generated area file that read a C macro."""
    rows = []
    for ln in f.read_text().splitlines():
        g = GUARDED_ROW.match(ln)
        if g:
            guard, name, ty, expr = g.groups()
        else:
            m = PLAIN_ROW.match(ln)
            if not m:
                continue
            guard, (name, ty, expr) = None, m.groups()
        c = re.search(r"(\w+)!", expr)
        cname = c.group(1) if c else (guard if expr.startswith("c::os::value::") else None)
        if cname and ty in C_TYPES:
            rows.append((name, ty, cname, guard is not None))
    return rows


def oracle_cpp(fam: str, stem: str, rows: list) -> str:
    ns = f"kairo::os::{fam}::{stem}"
    out = [f"// generated by Scripts/os_gen.py oracle from {fam}/{stem}.k", f'#include "{M.SHIM[fam]}"', ""]
    for name, ty, cname, guarded in rows:
        if guarded:
            out.append(f"#if defined({cname})")
        out.append(f"constexpr long long oracle_{name} = (long long)({C_TYPES[ty]})({cname});")
        if guarded:
            out += [f"#define OS_ORACLE_HAS_{name} 1", "#endif"]
    out.append("")
    for cname in sorted({r[2] for r in rows}):
        out.append(f"#undef {cname}")
    out += ["", "#undef errno      // os::<family>::errno is a namespace in the emitted header", f'#include "kairo/os/{fam}/{stem}.hh"', ""]
    for name, ty, cname, guarded in rows:
        if guarded:
            out.append(f"#if defined(OS_ORACLE_HAS_{name})")
        out.append(f'static_assert((long long){ns}::{name} == oracle_{name}, "{name}");')
        if guarded:
            out.append("#endif")
    return "\n".join(out) + "\n"


def oracle_prepare(fam: str, f: Path, rows: list, hdr: Path):
    """The rows of one constants file the emitted header at `hdr` carries a value for, and how many were left out.
    A constant the header only declares (`extern T const NAME;`: a negative bound such as INT_MIN is not folded to
    a literal) has no value for the C++ side to compare. None when the file folds to no header at all."""
    if not hdr.is_file():                  # nothing in the file folds to a literal
        return None
    text = hdr.read_text()
    declared = set(re.findall(r"extern [\w ]+ const (\w+);", text))
    defined = set(re.findall(r"inline constexpr [\w ]+ const (\w+) ?=", text))
    # a negative bound written as -(cast of its magnitude) overflows in C++: left out of the header too
    badneg = set(re.findall(r"constexpr [\w ]+ const (\w+) ?=\(\(-\(static_cast<[^>]+>\(\d+\)\)\)\);", text))
    if badneg:
        hdr.write_text("".join(l for l in text.splitlines(keepends=True) if not any(f" {b} =" in l for b in badneg)))
    opaque = (declared - defined) | badneg
    emitted = set(re.findall(r"const (\w+)\s*(?:=|;)", text))
    opaque |= {r[0] for r in rows if r[0] not in emitted}      # the header does not carry the name
    return [r for r in rows if r[0] not in opaque], len([r for r in rows if r[0] in opaque])


def oracle_cmd(a):
    """Every constants file of a family against clang on one target: emit the file's header with kairo and
    static_assert each constant against the macro it reads, converted to the constant's C type.

    One kairo compile emits the headers of every file (an entry that imports them all: the C headers are parsed
    once, not once per file), and the C++ sides are checked in parallel. A failed combined compile is redone one
    file at a time, so the diagnostic names the file."""
    libos = (a.libos or ROOT / "Lib/os").resolve()
    fam = a.family
    tgt = a.target
    kcc = a.kcc or Env.bin("kcc")
    work = [(f, rows) for f in sorted((libos / fam).glob("*.k")) if (rows := oracle_rows(f))]
    n_rows = bad = skipped = 0
    hd = Path(a.tmp) / tgt / fam                     # per --tmp, so concurrent lit tests never share a file
    hd.mkdir(parents=True, exist_ok=True)

    def emit(entry, d):
        d.mkdir(parents=True, exist_ok=True)
        return sh([Env.kairo, entry, "--type-check-only", f"--target={tgt}", "--os-dir", libos, "--emit-headers", d])

    entry = hd / "all.k"
    entry.write_text("".join(f"import os::{fam}::{f.stem} as m{i}\n" for i, (f, _) in enumerate(work)) + "fn main() {}\n")
    combined = emit(entry, hd).returncode == 0
    prepared = []
    for f, rows in work:
        if combined:
            d = hd
        else:
            d = hd / f.stem
            r = emit(f, d)
            if r.returncode != 0:
                print(f"{f}: kairo failed on {tgt}: {fail_text(r.stdout + r.stderr)}")
                bad += 1
                continue
        p = oracle_prepare(fam, f, rows, d / "kairo/os" / fam / f"{f.stem}.hh")
        if p is None:
            skipped += len(rows)
            continue
        rows, n_opaque = p
        skipped += n_opaque
        cpp = d / f"{f.stem}.oracle.cpp"
        cpp.write_text(oracle_cpp(fam, f.stem, rows))
        prepared.append((f, d, cpp, len(rows)))

    def syntax(job):
        f, d, cpp, n = job
        return job, sh([kcc, f"--target={tgt}", "-std=c++20", "-fsyntax-only", "-I", d, "-I", libos / "include", cpp])

    with cf.ThreadPoolExecutor(max_workers=max(1, a.j)) as ex:
        for (f, d, cpp, n), r in ex.map(syntax, prepared):
            if r.returncode != 0:
                print(f"{f}: oracle failed on {tgt}: {(r.stdout + r.stderr)[-800:]}")
                bad += 1
            n_rows += n
    print(f"oracle {fam} {tgt}: {n_rows} constants checked, {skipped} left out (declared, not folded), {bad} files failed")
    return 1 if bad else 0


def check_cmd(a):
    """Regenerate into a scratch dir and compare with Lib/os: exit 1 listing every file that differs."""
    libos = (a.seed or ROOT / "Lib/os").resolve()
    files, rep, _ = generate(libos)
    bad = []
    for p, text in sorted(files.items()):
        f = ROOT / p
        if not f.is_file() or f.read_text() != text:
            bad.append(p)
    # a generated file the generator no longer writes (an area whose names left)
    for d in sorted(p for p in (ROOT / "Lib/os").iterdir() if p.is_dir() and p.name != "include"):
        for f in sorted(d.glob("*.k")):
            rel = f"Lib/os/{d.name}/{f.name}"
            if rel not in files and "Generated by Scripts/os_gen.py" in f.read_text()[:900]:
                bad.append(rel + " (stale)")
    print(f"os_gen check: {len(files)} files, {len(bad)} differ")
    for p in bad[:40]:
        print("  differs:", p)
    return 1 if bad else 0


def selftest(a):
    """Placement and layout rules on a synthetic harvest: no compiler, no share."""
    assert Env.env().get("KAIRO_SYSROOT_SHARE") != ".", "no share given must not export the current directory as one"
    assert fail_text("warning: a\nerror: b\nwarning: c").startswith("error: b")
    def tg(label, fams):
        return (label, "x", "kcc", fams, "x86_64", "x", None)
    targets = [tg("L1", ["posix", "linux"]), tg("L2", ["posix", "linux"]), tg("D1", ["posix", "darwin"]),
               tg("W1", ["windows"]), tg("F1", ["posix", "freebsd"]),
               ("FA", "x", "api", ["posix", "freebsd"], "x86_64", "freebsd", "99.0")]

    def h(ints, defined=None, refused=()):
        d = {n: {"t": "int", "v": v, "f": f, "h": f} for n, (v, f) in ints.items()}
        return {"defined": sorted(defined or d), "ints": d, "fmacros": {}, "refused": {r: "R001E" for r in refused}, "fns": {}}
    H = {"L1": h({"O_RDONLY": (0, "fcntl.h"), "EPOLLIN": (1, "sys/epoll.h"), "SO_X": (5, "sys/socket.h")}),
         "L2": h({"O_RDONLY": (0, "fcntl.h"), "EPOLLIN": (1, "sys/epoll.h")}),
         "D1": h({"O_RDONLY": (0, "fcntl.h"), "SO_X": (7, "sys/socket.h")}, defined=["O_RDONLY", "SO_X", "EPOLLIN"]),
         "W1": h({"ERROR_SUCCESS": (0, "winerror.h")}, refused=["ERROR_SUCCESS"]),
         "F1": h({"O_RDONLY": (0, "fcntl.h"), "IN_LOOPBACKNET": (127, "netinet/in.h")}),
         "FA": h({"IN_LOOPBACKNET": (127, "netinet/in.h"), "IN_CREATE": (0x100, "sys/inotify.h"),
                  "SYS_inotify_rm_watch": (594, "sys/syscall.h"), "O_NEWER": (1, "fcntl.h")})}
    entries, rep = G.build_model(H, {}, targets)
    fail = []

    def want(cond, msg):
        if not cond:
            fail.append(msg)
    want("O_RDONLY" in entries["posix"], "O_RDONLY is defined everywhere: posix")
    want(entries["posix"]["O_RDONLY"].guard, "every posix name is guarded")
    want("EPOLLIN" in entries["linux"] and "EPOLLIN" not in entries.get("darwin", {}), "EPOLLIN is non-integer on D1: linux only")
    want(entries["linux"]["EPOLLIN"].guard, "linux names are guarded: a user sysroot can carry older kernel headers")
    want(G.fits("i32", [-2 ** 31]) and not G.fits("i32", [2 ** 31]), "range check")
    want("SO_X" in entries["linux"] and entries["linux"]["SO_X"].guard, "SO_X lacks on L2: linux, guarded")
    want(entries["windows"]["ERROR_SUCCESS"].rhs == "c::os::value::error_success", "a refused name binds the value header")
    fb = entries.get("freebsd", {})
    want("O_RDONLY" in entries["posix"], "an API release lacking a name does not vote it out of posix")
    want("IN_CREATE" in fb and not fb["IN_CREATE"].guard and fb["IN_CREATE"].rhs == "0x100"
         and fb["IN_CREATE"].members == ["F1"], "an API release's name the floor lacks: unguarded, its value, live at the floor")
    want(fb.get("SYS_INOTIFY_RM_WATCH") and fb["SYS_INOTIFY_RM_WATCH"].rhs == "594", "an API syscall number, renamed, in decimal")
    want("O_NEWER" not in fb and fb["IN_LOOPBACKNET"].rhs == "IN_LOOPBACKNET!" and fb["IN_LOOPBACKNET"].members == ["F1"],
         "only `take` names the floor lacks come from an API release; the floor places the rest")
    want(G.kname("_SC_PAGESIZE") == "SC_PAGESIZE" and G.kname("_IOW") == "_IOW", "_SC_ loses the underscore, others keep it")
    want(G.kname("__GLIBC_MINOR__") == "GLIBC_MINOR" and excluded("__GLIBC_MINOR__") is None, "glibc's release is taken, renamed")
    want(G.kairo_type([0, 2 ** 31], ["unsigned int"]) == "u32" and G.kairo_type([-1, 5], ["int"]) == "i32", "type from range")
    want(G.kairo_type([2 ** 63], ["unsigned long"]) == "u64", "a value past i64 is u64")
    want(excluded("interface") == "lowercase" and excluded("__X") == "reserved" and excluded("F_FSCTL") and excluded("EINVAL") is None,
         "exclusion rules")
    for m in fail:
        print("FAIL:", m)
    print("os_gen selftest:", "FAIL" if fail else "ok")
    return 1 if fail else 0


# --- verify -----------------------------------------------------------------------------------------------------

def verify_cmd(a):
    """The count gate: on every target, every name the harvest says the target defines resolves in the generated
    modules (and the hand-written modules of the family type-check beside them). A guard that comes out false for a
    defined name, or a plain name the target lacks, is an error here. Needs a compiler that takes --os-dir."""
    libos = (a.libos or ROOT / "Lib/os").resolve()
    kairo = Env.kairo
    seed = G.read_seed(libos)
    H = load_harvest([t[0] for t in M.TARGETS])
    entries, _ = G.build_model(H, seed, legacy=legacy_names())
    G.split_areas(entries)
    todo = [LABELS[l] for l in a.targets] if a.targets else [t for t in M.TARGETS if t[0] in H and not M.is_api(t)]
    bad = 0
    for t in todo:
        label, triple, source, fams, arch, libc, release = t
        by = collections.defaultdict(list)
        count = 0
        for mod in fams + (["legacy"] if M.LEGACY_FROM in fams else []):
            for e in entries.get(mod, {}).values():
                if label in e.members or e.extra:
                    m, stem = G.layout(e)
                    by[(m, stem)].append(e.name)
                    count += 1
        lines = []
        for (m, stem), names in sorted(by.items()):
            lines.append(f"import os::{m}::{stem}::{{")
            lines += [f"    {n}," for n in sorted(set(names))]
            lines.append("}")
        for m in fams:
            for hf in sorted((libos / m).glob("*.k")):
                if hf.stem in {"libc", "sys", "types"}:
                    lines.append(f"import os::{m}::{hf.stem}")
        lines.append("fn main() -> i32 { return 0 }")
        with tempfile.TemporaryDirectory(prefix="osgen-ver-") as td:
            f = Path(td, "verify.k")
            f.write_text("\n".join(lines) + "\n")
            cmd = kairo_cmd(t, [f], [f"--os-dir={libos}"], full=True)
            r = sh(cmd, timeout=3600)
        errs = re.findall(r"error \[(\w+)\]: (.*)", r.stdout + r.stderr)
        print(f"verify {label}: {count} names expected live, {len(errs)} errors")
        for e in errs[:5]:
            print("   ", e)
        bad += len(errs)
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["harvest", "gen", "check", "oracle", "selftest", "verify"])
    ap.add_argument("--kairo", type=Path)
    ap.add_argument("--share", type=Path)
    ap.add_argument("--work", type=Path)
    ap.add_argument("--api-headers", type=Path, help="glibc/api-headers of the staging share (default: build/os-gen/share)")
    ap.add_argument("--targets", nargs="*")
    ap.add_argument("--out", type=Path)
    ap.add_argument("--seed", type=Path, help="gen: the Lib/os whose rows carry the types and hand forms to keep (default: this tree's)")
    ap.add_argument("--no-api", action="store_true")
    ap.add_argument("--partial", action="store_true", help="gen: use the targets that have a harvest (a trial run)")
    ap.add_argument("--family")
    ap.add_argument("--target")
    ap.add_argument("--tmp")
    ap.add_argument("--kcc")
    ap.add_argument("--libos", type=Path)
    ap.add_argument("--no-layout", action="store_true")
    ap.add_argument("-j", type=int, default=4)
    a = ap.parse_args()
    if a.kairo:
        Env.kairo = a.kairo.resolve()
    if a.share:
        Env.share = a.share.resolve()
    if a.api_headers:
        Env.api_headers = a.api_headers.resolve()
    if a.work:
        Env.work = a.work.resolve()
    if a.cmd != "selftest" and (not str(Env.share) or not Env.share.is_dir()):
        sys.exit("os_gen: no sysroot share (--share or KAIRO_SYSROOT_SHARE)")
    return {"harvest": harvest_cmd, "gen": gen_cmd, "oracle": oracle_cmd, "check": check_cmd, "selftest": selftest, "verify": verify_cmd}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
