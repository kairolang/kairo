// A function's name goes to a C callback from inside an `if`, a `match`, a `??`,
// a list, a tuple and a container, beside values of the header's own type.

ffi "c" import "c_callback_uses.h"

import std::io::println

fn tw(x: i32) -> i32 {
    return 2 * x
}

fn ng(x: i32) -> i32 {
    return 0 - x
}

fn pick(k: i32) -> cbk {
    return match k {
        case 1 => tw
        default => ng
    }
}

fn many(xs: [cbk]) -> i32 {
    var s = 0
    for x in xs {
        s = s * 10 + apply(x, 1)
    }

    return s
}

fn both(t: (cbk, i32)) -> i32 {
    return unsafe t.0(t.1)
}

fn <T> id(x: T) -> T {
    return x
}

fn <T> go(f: unsafe fn(T) -> T, x: T) -> T {
    return unsafe f(x)
}

fn main() -> i32 {
    var c      = apply(tw, 1) == 2
    var f: cbk = if (c) => tw else => ng
    println(
        f"if {apply(if (c) => tw else => ng, 3)} {apply(f, 3)} {apply(if (c) => make().act else => ng, 3)}",
    )

    println(f"match {apply(pick(1), 3)} {apply(pick(2), 3)}")

    var none: cbk? = null
    var some: cbk? = make().act
    println(f"coalesce {apply(none ?? ng, 3)} {apply(some ?? ng, 3)}")

    var xs = [make().act, tw]
    println(f"list {many([tw, ng])} {apply(xs[1], 3)} {both((tw, 4))}")

    var v: [cbk] = []
    v.push(tw)
    v.push(make().act)
    var m: {i32: cbk} = {}
    m[1] = make().act
    println(f"held {unsafe v[0](1)} {unsafe v[1](1)} {unsafe m[1](2)}")
    println(
        f"generic {go(tw, 3)} {go(make().act, 3)} {go(twice_c, 4)} {apply(id(tw), 3)} {apply(id(twice_c), 3)}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -funwind -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: if 6 6 6
// CHECK-NEXT: match 6 -3
// CHECK-NEXT: coalesce -3 6
// CHECK-NEXT: list 19 6 8
// CHECK-NEXT: held 2 2 4
// CHECK-NEXT: generic 6 6 8 6 6
