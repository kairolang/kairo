// A pack expanded with '...' before it in a call is an exact repair: Sema
// checks the file in the same run, so the type error is reported with it.
// RUN: { not %kairo %s --type-check-only 2>&1; } | %FileCheck %s

fn <...T> sink(...xs: T) -> usize {
    return 0
}

fn <...T> forward(...xs: T) -> usize {
    return sink(...xs)
}

fn main() -> i32 {
    var s: i32 = "text"
    return forward(1, 2) as i32
}

// --- lit wiring -----------------------------------------------------------
// CHECK: repaired_slip_call_then_sema.k:10:17: error [S107E]: a pack is expanded with '...' after it: 'xs...'
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_call_then_sema.k":{10:17-10:20}:""
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_call_then_sema.k":{10:22-10:22}:"..."
// CHECK-NEXT: repaired_slip_call_then_sema.k:14:18: error [SC028E]: cannot convert 'string' to 'i32'
// CHECK-NOT: {{error|warning}}
