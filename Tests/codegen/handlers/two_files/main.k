// A program has one handler of each kind. Two in one file are SC390E; two in
// two files each define the kind's one C symbol, and the link refuses the
// second definition by that name.

import self::other

@handler(oom)
fn on_oom(size: usize, align: usize) -> bool {
    return false
}

fn main() -> i32 {
    return other::seven()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s
// RUN: test ! -e %t.exe
// CHECK: error [L002E]: duplicate symbol: kairo_oom_handler
