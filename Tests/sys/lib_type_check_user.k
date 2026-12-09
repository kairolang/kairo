// sys::user type-checks on every hosted target: getpwnam_r and getgrnam_r (Linux, macOS,
// FreeBSD, NetBSD), LookupAccountNameW and netapi32's calls (Windows, MinGW and MSVC). On
// WASI each function is a compile error with its reason, and the module is lost on UEFI
// and the 16-bit and 32-bit legacy targets.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-x86_64-freebsd, sysroot-x86_64-netbsd, sysroot-x86_64-windows-gnu
// REQUIRES: sysroot-x86_64-windows-msvc, sysroot-arm64-macosx, sysroot-x86_64-macosx, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/user_lib/use_user_posix.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/user_lib/use_user_posix.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/user_lib/use_user_posix.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/user_lib/use_user_posix.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/user_lib/use_user_posix.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/user_lib/use_user_posix.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/user_lib/use_user_posix.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/user_lib/use_user_windows.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/user_lib/use_user_windows.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/user_lib/use_user_posix.k 2>&1 || true; } | %FileCheck --check-prefix=WASI %s
// CLEAN-NOT: error
// CLEAN-NOT: warning
// WASI: error [SC396E]: 'user_by_name' is unavailable: WASI has no users
// WASI: error [SC396E]: 'user_by_id' is unavailable: WASI has no users
// WASI: error [SC396E]: 'group_by_name' is unavailable: WASI has no users
// WASI: error [SC396E]: 'group_by_id' is unavailable: WASI has no users
// WASI: error [SC396E]: 'current_user' is unavailable: WASI has no users
