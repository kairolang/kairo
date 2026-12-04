// A use of a generic inside another generic's body (F<U, 2> in h) is no
// instance of the program: its list literal is not counted there. The
// concrete instance F<i32, 2> is, and its literal is reported once, at
// the use that made it.

class <T, eval N: usize> F {
    pub var f: [i32; N] = [1, 2, 3]
}

fn <U> h() -> i32 {
    var x = F<U, 2>()
    return 0
}

fn main() -> i32 {
    var f = F<i32, 2>()
    return f.f[0]
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^}}1{{$}}

// CHECK: array_literal_value_extent_dependent_errors.k:16:{{[0-9]+}}: error [SC079E]: array literal has 3 element(s), but '[i32; 2]' needs 2
// CHECK-NEXT: array_literal_value_extent_dependent_errors.k:7:27: note [I900N]: this literal is '{{.*}}', which is '[i32; 2]' in 'F<i32, 2>'
