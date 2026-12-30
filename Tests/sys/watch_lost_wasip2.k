// sys::watch is a compile error with its reason on WASI preview 2, as it is on
// preview 1, and the modules beside it still build there.

import sys::watch
import sys::fs
import sys::handle
import sys::poll

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasip2 %s || true; } 2>&1 | %FileCheck %s --implicit-check-not="error ["
// CHECK: watch.k:{{[0-9]+}}:5: error [R010E]: "watch does not exist on wasip2: WASI has no call that reports a change to a file or a directory, and the host changes the same directories, so nothing in the program can stand in for one"
