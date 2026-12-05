// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefixes=CHECK,X64 --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: { %kairo %s --type-check-only --target=aarch64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefixes=CHECK,A64 --implicit-check-not="error [" --implicit-check-not="warning ["
// Untyped number literals that meet with nothing expected (two operands, the
// arms of an `if`) all take the wider of their defaults, in either order. A
// float past f64 defaults to f80 where the target has it, else f128. An int
// with a float takes the float's default: it fits there (rounded, as
// 9007199254740993 is at f64). Each `: bool` line names the type in its error.
// An expected type still wins: at f64, 1e400 is SC075E.

fn main() -> i32 {
    var c        = true
    var d        = false
    var a        = 1.0 + 1e400
    var a1: bool = a
    var b        = 1e400 + 1.0
    var b1: bool = b
    var e        = 1 + 0x1_0000_0000_0000_0000
    var e1: bool = e
    var f        = 0x1_0000_0000_0000_0000 + 1
    var f1: bool = f
    var g        = 1.0 + 3000000000
    var g1: bool = g
    var h        = 3000000000 + 1.0
    var h1: bool = h
    var i        = 1.0 - 9007199254740993
    var i1: bool = i
    var j        = 0x1_0000_0000_0000_0000 * 1e400
    var j1: bool = j
    var k        = 1.0 < 1e400
    var l        = if c => 1.0 else => 1e400
    var l1: bool = l
    var m        = if c => 1e400 else => 1.0
    var m1: bool = m
    var o        = if c => 1 else => 3000000000
    var o1: bool = o
    var p        = if c => 3000000000 else => 1
    var p1: bool = p
    var q        = if c => 1 else if d => 0x1_0000_0000_0000_0000 else => 2
    var q1: bool = q
    var r        = if c => 3000000000 else => 1.0
    var r1: bool = r
    var s:  f64  = 1.0 + 1e400
    return 0
}

// X64: :14:20: error [SC028E]: cannot convert 'f80' to 'bool'
// A64: :14:20: error [SC028E]: cannot convert 'f128' to 'bool'
// X64: :16:20: error [SC028E]: cannot convert 'f80' to 'bool'
// A64: :16:20: error [SC028E]: cannot convert 'f128' to 'bool'
// CHECK: :18:20: error [SC028E]: cannot convert 'i128' to 'bool'
// CHECK: :20:20: error [SC028E]: cannot convert 'i128' to 'bool'
// CHECK: :22:20: error [SC028E]: cannot convert 'f64' to 'bool'
// CHECK: :24:20: error [SC028E]: cannot convert 'f64' to 'bool'
// CHECK: :26:20: error [SC028E]: cannot convert 'f64' to 'bool'
// X64: :28:20: error [SC028E]: cannot convert 'f80' to 'bool'
// A64: :28:20: error [SC028E]: cannot convert 'f128' to 'bool'
// X64: :31:20: error [SC028E]: cannot convert 'f80' to 'bool'
// A64: :31:20: error [SC028E]: cannot convert 'f128' to 'bool'
// X64: :33:20: error [SC028E]: cannot convert 'f80' to 'bool'
// A64: :33:20: error [SC028E]: cannot convert 'f128' to 'bool'
// CHECK: :35:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :37:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :39:20: error [SC028E]: cannot convert 'i128' to 'bool'
// CHECK: :41:20: error [SC028E]: cannot convert 'f64' to 'bool'
// CHECK: :42:26: error [SC075E]: literal '1e400' does not fit in 'f64': it rounds to infinity
