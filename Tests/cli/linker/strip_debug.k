// --strip-debug is a linker-only switch: it reaches the ld line as
// --strip-debug and never turns into --strip-all.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-ld-args --strip-debug | %FileCheck %s -DLD=%if host-darwin %{ld64.lld%} %else %{ld.lld%} -DSTRIP=%if host-darwin %{-S%} %else %{--strip-debug%}
// CHECK: [[LD]]
// CHECK-SAME: {{ }}[[STRIP]]{{ }}
// CHECK-NOT: --strip-all
