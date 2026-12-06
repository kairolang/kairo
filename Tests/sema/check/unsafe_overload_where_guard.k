// A `where` group and an unsafe overload with the same parameter types: the
// unsafe overload never joins the group. A bare call dispatches through the
// guards; `unsafe ua(x)` runs the unsafe one whatever x is. Which one ran is
// printed.

import std::io::println

fn ua(x: i32) -> i32 where x > 1 { println("guarded"); return 2 }
fn ua(x: i32) -> i32 { println("fallback"); return 3 }
fn ua(x: i32) unsafe -> i32 { println("unsafe"); return 4 }

fn main() -> i32 {
    var a = ua(5)
    var b = ua(0)
    var c = unsafe ua(5)
    var d = unsafe ua(0)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG-NOT: {{.}}
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %t.exe | %FileCheck %s
// CHECK: guarded
// CHECK-NEXT: fallback
// CHECK-NEXT: unsafe
// CHECK-NEXT: unsafe
