// sys::net and the socket operations of sys::poll type-check on each hosted
// target: Linux (glibc and musl, x86_64 and aarch64), FreeBSD, NetBSD,
// Windows (MinGW and MSVC) and macOS (arm64 and x86_64). net_lib/use_net.k
// calls every function they have.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-x86_64-freebsd, sysroot-x86_64-netbsd, sysroot-x86_64-windows-gnu
// REQUIRES: sysroot-x86_64-windows-msvc, sysroot-arm64-macosx, sysroot-x86_64-macosx
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py matrix | %FileCheck --check-prefix=MATRIX %s
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/net_lib/use_net.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// MATRIX: net::accept accept4 hand:accept_darwin accept4 accept4 hand:accept_uefi hand:accept_windows accept4 lost lost lost lost
// MATRIX: net::connect hand:connect_posix hand:connect_posix hand:connect_posix hand:connect_posix hand:connect_uefi connect hand:connect_wasip2 lost lost lost lost
// MATRIX: net::send sendto sendto sendto sendto hand:send_uefi send hand:send_wasip2 lost lost lost lost
// CLEAN-NOT: error
// CLEAN-NOT: warning
