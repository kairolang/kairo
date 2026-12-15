// ensure's last step points <cache>/by-name/<name> at the finished
// sysroot. Doing it again leaves the sysroot where it is, and a by-name
// entry that cannot be written is reported with its path and the system's
// message. A finished sysroot put under the key by hand stands in for the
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
// Twice: the second replaces the first's entry.
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache %ksys -q --share %t/share ensure riscv32-linux-musl | %FileCheck %s --check-prefix=HIT
// RUN: test -f %t/cache/sysroots/$(cat %t/key)/.ok
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache %ksys -q --share %t/share ensure riscv32-linux-musl | %FileCheck %s --check-prefix=HIT
// RUN: test -f %t/cache/sysroots/$(cat %t/key)/.ok
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache %ksys ls | %FileCheck %s --check-prefix=LS
// HIT: sysroots{{[/\\][0-9a-f]+$}}
// LS:  riscv32-linux-musl  {{.*}}sysroots{{[/\\][0-9a-f]+$}}
//
// A file where the by-name directory goes.
// RUN: rm -rf %t/cache/by-name && touch %t/cache/by-name
// RUN: { env KAIRO_SYSROOT_CACHE=%t/cache %ksys -q --share %t/share ensure riscv32-linux-musl 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=FAIL
// FAIL: ksys: error [P010E]: cannot {{create|write}} {{.*}}by-name{{.*}}: {{[A-Za-z]+}}
// FAIL: exit 3
