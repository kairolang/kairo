// The sys functions added beside use_base.k and use_hosted.k's type-check
// on every kind of target that has them: file times, locks and copies,
// raw terminal mode and env::set on the hosted targets, and sync's wait
// and wakes and the environment lock on WASI too.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-x86_64-freebsd, sysroot-x86_64-netbsd, sysroot-x86_64-windows-gnu
// REQUIRES: sysroot-x86_64-windows-msvc, sysroot-arm64-macosx, sysroot-x86_64-macosx, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/lib/use_more_base.k %S/lib/use_more_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/lib/use_more_base.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// CLEAN-NOT: error
// CLEAN-NOT: warning
