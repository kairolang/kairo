// sys::process, sys::osthread and fs::copy type-check on every hosted
// target, and the Windows argument quoting round trip (which runs only on
// a Windows host) type-checks for both Windows targets. On WASI both
// modules fail the build with their reason.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-x86_64-freebsd, sysroot-x86_64-netbsd, sysroot-x86_64-windows-gnu
// REQUIRES: sysroot-x86_64-windows-msvc, sysroot-arm64-macosx, sysroot-x86_64-macosx, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/proc_lib/use_proc_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/proc_lib/use_proc_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/proc_lib/use_proc_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/proc_lib/use_proc_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/proc_lib/use_proc_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/proc_lib/use_proc_hosted.k %S/proc_lib/quote_round_trip.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/proc_lib/use_proc_hosted.k %S/proc_lib/quote_round_trip.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/proc_lib/use_proc_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/proc_lib/use_proc_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/proc_lib/use_lost.k 2>&1 || true; } | %FileCheck --check-prefix=WASI %s
// CLEAN-NOT: error
// CLEAN-NOT: warning
// WASI-DAG: process does not exist on wasi: the tier runs one program and cannot start another
// WASI-DAG: osthread does not exist on wasi: WASI without wasi-threads runs one thread
