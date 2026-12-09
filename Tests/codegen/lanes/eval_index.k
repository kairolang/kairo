// RUN: { %kairo %s -c -o %t.o 2>&1 || true; } | %FileCheck %s
//
// A variable lane index out of range while an `eval fn` is evaluated is a
// compile error at the call that started the evaluation, through the
// index check a fixed array's index takes there; an index in range
// evaluates.

type F4 = __builtin_f32x4

eval A: F4 = [1.0, 2.0, 3.0, 4.0]

eval fn pick(v: F4, i: i32) -> f32 {
    return v[i]
}

eval GOOD: f32 = pick(A, 3)
// CHECK: eval_index.k:[[@LINE+3]]:18: error [CL001E]: call to consteval function '{{.*}}pick' is not a constant expression
// CHECK: eval_index.k:13:{{[0-9]+}}: note [I900N]: in call to
// CHECK: note [I900N]: in call to 'pick({{.*}}, 5)'
eval BAD: f32 = pick(A, 5)
