// sys::watch is a compile error with the reason where it is lost, never a
// run-time failure: WASI (no call reports a change, and the host changes the
// same directories) and bare freestanding (no file system). A real build
// for WASI stops at the module's reason; the generated module carries the
// reason for the other tiers.

import sys::watch

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %s || true; } 2>&1 | %FileCheck --check-prefix=WASI %s
// RUN: %FileCheck --check-prefix=GEN %s < %t.sys/watch.k
// WASI: watch.k:{{[0-9]+}}:5: error [R010E]: "watch does not exist on wasi: WASI has no call that reports a change to a file or a directory, and the host changes the same directories, so nothing in the program can stand in for one"
// GEN-DAG: compile_error!("watch does not exist on freestanding: a bare machine has no file system to watch")
// GEN-DAG: compile_error!("watch does not exist on wasi: WASI has no call that reports a change to a file or a directory, and the host changes the same directories, so nothing in the program can stand in for one")
