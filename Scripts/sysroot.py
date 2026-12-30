#!/usr/bin/env python3
"""The input tree ksys makes sysroots from: the tree, the compile tables in it, and the builds that check them."""
from common import run_command

COMMANDS = {
    "inputs": ("sysroot.inputs", "write the input tree, or one family of it", "--only mingw"),
    "runtimes-recipe": ("sysroot.runtimes_recipe", "compile tables of compiler-rt, libunwind and libc++",
                        "--only x86_64-linux-musl"),
    "runtimes-template": ("sysroot.runtimes_template", "the rules those tables follow, checked against each table",
                          "--recipe build/sysroot-share/runtimes-recipe --out DIR"),
    "runtimes-build": ("sysroot.runtimes_build", "build one target's runtimes from its table, without CMake",
                       "x86_64-linux-musl --out DIR"),
    "mingw-recipe": ("sysroot.mingw_recipe", "sources and compile tables of mingw-w64-crt", "--share DIR"),
    "mingw-build": ("sysroot.mingw_build", "build one arch's mingw-w64-crt from its table", "x86_64 --out DIR"),
    "wasi-recipe": ("sysroot.wasi_recipe", "sources and compile tables of wasi-libc", "--share DIR"),
    "wasi-build": ("sysroot.wasi_build", "build wasi-libc from its table", "wasm32-wasi --out DIR"),
    "sdk-overlays": ("sysroot.sdk_overlays", "prebuilt runtimes for the Apple and MSVC SDKs", "--check build/sdk-overlays"),
    "glibc-abilists": ("sysroot.glibc_abilists", "the symbols of every glibc release",
                       "project build/sysroot-share/glibc/abilists x86_64 2.31 libc"),
    "glibc-headers": ("sysroot.glibc_headers", "glibc's installed headers, one copy for every arch",
                      "build --git DIR --linux DIR --work DIR --out DIR"),
    "glibc-crt": ("sysroot.glibc_crt", "sources and compile tables of glibc's start files",
                  "--git DIR --linux DIR --work DIR --out DIR"),
    "glibc-stubs": ("sysroot.glibc_stubs", "read a shared library's symbols, or compare two", "extract libc.so.6"),
}

if __name__ == "__main__":
    run_command(__doc__, COMMANDS)
