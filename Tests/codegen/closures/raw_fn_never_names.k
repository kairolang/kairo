// A function's name, and a closure that captures nothing, goes to a C++
// `noexcept` function pointer from inside an `if`, a `match`, a `try`, a `??`, a
// list, a tuple, a container, a default and a constant. So does a function whose
// own parameter is a plain `unsafe fn` where the pointer's is a `noexcept` one.

ffi "c++" import "raw_fn_never_names.hh"

import std::io::println

fn tw(x: i32) -> i32 {
    return 2 * x
}

fn ng(x: i32) -> i32 {
    return 0 - x
}

ffi "c" fn exported(x: i32) -> i32 {
    return x + 1
}

fn pick(k: i32) -> quiet {
    return match k {
        case 1 => tw
        default => ng
    }
}

fn risky(k: i32) panic(i32) -> quiet {
    if k == 1 {
        panic 1
    }

    return tw
}

fn many(xs: [quiet]) -> i32 {
    var s = 0
    for x in xs {
        s = s * 10 + apply_quiet(x, 1)
    }

    return s
}

fn both(t: (quiet, i32)) -> i32 {
    return unsafe t.0(t.1)
}

fn defaulted(x: i32, f: quiet = tw) -> i32 {
    return unsafe f(x)
}

fn <T> id(x: T) -> T {
    return x
}

fn <T> go(f: unsafe fn(T) -> T, x: T) -> T {
    return unsafe f(x)
}

fn inst(f: unsafe fn(i32) -> i32) {
    println(f"installed {unsafe f(3)}")
}

eval   ONE:   quiet      = twice_x
eval   TWO:   [quiet; 2] = [twice_cl, tw]
static three: quiet      = twice_cl
static four:  quiet_pair = quiet_pair { a: tw, b: twice_x }

fn main() -> i32 {
    var c        = apply_quiet(tw, 1) == 2
    var f: quiet = if (c) => tw else => ng
    println(
        f"if {apply_quiet(if (c) => tw else => ng, 3)} {apply_quiet(f, 3)} {apply_quiet(if (c) => make_quiet().act else => ng, 3)}",
    )

    println(f"match {apply_quiet(pick(1), 3)} {apply_quiet(pick(2), 3)}")
    println(f"try {apply_quiet(try risky(1) catch => ng, 3)}")

    var none: quiet? = null
    var some: quiet? = make_quiet().act
    println(
        f"coalesce {apply_quiet(none ?? ng, 3)} {apply_quiet(some ?? ng, 3)}",
    )

    var xs = [make_quiet().act, tw]
    println(f"list {many([tw, ng])} {apply_quiet(xs[1], 3)} {both((tw, 4))}")

    var v: [quiet] = []
    v.push(tw)
    v.push(twice_cl)
    v.push(exported)
    v.push(make_quiet().tab[1])
    var m: {i32: quiet} = {}
    m[1] = tw
    println(
        f"held {unsafe v[0](1)} {unsafe v[1](1)} {unsafe v[2](1)} {unsafe v[3](1)} {unsafe m[1](2)}",
    )

    println(
        f"generic {go(make_quiet().act, 3)} {go(twice_x, 4)} {apply_quiet(id(twice_x), 3)}",
    )

    println(
        f"constant {unsafe ONE(1)} {unsafe TWO[0](1)} {unsafe TWO[1](2)} {unsafe three(1)} {apply_quiet_pair(four)}",
    )

    println(f"default {defaulted(2)} {defaulted(2, ng)} {maybe_quiet(&null)}")
    println(f"closure {apply_quiet(fn (x: i32) -> i32 { return x + 4 }, 3)}")
    install_with(inst)
    install_with(
        fn (g: unsafe fn(i32) -> i32) {
            println(f"closure {unsafe g(4)}")
        },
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
// CHECK-NEXT: try -3
// CHECK-NEXT: coalesce -3 6
// CHECK-NEXT: list 19 6 8
// CHECK-NEXT: held 2 2 2 2 4
// CHECK-NEXT: generic 6 8 6
// CHECK-NEXT: constant 2 2 4 2 6
// CHECK-NEXT: default 4 -2 -1
// CHECK-NEXT: closure 7
// CHECK-NEXT: installed 6
// CHECK-NEXT: closure 8
