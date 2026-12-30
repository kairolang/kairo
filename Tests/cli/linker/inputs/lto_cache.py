"""lto_cache.py KAIRO INPUT TARGET DIR: the ThinLTO cache words KAIRO gives lld for TARGET, then
the entries four links under those words leave in it: one, the same again, one of a changed
input, and the first input under a kld whose LLVM revision was exchanged."""
import os
import re
import subprocess
import sys
from pathlib import Path

kairo, source, target, tmp = sys.argv[1:]
tmp = Path(tmp)
tmp.mkdir(parents=True)
macho = "apple" in target
kld = str(Path(kairo).with_name("kld"))


def run(*argv, **env):
    return subprocess.run(argv, check=True, stdout=subprocess.PIPE, text=True, env=dict(os.environ, **env)).stdout


def cache_words(no_cache):
    line = run(kairo, source, f"--target={target}", "--print-ld-args", KAIRO_NO_CACHE=no_cache,
               KAIRO_CACHE_DIR=str(tmp / "cache")).replace('"', "").split()
    if macho and "-cache_path_lto" in line:
        at = line.index("-cache_path_lto")
        return line[at:at + 3]
    return [w for w in line if w.startswith("--thinlto-cache-")]


def link(linker, value):
    (tmp / "a.c").write_text(f"int f(void) {{ return {value}; }}\n")
    run(str(Path(kairo).with_name("kcc")), f"--target={target}", "-flto=thin", "-c", str(tmp / "a.c"), "-o", str(tmp / "a.o"))
    shape = ["-flavor", "gnu", "-shared"]
    if macho:
        shape = ["-flavor", "darwin", "-dylib", "-arch", "arm64", "-platform_version", "macos", "14.0", "14.0"]
    run(linker, *shape, str(tmp / "a.o"), "-o", str(tmp / "a.out"), *words)
    return sum(1 for _ in (tmp / "cache" / "lto").glob("llvmcache-*"))


def other_revision():
    data, n = re.subn(rb"\0[0-9a-f]{40}\0", b"\0" + b"0" * 40 + b"\0", Path(kld).read_bytes())
    if n == 0:
        sys.exit("no revision in " + kld)
    copy = tmp / "kld"
    copy.write_bytes(data)
    copy.chmod(0o755)
    if sys.platform == "darwin":
        run("codesign", "-f", "-s", "-", str(copy))
    return str(copy)


print("words without a cache:", cache_words("1"))
words = cache_words("0")
print("capped:", words[-1:] == ["--thinlto-cache-policy=cache_size_bytes=4g"])
print("first link:", link(kld, 1))
print("same again:", link(kld, 1))
print("changed input:", link(kld, 2))
print("other revision:", link(other_revision(), 1))
