// A header whose inline body uses lanes carries the lane helpers that
// body needs, and C++ compiles and runs it through the header, built and
// linked by kcc.

pub inline fn scaled(a: __builtin_f32x4, k: f32) -> __builtin_f32x4 {
    return __builtin_simd_sqrt(a * __builtin_simd_splat<__builtin_f32x4>(k))
}

pub fn first(a: __builtin_f32x4) -> f32 {
    return a[0]
}

// CHECK: __KAIRO_LANES
// CHECK: float __attribute__((vector_size(16))) scaled(float __attribute__((vector_size(16))) a,{{ ?}}float k)

// --- lit wiring ---
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s < %t.d/h/header_lane_inline.hh
// RUN: printf '#include "h/header_lane_inline.hh"\ntypedef float f4 __attribute__((vector_size(16)));\nnamespace n = header_lane_inline;\nint main() { f4 a = {2, 8, 18, 32}; f4 r = n::scaled(a, 2); return n::first(r) == 2 && r[3] == 8 ? 0 : 1; }\n' > %t.d/use.cc
// RUN: %kcc -std=c++23 -I %t.d -I %t.d/h %t.d/use.cc %s -o %t.exe
// RUN: %t.exe
