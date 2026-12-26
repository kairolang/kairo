// What a later value proves of a nullable does not hold in an earlier one, under a
// head without its arguments too.

import std::io::println

fn <T> same(t: T) -> T {
    return t
}

struct At { var x: i32 }
struct <T> Ahead { var k: i32; var v: T }
struct <T> Ahead<*T> { var k: i64; var v: *T }

fn read(p: *At?, n: i32) -> i64 {
    var w = Ahead { k: same(3) + (if p->x > n => 2147483647 else => 1), v: unwrap!(p) }
    return w.k
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: inferred_head_nullable_order_reject.k:15:38: error [
