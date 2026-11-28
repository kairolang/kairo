// `ksys build --libc-only --out` copies the libc products into the out
// directory with their symlinks kept as symlinks: each soname link and dev
// link reads the same relative target it has in the product, so it resolves
// inside the copy, and no library is written twice as two regular files.
// The library a link names stays a regular file with its execute bit.
// --libc-only stops after the libc stages, so no runtimes are built.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, kcc, ksys-share, shell, host-linux, host-x86_64
// RUN: rm -rf %t && mkdir -p %t/share/runtimes
// RUN: for e in %sysgen_share/*; do case "$(basename "$e")" in runtimes|registry.toml) ;; *) ln -s "$e" %t/share/ ;; esac; done
// RUN: %ksys --print-runtimes-revision > %t/share/runtimes/REVISION
// RUN: python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import ksys_env; print(ksys_env.tree_sha256(sys.argv[2]))" %S/inputs %t/share/runtimes > %t/rt.sha
// RUN: sed "s/^\"runtimes\"  *= \"[0-9a-f]*\"/\"runtimes\" = \"$(cat %t/rt.sha)\"/" %sysgen_share/registry.toml > %t/share/registry.toml
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache %ksys --share %t/share build x86_64-linux-gnu-glibc2.31 --libc-only --out %t/x86 > %t/build.log 2>&1
//
// RUN: cd %t/x86/lib && for l in libc.so.6 ld-linux-x86-64.so.2 libpthread.so.0 libpthread.so; do if test -L $l; then echo "$l -> $(readlink $l)"; else echo "$l is not a link"; fi; done | %FileCheck %s --check-prefix=LINK
// LINK: libc.so.6 -> libc-2.31.so
// LINK-NEXT: ld-linux-x86-64.so.2 -> ld-2.31.so
// LINK-NEXT: libpthread.so.0 -> libpthread-2.31.so
// LINK-NEXT: libpthread.so -> libpthread.so.0
//
// RUN: cd %t/x86/lib && test -e libc.so.6 && test -e libpthread.so
// RUN: cd %t/x86/lib && test -f libc-2.31.so && test ! -L libc-2.31.so && test -x libc-2.31.so
//
// RUN: rm -rf %t/cache %t/x86
