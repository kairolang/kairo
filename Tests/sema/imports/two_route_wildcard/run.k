// One entity a file reaches by two wildcard routes, directly and through
// another file's `pub import`, is that entity: a constant stays a value,
// a function stays one function.

import std::io
import tr_b::*
import tr_a::*

fn main() -> i32 {
    var k        = TR_K
    var c        = TR_C
    var a: TrAlias = 13
    var col      = TrCol::Green
    var g        = if (col == TrCol::Green) => (1) else => 0
    io::println(f"{TR_K} {k} {tr_v} {c} {tr_ef()} {tr_f()} {a} {g}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: %t.exe | %FileCheck %s
// DIAG-NOT: error [
// CHECK: 2 2 3 5 7 11 13 1
