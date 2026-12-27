// The monotonic clock never goes back and moves across a sleep; the wall clock reads a
// date after 2020.

import sys::time

fn main() -> i32 {
    const a = time::monotonic_ns()
    const b = time::monotonic_ns()
    if b < a { return 1 }
    time::sleep_ns(2000000)
    const c = time::monotonic_ns()
    if c < a + 2000000 { return 2 }
    time::sleep_until(c + 1000000)
    if time::monotonic_ns() < c + 1000000 { return 3 }
    // 2020-01-01 in nanoseconds since 1970
    if (time::wall_ns() ?? 0) < 1577836800000000000 { return 4 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe
