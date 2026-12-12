// A by-name sysroot is stamped with the digest of the share's registry.toml
// it was built under. After the share is rebuilt (its registry changes) the
// stamp no longer matches, the cached root is a miss and the driver goes to
// ksys, which keys the root on the new inputs; with a matching stamp the
// cached root serves as before. A by-name entry with no stamp (hand-made)
// is never judged. A cached root stands in for the build ksys would run.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc
// UNSUPPORTED: host-windows
// RUN: rm -rf %t && mkdir -p %t/cache/sysroots/k1/include %t/cache/by-name %t/cache/by-name-share %t/share
// RUN: printf 'triple = "aarch64-linux-gnu-glibc2.28"\nclang_triple = "aarch64-unknown-linux-gnu"\ninclude_dirs = ["include"]\nlib_dirs = ["include"]\n' > %t/cache/sysroots/k1/SYSROOT.toml
// RUN: ln -s ../sysroots/k1 %t/cache/by-name/aarch64-linux-gnu-glibc2.28
// RUN: printf 'schema = "1"\n\n[inputs]\n' > %t/share/registry.toml
//
// No stamp: the entry is served.
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kcc --target=aarch64-linux-gnu-glibc2.28 -### -c %s > %t/nostamp.out 2>&1
// RUN: %FileCheck %s --check-prefix=SERVED < %t/nostamp.out
//
// A stamp of this registry: served.
// RUN: sha256sum %t/share/registry.toml | cut -d ' ' -f1 > %t/cache/by-name-share/aarch64-linux-gnu-glibc2.28
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kcc --target=aarch64-linux-gnu-glibc2.28 -### -c %s > %t/fresh.out 2>&1
// RUN: %FileCheck %s --check-prefix=SERVED < %t/fresh.out
// SERVED-NOT: building sysroot
// SERVED:     -isysroot {{[^ ]*}}/cache/sysroots/k1
//
// The share changed after the entry was published: the entry is stale and
// is not used. -### lists the jobs without building a root, so the line has
// no sysroot at all.
// RUN: printf '# rebuilt\n' >> %t/share/registry.toml
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache KAIRO_SYSROOT_SHARE=%t/share %kcc --target=aarch64-linux-gnu-glibc2.28 -### -c %s > %t/stale.out 2>&1
// RUN: %FileCheck %s --check-prefix=STALE < %t/stale.out
// STALE:     -triple aarch64-{{(unknown-)?}}linux-gnu
// STALE-NOT: sysroots/k1
