// The same where something is known of a nullable: the value written first is typed
// for the field of the declaration its head picks.

import std::io::println

fn <T> same(t: T) -> T {
    return t
}

struct <T> Ahead { var k: i32; var v: T }
struct <T> Ahead<*T> { var k: i64; var v: *T }

fn main() -> i32 {
    var n        = 5
    var y: i32   = 3
    var p: *i32? = &y
    var w = Ahead { k: same(3) + (if n > 3 => 2147483647 else => 1), v: &y }
    println(f"{w.k} {if p? => 1 else => 0}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// XFAIL: *
// Waits on a value typed again once its head is known, with what was known of each
// nullable where the value is written.
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT: 2147483650 1
