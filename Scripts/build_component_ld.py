#!/usr/bin/env python3
"""Builds the pinned wasm-component-ld for one host tree with cargo.

    python3 Scripts/build_component_ld.py <tree-triple> [--out DIR] [--llvm-mingw DIR]

A wasm32-wasip2 program is a component, and kld links it with wasm-component-ld
(Bytecode Alliance). Every host tree ships the tool in bin/ beside lld, so this
builds it for the tree's triple (build.py's --target names, cross_llvm.FAMILIES)
into DIR/bin (default build/wasm-component-ld/<tree-triple>), where
Scripts/stage_tree.py picks it up. Linkers, per tree OS:
  Linux    rust-lld with Rust's own musl crt: static, needs nothing installed
  Windows  llvm-mingw's <arch>-w64-mingw32-clang (--llvm-mingw or $LLVM_MINGW),
           the same mingw-w64 and LLVM runtimes the windows-gnu trees are built on
  Darwin   the host's own (xcrun) clang: only on a macOS host
Bumping VERSION means refreshing Scripts/license-texts/wasm-component-ld-* from the
new crate and its Cargo.lock (collect_licenses.py's wasm-component-ld entry).
"""
from __future__ import annotations

import argparse
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERSION = "0.5.31"

# tree triple -> (Rust target, linker kind). A triple missing here has no linker story yet.
TARGETS = {
    "x86_64-linux-musl":        ("x86_64-unknown-linux-musl", "musl"),
    "i686-linux-musl":          ("i686-unknown-linux-musl", "musl"),
    "aarch64-linux-musl":       ("aarch64-unknown-linux-musl", "musl"),
    "armv7-linux-musl":         ("armv7-unknown-linux-musleabihf", "musl"),
    "riscv64-linux-musl":       ("riscv64gc-unknown-linux-musl", "musl"),
    "x86_64-windows-gnu":       ("x86_64-pc-windows-gnullvm", "mingw"),
    "i686-windows-gnu":         ("i686-pc-windows-gnullvm", "mingw"),
    "aarch64-windows-gnu":      ("aarch64-pc-windows-gnullvm", "mingw"),
    "arm64-apple-macosx11.0":   ("aarch64-apple-darwin", "darwin"),
    "x86_64-apple-macosx10.15": ("x86_64-apple-darwin", "darwin"),
}


def die(msg: str) -> "NoReturn":
    print(f"[component-ld] FAIL: {msg}", flush=True)
    sys.exit(1)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("triple", help="the host tree's triple, as build.py --target names it")
    ap.add_argument("--out", type=Path, help="install root (default build/wasm-component-ld/<triple>)")
    ap.add_argument("--llvm-mingw", type=Path, default=os.environ.get("LLVM_MINGW"),
                    help="an llvm-mingw install (Windows trees)")
    a = ap.parse_args()
    if a.triple not in TARGETS:
        die(f"no wasm-component-ld build for {a.triple} (known: {', '.join(TARGETS)})")
    rust, kind = TARGETS[a.triple]
    out = a.out or ROOT / "build" / "wasm-component-ld" / a.triple

    env = dict(os.environ)
    var = "CARGO_TARGET_" + rust.upper().replace("-", "_")
    if kind == "musl":
        env[var + "_LINKER"] = "rust-lld"
    elif kind == "mingw":
        if not a.llvm_mingw:
            die("a Windows tree needs llvm-mingw: pass --llvm-mingw or set LLVM_MINGW")
        arch = rust.split("-")[0]
        cc = Path(a.llvm_mingw) / "bin" / f"{arch}-w64-mingw32-clang"
        if not cc.is_file():
            die(f"{cc} is missing")
        env[var + "_LINKER"] = str(cc)
        # libunwind linked in, so the exe needs no DLL beside it that bundle_windows would chase.
        env[var + "_RUSTFLAGS"] = "-C target-feature=+crt-static"
    elif platform.system() != "Darwin":
        die(f"{a.triple} is built on a macOS host (no Darwin linker here)")
    else:
        env.setdefault("MACOSX_DEPLOYMENT_TARGET", a.triple.split("macosx")[1])

    if shutil.which("rustup"):
        subprocess.run(["rustup", "target", "add", rust], check=True)
    cmd = ["cargo", "install", "--locked", "--force", "wasm-component-ld", "--version", VERSION,
           "--target", rust, "--root", str(out)]
    print("[component-ld] " + " ".join(cmd), flush=True)
    subprocess.run(cmd, check=True, env=env)
    exe = out / "bin" / ("wasm-component-ld" + (".exe" if kind == "mingw" else ""))
    if not exe.is_file():
        die(f"cargo finished but {exe} is missing")
    print(exe, flush=True)


if __name__ == "__main__":
    main()
