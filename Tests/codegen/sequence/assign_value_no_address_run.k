// An assignment to a lane of a vector or to an imported bit-field, read as a
// value: no address reaches either, and the value is what the place holds
// after the store. The value assigned runs code, so the parts are ordered.

ffi "c++" import "compound_bits.h"

import std::io::println

type F4 = __builtin_f32x4
type I4 = __builtin_i32x4
type M4 = __builtin_m32x4

var gi:    I4   = [1, 2, 3, 4]
var bits:  Bits
var calls: i32  = 0

fn val(x: i32) -> i32 {
    calls += 1
    return x
}

fn fval(x: f32) -> f32 {
    calls += 1
    return x
}

fn truth(x: bool) -> bool {
    calls += 1
    return x
}

fn at() -> usize {
    calls += 1
    return 1
}

fn returned() -> i32 {
    return gi[1] |= val(8)
}

fn lanes() {
    var f: F4 = [1.0, 2.0, 3.0, 4.0]
    var v: I4 = [1, 2, 3, 4]
    var m: M4 = [true, true, false, false]
    var q     = (f[1] += fval(3.0))
    var r     = (v[1] |= val(1))
    var s     = (m[0] &= truth(true))
    var t     = (m[1] = truth(false))
    println(f"local {q} {f[1]} {r} {v[1]} {s} {t} {m[1]}")

    v = [10, 20, 30, 40]
    var d = (v[1] /= 3)
    var e = (v[2] %= val(7))
    println(f"divided {d} {v[1]} {e} {v[2]}")

    var g = (gi[1] = val(5))
    var h = (gi[at()] ^= val(1))
    println(f"global {g} {h} {gi[1]} {returned()}")
    println(f"argument {f[0] -= fval(0.5)} {gi[0] <<= val(3)}")
}

fn elements() {
    var xs: [I4] = [[1, 2, 3, 4]]
    var a        = (xs[0][1] = val(7))
    var b        = (xs[0][1] |= val(8))
    var c        = (xs[0][1] += val(1))
    println(f"element {a} {b} {c} {xs[0][1]}")
}

fn updates() {
    var v: I4 = [0, 0, 0, 0]
    for var i: i32 = 1; i < 5; v[0] |= val(i) {
        i += 1
    }

    println(f"update {v[0]}")
}

// The field keeps 12 bits: the value is the stored one.
fn fields() {
    bits.a = 2
    var q           = (bits.a |= val(1))
    var r           = (bits.a = val(5000))
    var local: Bits
    local.a = 2
    local.b = 1
    var s = (local.a ^= val(3))
    println(f"field {q} {r} {bits.a} {s} {local.a}")
}

fn main() -> i32 {
    lanes()
    elements()
    updates()
    fields()
    println(f"calls {calls}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.O0.exe
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
// CHECK: local 5 5 3 3 true false false
// CHECK-NEXT: divided 6 6 2 2
// CHECK-NEXT: global 5 4 4 12
// CHECK-NEXT: argument 0.5 8
// CHECK-NEXT: element 7 15 16 16
// CHECK-NEXT: update 7
// CHECK-NEXT: field 3 904 904 1 1
// CHECK-NEXT: calls 21
