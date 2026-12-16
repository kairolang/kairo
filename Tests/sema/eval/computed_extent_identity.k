eval fn twice(x: usize) -> usize { return x * 2 }

fn take4(const a: [i32; 4]) -> i32 { return a[3] }

fn main() -> i32 {
    var c: [i32; twice(2)] = [1, 2, 3, 4]
    var d: [i32; twice(2)] = [5, 6, 7, 8]
    var p: *[i32; twice(2)] = &c
    p = &d                                   // the same expression: one type
    return take4(c)                          // twice(2) is 4: [i32; 4]
}

// A computed extent is its value where the compiler computes it:
// `[i32; twice(2)]` is `[i32; 4]` everywhere.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}
