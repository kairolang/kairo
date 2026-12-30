// A value whose field has another type in each declaration of the record, written
// before the one its head is inferred from, is typed for the field of the
// declaration picked.

import std::io::println

fn <T> same(t: T) -> T {
    return t
}

struct <T> Ahead { var k: i32; var v: T }
struct <T> Ahead<*T> { var k: i64; var v: *T }

fn <T> generic(p: *T, n: i32) -> i64 {
    var w = Ahead { k: same(3) + (if n > 3 => 2147483647 else => 1), v: p }
    return w.k
}

fn main() -> i32 {
    var n      = 5
    var y: i32 = 3
    var w = Ahead { k: same(3) + (if n > 3 => 2147483647 else => 1), v: &y }
    var small = Ahead { k: same(3) + 1, v: 1 as u8 }
    println(f"{w.k} {generic(&y, 5)} {generic(&y, 1)}")
    println(f"{small.k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      2147483650 2147483650 4
// OUT-NEXT: 4
