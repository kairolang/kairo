// `S<i64>::V::value_type` with `type V = cxx::std::vector<T>` is i64, never
// the template's own parameter: a pointer to one does not convert to
// `*i32`, and the message names `*i64`, as for the instance written out.
ffi "c++" import "vector"

struct <T> S {
    type V = cxx::std::vector<T>
}

struct <T> Outer {
    type In = S<T>
}

type VT = S<i64>::V::value_type

fn main() -> i32 {
    var a: S<i64>::V::value_type = 3
    var b: Outer<i64>::In::V::value_type = 4
    var c: VT = 5
    var w: cxx::std::vector<i64>::value_type = 6
    var qa: *i32 = &a
    var qb: *i32 = &b
    var qc: *i32 = &c
    var qw: *i32 = &w
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: pattern_alias_cxx_instance_member_errors.k:21:20: error [SC028E]: cannot convert '*i64' to '*i32'
// CHECK-NEXT: pattern_alias_cxx_instance_member_errors.k:22:20: error [SC028E]: cannot convert '*i64' to '*i32'
// CHECK-NEXT: pattern_alias_cxx_instance_member_errors.k:23:20: error [SC028E]: cannot convert '*i64' to '*i32'
// CHECK-NEXT: pattern_alias_cxx_instance_member_errors.k:24:20: error [SC028E]: cannot convert '*i64' to '*i32'
// CHECK-NOT: error
