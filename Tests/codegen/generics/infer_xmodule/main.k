// An imported generic function, class, bounded function and pack, each called with no
// generic argument written: the arguments are deduced across the module boundary, and the
// importer's own type satisfies the imported interface.

import Lb::Lib

struct S { var x: i32 }
extend S impl Lib::Named { fn name(const self) -> i32 = 9 }

fn main() -> i32 {
    if Lib::id(5) != 5 { return 1 }
    if Lib::sz(1i64) != 8 { return 2 }
    var b = Lib::Box(7i16)
    if b.sz() != 2 || Lib::unbox(b) != 7 { return 3 }
    if Lib::nm(S { x: 1 }) != 9 { return 4 }
    if Lib::count(1, 2.5, "a") != 3 { return 5 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
