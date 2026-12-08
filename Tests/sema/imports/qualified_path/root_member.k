// A full path whose module has no member by that name: std is still reached
// with no import, and the miss is the member, not `std`.

fn main() -> i32 {
    std::no_such_name("x")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: root_member.k:5:10: error [R025E]: no member named 'no_such_name' in module 'std'
// CHECK-NOT: R020E
