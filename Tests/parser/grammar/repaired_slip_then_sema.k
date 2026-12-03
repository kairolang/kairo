// A pack declared the other way round is an exact repair: the parser builds
// what the fix-it spells, so Sema checks the file in the same run and a type
// error elsewhere is reported with the slip. The action still fails.
// RUN: { not %kairo %s --type-check-only 2>&1; } | %FileCheck %s

fn <T...> count(...xs: T) -> usize {
    return 0
}

fn main() -> i32 {
    var s: i32 = "text"
    return count(1, 2) as i32
}

// --- lit wiring -----------------------------------------------------------
// CHECK: repaired_slip_then_sema.k:6:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_then_sema.k":{6:5-6:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}repaired_slip_then_sema.k":{6:6-6:9}:""
// CHECK-NEXT: repaired_slip_then_sema.k:11:18: error [SC028E]: cannot convert 'string' to 'i32'
// CHECK-NOT: {{error|warning}}
