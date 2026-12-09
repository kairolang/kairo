// Abstract Unix socket names are Linux's: OsAddr::unix_abstract off Linux is a
// compile error naming the reason, and on Linux it still type-checks.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-freebsd, sysroot-x86_64-netbsd
// REQUIRES: sysroot-x86_64-windows-gnu, sysroot-x86_64-windows-msvc, sysroot-arm64-macosx, sysroot-x86_64-macosx
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/unavail_lib/use_unix_abstract.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/unavail_lib/use_unix_abstract.k 2>&1 || true; } | %FileCheck --check-prefix=OFF %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/unavail_lib/use_unix_abstract.k 2>&1 || true; } | %FileCheck --check-prefix=OFF %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/unavail_lib/use_unix_abstract.k 2>&1 || true; } | %FileCheck --check-prefix=OFF %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/unavail_lib/use_unix_abstract.k 2>&1 || true; } | %FileCheck --check-prefix=OFF %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/unavail_lib/use_unix_abstract.k 2>&1 || true; } | %FileCheck --check-prefix=OFF %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/unavail_lib/use_unix_abstract.k 2>&1 || true; } | %FileCheck --check-prefix=OFF %s
// CLEAN-NOT: error
// OFF: use_unix_abstract.k:{{[0-9]+}}:{{[0-9]+}}: error [SC396E]: 'unix_abstract' is unavailable: abstract Unix names are Linux's
