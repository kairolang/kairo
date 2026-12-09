// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
//
// The errors that remain for lane vectors in eval: a constant
// lane index out of range is SC291E (a variable one is
// codegen/lanes/eval_index.k); a run-time operand in
// an eval lane expression and an f-string in an eval context keep their
// existing errors; a lane vector or mask as a generic value parameter's
// type is SC116E, as a float is.

type F4 = __builtin_f32x4

eval A: F4 = [1.0, 2.0, 3.0, 4.0]

// CHECK: eval_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC291E]: {{.*}}lanes
eval OUT: f32 = A[4]

fn runtime(x: F4) -> f32 {
    // CHECK: eval_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC189E]: an eval context reads only compile-time values; 'x' is a run-time parameter
    var r = eval (x + A)
    return r[0]
}

eval fn text(v: F4) -> i32 {
    // CHECK: eval_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC116E]: an f-string in an eval context is not yet supported
    var s = f"{v}"
    return 0
}

// CHECK: eval_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC116E]: a generic value parameter of type '__builtin_f32x4' is not yet supported; only an integer type or an eval class is
fn <eval V: __builtin_f32x4> by_vector() -> i32 {
    return 0
}

// CHECK: eval_errors.k:[[@LINE+1]]:{{[0-9]+}}: error [SC116E]: a generic value parameter of type '__builtin_m32x4' is not yet supported; only an integer type or an eval class is
fn <eval M: __builtin_m32x4> by_mask() -> i32 {
    return 0
}
