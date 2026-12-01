// A length field called as a method (`v.len()`) on a vector, whose length
// is its `size()`, is one error that names `size()`, with the fix-it: not
// the private field's access error beside a "not callable" one.

fn count(v: [i32]) -> usize {
    return v.len()
}

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    var ok = v.size()
    return (count(v) + ok) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC242E --implicit-check-not=error
// CHECK:      vector_len_field_call.k:6:14: error [SC062E]: 'len' is a field of '{{[^']+}}', not a method; its length is 'size()'
// CHECK-NEXT: fix-it:"{{.*}}vector_len_field_call.k":{6:14-6:{{1[67]}}}:"size"
