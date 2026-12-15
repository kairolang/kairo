// -funwind applies to the user's files only: a closure in Lib/builtin or
// Lib/std stays `noexcept` whatever the user passes, as the library's
// functions do. The std root here is a scratch one; probe.k is compiled once
// as std and once, as a control, as the user's own file.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.d && mkdir -p %t.d/std %t.d/user
// RUN: touch %t.d/std/module.k
// RUN: printf 'pub fn withclosure(a: i32) -> i32 {\n    var f = fn (x: i32) -> i32 { return x + a }\n    return f(1)\n}\n' > %t.d/std/probe.k
// RUN: cp %t.d/std/probe.k %t.d/user/probe.k
//
// RUN: { %kairo --std-dir=%t.d/std -funwind --print-ir %t.d/std/probe.k 2>&1 || true; } | %FileCheck %s --check-prefix=STD-UNWIND
// STD-UNWIND: auto __kairo_cl_f =[a](signed int x) noexcept->signed int {
// RUN: { %kairo --std-dir=%t.d/std -funwind --print-ir %t.d/user/probe.k 2>&1 || true; } | %FileCheck %s --check-prefix=USER-UNWIND
// USER-UNWIND: auto __kairo_cl_f =[a](signed int x)->signed int {
