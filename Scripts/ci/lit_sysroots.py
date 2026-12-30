"""Add the cross-target sysroots the lit suite compiles for to a tree.

    ci.py lit-sysroots --repo OWNER/NAME --tag TAG --archive NAME --sums FILE --into DIR

A tree's own sysroot/ holds only its target's roots (the seed archive's, or
Darwin's from ci-deps), but the suite also compiles for Linux (gnu and musl),
wasi, windows-gnu and Darwin targets everywhere. With no root, the compiler
builds one through ksys on first use; on Windows that ran past lit's per-test
limit. The archive (ci-deps) holds those roots with no symlinks, so it unpacks
the same on every runner. A root DIR already has is kept: it is the one the
tree was built and staged with.

The same script unpacks the release share (kairo-share-llvm<major>, made by
ci.py pack-sysroots --share) into a tree's share/kairo: its top-level dirs are
added the same way, one the tree already has is kept.

Portable on purpose: it needs neither gh nor the zstd tool (the REST API with
GH_TOKEN; zstd if on PATH, else the zstandard module).
"""
import argparse, contextlib, json, os, shutil, subprocess, sys, tarfile

from ci.gh_api import api
from common import sha256


def download(repo, tag, name, token, dest):
    rel = json.load(api(f"https://api.github.com/repos/{repo}/releases/tags/{tag}", token))
    asset = next((a for a in rel["assets"] if a["name"] == name), None)
    if asset is None:
        sys.exit(f"::error::{repo} release {tag} has no asset {name}")
    with api(asset["url"], token, "application/octet-stream") as r, open(dest, "wb") as f:
        shutil.copyfileobj(r, f, 1 << 20)


@contextlib.contextmanager
def tar_stream(path):
    """A readable stream of the tar inside the .tar.zst. Nothing holds `path` open after the with block:
    zstd outlives its last byte, and Windows deletes no open file."""
    if shutil.which("zstd"):
        with subprocess.Popen(["zstd", "-dc", path], stdout=subprocess.PIPE) as z:
            yield z.stdout
            # tarfile stops at the end mark; zstd still writes the padding behind it
            while z.stdout.read(1 << 20):
                pass
        if z.returncode != 0:
            sys.exit(f"::error::zstd failed on {os.path.basename(path)}")
        return
    try:
        import zstandard
    except ImportError:
        subprocess.run([sys.executable, "-m", "pip", "install", "--quiet", "zstandard"], check=True)
        import zstandard
    with open(path, "rb") as f:
        yield zstandard.ZstdDecompressor(max_window_size=1 << 27).stream_reader(f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", required=True)
    ap.add_argument("--tag", required=True)
    ap.add_argument("--archive", required=True)
    ap.add_argument("--sums", required=True)
    ap.add_argument("--into", required=True)
    a = ap.parse_args()

    want = next((l.split()[0] for l in open(a.sums) if l.split()[-1] == a.archive), None)
    if want is None:
        sys.exit(f"::error::{a.sums} has no line for {a.archive}")
    tmp = os.path.join(os.environ.get("RUNNER_TEMP", "."), a.archive)
    download(a.repo, a.tag, a.archive, os.environ["GH_TOKEN"], tmp)
    got = sha256(tmp)
    if got != want:
        sys.exit(f"::error::{a.archive}: sha256 {got}, {a.sums} says {want}")

    os.makedirs(a.into, exist_ok=True)
    have = {n for n in os.listdir(a.into) if os.path.isdir(os.path.join(a.into, n))}
    added, kept = set(), set()
    with tar_stream(tmp) as stream, tarfile.open(fileobj=stream, mode="r|") as tar:
        for m in tar:
            top = m.name.split("/", 1)[0]
            if top in have:
                kept.add(top)
                continue
            if not (m.isfile() or m.isdir()) or m.name.startswith("/") or ".." in m.name.split("/"):
                sys.exit(f"::error::unexpected member {m.name!r} in {a.archive}")
            tar.extract(m, a.into)
            added.add(top)
    os.remove(tmp)
    print(f"added {len(added)} roots: {' '.join(sorted(added))}")
    if kept:
        print(f"kept the tree's own: {' '.join(sorted(kept))}")
