// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=asm -O0 --target=armv7-linux-musleabihf --cache-dir %t.d/o0
// RUN: %FileCheck %s --implicit-check-not='v{{(add|sub|mul|div|mla|mls|fma|fms|padd|cgt|cge|ceq)}}.f32 {{[qd]}}' < %t.d/o0/scalar_unit_arm.s
// RUN: %kairo %s --emit=asm -O2 --target=armv7-linux-musleabihf --cache-dir %t.d/o2
// RUN: %FileCheck %s --implicit-check-not='v{{(add|sub|mul|div|mla|mls|fma|fms|padd|cgt|cge|ceq)}}.f32 {{[qd]}}' < %t.d/o2/scalar_unit_arm.s
//
// 32-bit ARM's Advanced SIMD unit flushes subnormals, so with `neon` (the
// armv7 default) a float lane `+ - * /`, comparison or reduction runs per
// lane on the scalar unit: no `f32` vector arithmetic or comparison on a
// `q` or `d` register, at -O0 and optimised alike (the optimiser must not
// fold the lanes back into the vector instruction). Integer lanes keep the
// vector unit.

// CHECK-LABEL: {{^}}_ZN15scalar_unit_arm4add4
// CHECK: vadd.f32 s
pub fn add4(a: __builtin_f32x4, b: __builtin_f32x4) -> __builtin_f32x4 {
    return a + b
}

// CHECK-LABEL: {{^}}_ZN15scalar_unit_arm5arith
// CHECK: vmul.f32 s
pub fn arith(a: *__builtin_f32x4, b: __builtin_f32x4) {
    *a -= b
    *a *= b
    *a = (*a + b) * b - b
}

// CHECK-LABEL: {{^}}_ZN15scalar_unit_arm4wide
// CHECK: vadd.f32 s
pub fn wide(a: *__builtin_f32x8, b: *__builtin_f32x16) {
    *a = *a + *a
    *b = *b * *b
}

// CHECK-LABEL: {{^}}_ZN15scalar_unit_arm7compare
// CHECK: vcmp{{e?}}.f32 s
pub fn compare(a: __builtin_f32x4, b: __builtin_f32x4) -> __builtin_i32x4 {
    var m = (a < b) | (a >= b) | (a == b)
    return m as __builtin_i32x4
}

// CHECK-LABEL: {{^}}_ZN15scalar_unit_arm3sum
// CHECK: vadd.f32 s
pub fn sum(a: __builtin_f32x4) -> f32 {
    return __builtin_simd_reduce_add(a) + __builtin_simd_reduce_mul(a)
}

// CHECK-LABEL: {{^}}_ZN15scalar_unit_arm4ints
// CHECK: vadd.i32 q
pub fn ints(a: __builtin_i32x4, b: __builtin_i32x4) -> __builtin_i32x4 {
    return a + b
}
