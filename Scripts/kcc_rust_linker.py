#!/usr/bin/env python3
"""kcc as the linker of a rustc build, with two rewrites kcc does not do itself yet.

    python3 Scripts/kcc_rust_linker.py --kcc <kcc> --target <llvm triple> -- <rustc's linker arguments>

rustc links through a cc-style driver. Pointing CARGO_TARGET_<RUST_TRIPLE>_LINKER at an
executable that runs this file makes the toolchain's own kcc that driver, so a Rust program
for a BSD or macOS host links against the sysroot and SDK overlay the release already ships.
Exists only until kcc accepts a .rlib linker input and a FreeBSD -pie link finds its start
file; then the linker is kcc itself and this file goes away.
"""
from __future__ import annotations

import os
import sys


def rewrite(args: list[str], triple: str) -> list[str]:
    """kcc's argument list for the arguments rustc gave its linker."""
    out = [f"--target={triple}"]
    for a in args:
        if a.endswith(".rlib"):
            a = "-Wl," + a        # kcc refuses the suffix as a driver input; the linker reads it as an archive
        elif a == "-pie" and ("freebsd" in triple or "netbsd" in triple):
            a = "-no-pie"         # kcc looks for rcrt1.o, which the BSD sysroots do not carry
        out.append(a)
    return out


def self_check() -> None:
    r = rewrite(["-m64", "a.o", "/t/libstd-1f.rlib", "-o", "x", "-pie"], "x86_64-unknown-freebsd")
    assert r == ["--target=x86_64-unknown-freebsd", "-m64", "a.o", "-Wl,/t/libstd-1f.rlib", "-o", "x", "-no-pie"], r
    d = rewrite(["-pie", "b.rlib", "c.a"], "arm64-apple-macosx11.0")
    assert d == ["--target=arm64-apple-macosx11.0", "-pie", "-Wl,b.rlib", "c.a"], d
    print("kcc_rust_linker self-check: ok")


def main() -> None:
    if sys.argv[1:] == ["--self-check"]:
        return self_check()
    av = sys.argv[1:]
    if len(av) < 5 or av[0] != "--kcc" or av[2] != "--target" or av[4] != "--":
        sys.exit("usage: kcc_rust_linker.py --kcc KCC --target TRIPLE -- ARGS...")
    kcc, triple, args = av[1], av[3], av[5:]
    os.execv(kcc, [kcc, *rewrite(args, triple)])


if __name__ == "__main__":
    main()
