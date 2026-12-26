// Under a head without its arguments an integer operation given to a floating-point
// field is worked out in integers and converted, alone or in a list.

import std::io::println

fn <T> same(t: T) -> T {
    return t
}

struct <T> Half { var v: T; var k: f64 }
struct <T> Row { var v: T; var k: [f64; 2] }
struct <T> Ahead { var k: i32; var v: T }
struct <T> Ahead<*T> { var k: f64; var v: *T }

fn main() -> i32 {
    var n         = 5
    var y:    i32 = 3
    var shift     = Half { v: 1, k: 1 << n }
    var mask      = Half { v: 1, k: 7 & n }
    var rest      = Half { v: 1, k: 7 % same(4) }
    var call      = Half { v: 1, k: same(1 << n) }
    var row       = Row { v: 1, k: [1 << n, 2] }
    var ahead     = Ahead { k: 1 << n, v: &y }
    println(f"{shift.k as i32} {mask.k as i32} {rest.k as i32} {call.k as i32}")
    println(f"{row.k[0] as i32} {row.k[1] as i32} {ahead.k as i32}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      32 5 3 32
// OUT-NEXT: 32 2 32
