// With more candidates than SC063E lists, the ones that take the call's number
// of arguments are listed first, not left among the ones it counts.

fn pick(a: i8) {}
fn pick(a: i16) {}
fn pick(a: i32) {}
fn pick(a: i64) {}
fn pick(a: u8) {}
fn pick(a: u16) {}
fn pick(a: u32) {}
fn pick(name: string, count: i32) {}

fn main() -> i32 {
    pick(true, 2)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: no_overload_takes_count_first.k:14:5: error [SC063E]: no matching overload for call to 'pick'
// CHECK-NEXT: no_overload_takes_count_first.k:11:1: note [I900N]: candidate not viable: cannot convert argument of type
// CHECK-NEXT: no_overload_takes_count_first.k:4:1: note [I900N]: candidate not viable: expects 1 argument(s), 2 given
// CHECK: and 2 more candidate(s)
