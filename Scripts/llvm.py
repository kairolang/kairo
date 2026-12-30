#!/usr/bin/env python3
"""The LLVM a Kairo tree is built from and ships: building it, staging it into a tree, and the host's own pieces."""
from common import run_command

COMMANDS = {
    "host": ("llvm.host", "build and stage the patched LLVM for this host", "--dry-run"),
    "cross": ("llvm.cross", "build the static LLVM and clang tree of a shipping host", "x86_64-linux-musl"),
    "fast": ("llvm.fast", "compile a cross LLVM's archives to machine code once, for quick links", "x86_64-linux-musl"),
    "stage": ("llvm.stage", "stage clang, its resource dir and Lib/ into a build tree", "build/x86_64-linux-musl/release"),
    "host-sysroot": ("llvm.host_sysroot", "flags and checks for the sysroot in $KAIRO_HOST_SYSROOT", "--check"),
    "component-ld": ("llvm.component_ld", "build the wasm-component-ld a tree ships", "x86_64-linux-musl"),
    "rust-linker": ("llvm.rust_linker", "kcc as the linker of a rustc build",
                    "--kcc <kcc> --target x86_64-unknown-freebsd -- a.o -o a"),
}

if __name__ == "__main__":
    run_command(__doc__, COMMANDS)
