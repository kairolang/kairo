// sys::watch type-checks on every hosted target: inotify (Linux, musl and
// glibc, 64- and 32-bit), FSEvents and kqueue (macOS), kqueue (FreeBSD,
// NetBSD), ReadDirectoryChangesExW and the plain call (Windows, MinGW and
// MSVC), with one program written the same for all of them.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-i686-linux-musl, sysroot-i686-linux-gnu, sysroot-x86_64-freebsd, sysroot-aarch64-freebsd, sysroot-x86_64-netbsd
// REQUIRES: sysroot-x86_64-windows-gnu, sysroot-i686-windows-gnu, sysroot-x86_64-windows-msvc
// REQUIRES: sysroot-arm64-macosx, sysroot-x86_64-macosx
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-linux-musl %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-linux-gnu %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-unknown-freebsd %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target i686-windows-gnu %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/watch_lib/use_watch.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// CLEAN-NOT: error
// CLEAN-NOT: warning
