// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefixes=CHECK,X64 --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: { %kairo %s --type-check-only --target=aarch64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefixes=CHECK,A64 --implicit-check-not="error [" --implicit-check-not="warning ["
// `match` arms that are all untyped number literals join as two literal
// operands and literal `if` arms do: the wider of the defaults, either order,
// a float's default when an int meets a float. An arm that is no literal
// keeps the first-arm rule: the literal arms take its type. Each `: bool`
// line names the type in its error.

fn thrower() panic -> i32 {
    return 1
}

fn main() -> i32 {
    var i = 2
    var a = match i {
        case 1 => 1.0
        default => 1e400
    }

    var a1: bool = a
    var b = match i {
        case 1 => 1e400
        default => 1.0
    }

    var b1: bool = b
    var c = match i {
        case 1 => 1
        case 2 => 3000000000
        default => 2
    }

    var c1: bool = c
    var d = match i {
        case 1 => 3000000000
        default => 2.5
    }

    var d1: bool = d
    var e = match i {
        case 1 => i
        default => 2
    }

    var e1: bool = e
    var f = match i {
        case 1 => i
        default => 3000000000
    }

    var g = try thrower() catch => 3000000000
    return 0
}

// X64: :20:20: error [SC028E]: cannot convert 'f80' to 'bool'
// A64: :20:20: error [SC028E]: cannot convert 'f128' to 'bool'
// X64: :26:20: error [SC028E]: cannot convert 'f80' to 'bool'
// A64: :26:20: error [SC028E]: cannot convert 'f128' to 'bool'
// CHECK: :33:20: error [SC028E]: cannot convert 'i64' to 'bool'
// CHECK: :39:20: error [SC028E]: cannot convert 'f64' to 'bool'
// CHECK: :45:20: error [SC028E]: cannot convert 'i32' to 'bool'
// CHECK: :48:20: error [SC075E]: literal '3000000000' does not fit in 'i32'
// CHECK: :51:36: error [SC075E]: literal '3000000000' does not fit in 'i32'
