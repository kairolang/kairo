// A pack slip inside generic arguments the parser reads speculatively is
// held until the speculation commits, then reported and counted as an exact
// repair: Sema checks the file in the same run.
// RUN: { not %kairo %s --type-check-only 2>&1; } | %FileCheck %s

struct <...T> Box {}

fn <...T> make(...xs: T) {
    var b = Box<...T>()
}

fn main() -> i32 {
    var s: i32 = "text"
    make(1, 2)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// CHECK: repaired_slip_tentative_then_sema.k:9:17: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_tentative_then_sema.k":{9:17-9:20}:""
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_tentative_then_sema.k":{9:21-9:21}:"..."
// CHECK-NEXT: repaired_slip_tentative_then_sema.k:13:18: error [SC028E]: cannot convert 'string' to 'i32'
// CHECK-NOT: {{error|warning}}
