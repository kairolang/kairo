// A cached sysroot that ksys built (it holds .kairo-sysroot.json) and that has no stamp comes
// from 0.3.3 or older, which wrote none: another libc, and headers of another LLVM. It is a
// miss, so an upgrade does not compile against it. The same entry with the stamp of this share
// is served, and so is a root that ksys built elsewhere and that is linked in by hand.
// sysroot_cache_share_stamp.k has the entry whose root is made by hand, which needs no stamp

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// UNSUPPORTED: host-windows
// RUN: rm -rf %t && mkdir -p %t/cache/sysroots/k1/include %t/cache/by-name %t/cache/by-name-share %t/share
// RUN: printf 'triple = "aarch64-linux-gnu"\nllvm_version = "22.1.0"\ninclude_dirs = ["include"]\nlib_dirs = ["include"]\n' > %t/cache/sysroots/k1/SYSROOT.toml
// RUN: printf '{"generated_by":"ksys kairo-0.3.3"}\n' > %t/cache/sysroots/k1/.kairo-sysroot.json
// RUN: ln -s ../sysroots/k1 %t/cache/by-name/aarch64-linux-gnu-glibc2.28
// RUN: printf 'schema = "1"\n\n[inputs]\n' > %t/share/registry.toml
//
// -### lists the jobs without building a root, so the line has no sysroot at all
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kcc --target=aarch64-linux-gnu-glibc2.28 -### -c %s > %t/old.out 2>&1
// RUN: %FileCheck %s --check-prefix=OLD < %t/old.out
// OLD:     -triple aarch64-{{(unknown-)?}}linux-gnu
// OLD-NOT: sysroots/k1
//
// RUN: { sha256sum %t/share/registry.toml || shasum -a 256 %t/share/registry.toml; } | cut -d ' ' -f1 > %t/cache/by-name-share/aarch64-linux-gnu-glibc2.28
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kcc --target=aarch64-linux-gnu-glibc2.28 -### -c %s > %t/own.out 2>&1
// RUN: %FileCheck %s --check-prefix=OWN < %t/own.out
// OWN: -isysroot {{[^ ]*}}/cache/sysroots/k1
//
// RUN: rm %t/cache/by-name-share/aarch64-linux-gnu-glibc2.28 %t/cache/by-name/aarch64-linux-gnu-glibc2.28
// RUN: mkdir %t/built && cp -r %t/cache/sysroots/k1 %t/built/mine
// RUN: ln -s %t/built/mine %t/cache/by-name/aarch64-linux-gnu-glibc2.28
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kcc --target=aarch64-linux-gnu-glibc2.28 -### -c %s > %t/mine.out 2>&1
// RUN: %FileCheck %s --check-prefix=MINE < %t/mine.out
// MINE: -isysroot {{[^ ]*}}/built/mine
