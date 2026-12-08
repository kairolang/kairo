// `for *p in s` over a set is rejected: the set's `op in (const self)` yields
// pointers to const, so an element cannot be rewritten in place (that would
// leave it in the wrong hash slot). `for const *p` and `for x` read it.

fn bad(s: {u32}) {
    for *p in s { *p = *p + 10u32 }
    for *q in s.items() { *q = 0u32 }
}

fn good(s: {u32}) -> u32 {
    var sum: u32 = 0
    for const *p in s { sum += *p }
    for x in s { sum += x }
    return sum
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: for_ptr_over_set_rejected.k:6:9: error [SC298E]: 'for *p' does not bind what 'op in (const self)' yields
// CHECK: for_ptr_over_set_rejected.k:6:19: error [SC071E]: cannot assign to '*p': 'p' points to const
// CHECK: for_ptr_over_set_rejected.k:7:{{[0-9]+}}: error [SC071E]: cannot assign to '*q': 'q' points to const
