// A sysroot cache that cannot be written fails with the path and the
// system's message, from the kairo driver's on-demand build as from ksys:
// never a bare error code. A by-name entry with no key in it names no
// sysroot. A finished sysroot put under the key by hand stands in for the
// build.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, kcc, shell
// RUN: rm -rf %t && mkdir -p %t/cache/sysroots
// RUN: cp -r %S/inputs/share %t/share && mkdir -p %t/share/runtimes
// RUN: %ksys --print-runtimes-revision > %t/share/runtimes/REVISION
// RUN: { env KAIRO_SYSROOT_CACHE=%t/cache %ksys --share %t/share ensure riscv32-linux-musl 2>&1 || true; } | sed -n 's/.*key //p' | tr -d '\r' > %t/key
// RUN: mkdir -p %t/cache/sysroots/$(cat %t/key)
// RUN: touch %t/cache/sysroots/$(cat %t/key)/.ok
// RUN: printf 'triple = "riscv32-linux-musl"\n' > %t/cache/sysroots/$(cat %t/key)/SYSROOT.toml
//
// An empty by-name entry is dangling.
// RUN: mkdir -p %t/cache/by-name && touch %t/cache/by-name/riscv32-linux-musl
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache %ksys ls | %FileCheck %s --check-prefix=EMPTY
// EMPTY: riscv32-linux-musl  (dangling)
//
// A file where the by-name directory goes: the driver names it. The
// driver keys the root itself (its tools are kairo's).
// RUN: { env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kairo %s --type-check-only --target=riscv32-linux-musl 2>&1 || true; } | sed -n 's/.*key //p' | tr -d '\r' > %t/dkey
// RUN: mkdir -p %t/cache/sysroots/$(cat %t/dkey)
// RUN: touch %t/cache/sysroots/$(cat %t/dkey)/.ok
// RUN: printf 'triple = "riscv32-linux-musl"\n' > %t/cache/sysroots/$(cat %t/dkey)/SYSROOT.toml
// RUN: rm -rf %t/cache/by-name && touch %t/cache/by-name
// RUN: { env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kairo %s --type-check-only --target=riscv32-linux-musl 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=PUBLISH
// PUBLISH: building sysroot for riscv32-linux-musl, first time only
// PUBLISH: error [P010E]: cannot {{create|write}} {{.*}}by-name{{.*}}: {{[A-Za-z]+}}
// PUBLISH: exit 3
//
// A cache under a file: the lock cannot be made.
// RUN: touch %t/afile
// RUN: { env KAIRO_SYSROOT_CACHE=%t/afile/cache KAIRO_SYSROOT_SHARE=%t/share %kairo %s --type-check-only --target=riscv32-linux-musl 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=LOCK
// LOCK: error [P010E]: cannot lock {{.*}}afile{{[/\\]}}cache{{[/\\]}}locks{{[/\\]}}{{[0-9a-f]+}}.lock: {{[A-Za-z]+}}
// LOCK: exit 3
// RUN: { env KAIRO_SYSROOT_CACHE=%t/afile/cache %ksys -q --share %t/share ensure riscv32-linux-musl 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=KSYS-LOCK
// KSYS-LOCK: ksys: error [P010E]: cannot lock {{.*}}afile{{.*}}.lock: {{[A-Za-z]+}}
// KSYS-LOCK: exit 3
