// A fixed array is Eq only when its element is: an array of a record that
// declares no `op ==` is not Eq at any depth, and the error names the
// element that lacks it.

class Q {
    pub var x: i32 = 0
}

fn <T impl Eq> same(const a: T, const b: T) -> bool {
    return a == b
}

fn flat(const a: [Q; 2], const b: [Q; 2]) -> bool {
    return a == b
}

fn nested(const a: [[Q; 2]; 2], const b: [[Q; 2]; 2]) -> bool {
    return a == b
}

fn generic(const a: [[Q; 2]; 2]) -> bool {
    return same(a, a)
}

fn contains(const v: [[Q; 2]], const x: [Q; 2]) -> bool {
    return x in v
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
// CHECK: fixed_array_eq_conformance_reject.k:14:12: error [SC162E]: 'Q' does not conform to 'Eq': no member 'op ==' with the requirement's signature
// CHECK: fixed_array_eq_conformance_reject.k:18:12: error [SC162E]: '[Q; 2]' does not conform to 'Eq': no member 'op ==' with the requirement's signature
// CHECK: note [I900N]: an array has 'op ==' only where its element does: 'Q' does not conform to 'Eq'
// CHECK: fixed_array_eq_conformance_reject.k:22:12: error [SC162E]: '{{\[\[}}Q; 2]; 2]' does not conform to 'Eq': no member 'op ==' with the requirement's signature
// CHECK: note [I900N]: an array has 'op ==' only where its element does: '[Q; 2]' does not conform to 'Eq'
// CHECK: fixed_array_eq_conformance_reject.k:26:12: error [SC162E]: '[Q; 2]' does not conform to 'Eq': no member 'op ==' with the requirement's signature
// CHECK: note [I900N]: an array has 'op ==' only where its element does: 'Q' does not conform to 'Eq'
