type L = i64
class <T> Id { pub eval static fn get() -> usize { return 3 } }

fn t(const a: [i32; k()]) -> i32 { return a[2] }
fn u(const a: [i32; sz()]) -> i32 { return 1 }

eval fn k() -> usize { return Id<L>::get() }
eval fn sz() -> usize { return sizeof Later }

struct Later { pub var v: i64 }

struct Own { pub var a: [i32; own()] }
eval fn own() -> usize { return Id<Own>::get() }

fn main() -> i32 {
    var x: [i32; 3] = [1, 2, 3]
    var o = Own { a: [4, 5, 6] }
    return t(x) + t(o.a)
}

// A length that calls an eval fn runs its body, and the types that body
// names (`L` and `Own` in a call's path, `Later` measured) are read in the
// body's scope, wherever the length is. `[i32; k()]` is `[i32; 3]`; a
// record's size is the backend's, so `[i32; sz()]` keeps its form.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: {{error|warning}}
