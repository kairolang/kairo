// A function that builds a value keeps the mark its body earns when every
// field it leaves out has a constant initializer, and gets none when one of
// those initializers has an effect. One that reads memory keeps the function
// from being const.

var ticks = 0
var level = 3
fn next() -> i32 {
    ticks += 1
    return ticks
}

struct Plain {
    var a: i32 = 4
    var b: i32
}

struct Outer {
    var p: Plain
    var c: i32   = 2
}

struct Ticks { var t: i32 = next() }
struct Reads { var r: i32 = level }

fn plain(x: i32) -> i32 {
    var p = Plain { b: x }
    return p.a + p.b
}

fn outer(x: i32) -> i32 {
    var o = Outer {}
    return o.p.a + o.c + x
}

fn outer_call(x: i32) -> i32 {
    var o = Outer()
    return o.p.a + o.c + x
}

fn ticks_of(x: i32) -> i32 {
    var t = Ticks {}
    return x
}

fn ticks_call(x: i32) -> i32 {
    return ticks_of(x)
}

fn reads_of(x: i32) -> i32 {
    var r = Reads {}
    return r.r + x
}

// No such construction ends.
struct Again {
    var w: i32
    var x: i32 = Again { w: 1 }.x
}

@no_inline
fn again(x: i32) -> i32 {
    return Again { w: x }.x
}

fn main() -> i32 {
    if plain(1) + outer(1) + outer_call(1) + ticks_call(1) + reads_of(1) != 24 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: __attribute{{(__)?}}((const)) signed int plain(
// CHECK-DAG: __attribute{{(__)?}}((const)) signed int outer(
// CHECK-DAG: __attribute{{(__)?}}((const)) signed int outer_call(
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=NEG
// NEG-NOT: (({{const|pure}})) signed int {{ticks_of|ticks_call|again}}(
// NEG-NOT: ((const)) signed int reads_of(
