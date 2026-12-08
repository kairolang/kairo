// What WASI cannot do is a compile error that says why, never a run-time
// failure: permission bits, file locks, a terminal's size and its raw mode.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn use() panic(FsError!) {
    const h = handle::stdin()
    fs::set_mode(OsStr::of("x"), 0o644)
    fs::lock(h, fs::LockKind::Shared)
    fs::try_lock(h, fs::LockKind::Exclusive)
    fs::unlock(h)
    tty::size(h)
    const m = tty::enter_raw(h)
    tty::restore(h, m)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %s || true; } 2>&1 | %FileCheck %s
// CHECK-DAG: error [SC396E]: 'set_mode' is unavailable: WASI has no permission bits
// CHECK-DAG: error [SC396E]: 'lock' is unavailable: WASI has no file locks
// CHECK-DAG: error [SC396E]: 'try_lock' is unavailable: WASI has no file locks
// CHECK-DAG: error [SC396E]: 'unlock' is unavailable: WASI has no file locks
// CHECK-DAG: error [SC396E]: 'size' is unavailable: WASI cannot ask a terminal its size
// CHECK-DAG: error [SC396E]: 'enter_raw' is unavailable: WASI has no terminal modes
// CHECK-DAG: error [SC396E]: 'restore' is unavailable: WASI has no terminal modes
