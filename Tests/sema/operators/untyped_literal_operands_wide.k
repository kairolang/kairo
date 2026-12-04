// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// Two untyped integer literals give each other no type: each takes its own
// default (i32, else the smallest signed type that holds it) and the pair
// unifies as typed operands do. `1 + 3000000000` is an i32 and an i64, so an
// i64 sum, whichever side the wide literal is on; comparisons the same.
// Each `: bool` line names the operand type in its error.
//
// An expected type still reaches both literals: at i32 the wide one is
// SC075E, at i64 the sum is fine.

fn main() -> i32 {
    var a        = 1 + 3000000000
    var a1: bool = a
    var b        = 3000000000 + 1
    var b1: bool = b
    var c        = 2 * -3000000000
    var c1: bool = c
    var d        = -1 - 3000000000
    var d1: bool = d
    var e        = 1 < 3000000000
    var f        = 1 == 3000000000
    var g        = 7 & 0xF_0000_0000
    var g1: bool = g
    var h:  i64  = 1 + 3000000000
    var i:  i32  = 1 + 3000000000
    var j        = 1 + 2
    var j1: bool = j
    return 0
}

// CHECK: :13:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :15:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :17:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :19:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :23:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :25:24: error [SC075E]: literal '3000000000' does not fit in 'i32'
// CHECK: :27:20: error [SC028E]: cannot convert 'i32' to 'bool'
