// The sys library as written type-checks on each kind of target it has a backend for:
// every function of every module a target has is called by lib/use_base.k and
// lib/use_hosted.k. A module a target does not have fails with its reason.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-windows-gnu, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py check | %FileCheck --check-prefix=STATIC %s
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/lib/use_base.k %S/lib/use_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/lib/use_base.k %S/lib/use_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/lib/use_base.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/lib/use_hosted.k || true; } 2>&1 | %FileCheck --check-prefix=LOST %s
// STATIC: sys_gen check: ok
// CLEAN-NOT: error
// CLEAN-NOT: warning
// LOST-DAG: error [R010E]: "dl does not exist on wasi: a shared library needs a loader and a file system to load from"
// LOST-DAG: error [R010E]: "signal does not exist on wasi: WASI delivers no signals"
