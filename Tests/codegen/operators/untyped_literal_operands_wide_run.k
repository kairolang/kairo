// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// Two untyped integer literals where one does not fit i32 compute at i64:
// the narrow one is widened, never the wide one cut to i32 (a product past
// i32 would wrap there), on either side and under a leading minus.

import std::io::println

fn main() -> i32 {
    var a = 1 + 3000000000
    var b = 3000000000 - 1
    var c = 2 * 3000000000
    var d = 1 - -3000000000
    var e = 1 < 3000000000
    var f = 4294967296 / 2
    println(f"{a} {b} {c} {d} {e} {f}")
    return 0
}

// CHECK: 3000000001 2999999999 6000000000 3000000001 true 2147483648
