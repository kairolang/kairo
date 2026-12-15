// The header `--emit-headers` writes for functions taking and returning
// lane vectors and masks: a vector is spelled as the GNU vector type
// itself, a mask as the record holding its integer vector, and nothing
// else of the lanes reaches the includer when no body in the header uses
// them. C++ calls the functions with its own vector typedefs, built and
// linked by kcc.

pub fn addv(a: __builtin_f32x4, b: __builtin_f32x4) -> __builtin_f32x4 {
    return a + b
}

pub fn gtv(a: __builtin_f32x4, b: __builtin_f32x4) -> __builtin_m32x4 {
    return a > b
}

pub fn count(m: __builtin_m32x4) -> u64 {
    return __builtin_simd_bitmask(m)
}

pub fn widen(p: *__builtin_i64x2) -> __builtin_i64x2 {
    return *p + *p
}

// CHECK: float __attribute__((vector_size(16))) addv(float __attribute__((vector_size(16))) a,{{ ?}}float __attribute__((vector_size(16))) b)
// CHECK: ::__kairo_lm<signed int, 16> gtv(float __attribute__((vector_size(16))) a,{{ ?}}float __attribute__((vector_size(16))) b)
// CHECK: count(::__kairo_lm<signed int, 16> m)
// CHECK: __attribute__((vector_size(16))) widen({{.*}}__attribute__((vector_size(16)))* p)

// --- lit wiring ---
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --implicit-check-not=__kairo_lv --implicit-check-not=__KAIRO_LANES --implicit-check-not=__kairo_lsplat < %t.d/h/header_lane_signatures.hh
// RUN: printf '#include "h/header_lane_signatures.hh"\ntypedef float f4 __attribute__((vector_size(16)));\ntypedef __INT64_TYPE__ i2 __attribute__((vector_size(16)));\nnamespace n = header_lane_signatures;\nint main() { f4 a = {1, 2, 3, 4}, b = {4, 3, 2, 1}; f4 s = n::addv(a, b); i2 w = {3, 4}; i2 r = n::widen(&w); return s[0] == 5 && s[3] == 5 && n::count(n::gtv(a, b)) == 12 && r[1] == 8 ? 0 : 1; }\n' > %t.d/use.cc
// RUN: %kcc -std=c++23 -I %t.d -I %t.d/h %t.d/use.cc %s -o %t.exe
// RUN: %t.exe
