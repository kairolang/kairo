// An instance of a `: type` body whose type has no `op []` is refused by the
// backend where the body is instantiated, at the subscript: the deferral
// moves the check to each instance, it does not drop it.

struct Plain { var v: i32 }

fn <T: type> pick(a: T) -> i32 {
    return a[0]
}

fn main() -> i32 {
    var p = Plain { v: 1 }
    return pick(p)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: { %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d --error-format=basic 2>&1 || true; } | %FileCheck %s
// CHECK: duck_param_subscript_reject.k:8:{{[0-9]+}}: error [CL001E]: type '{{.*}}Plain' does not provide a subscript operator
