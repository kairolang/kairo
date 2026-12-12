// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --emit=asm -O1 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d
// RUN: %FileCheck %s < %t.d/adapt_inline_run.s
// RUN: %kairo %s -O0 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: if grep -qw avx2 /proc/cpuinfo; then %t.exe | %FileCheck %s --check-prefix=OUT; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// An `inline` helper over a 256-bit lane vector, called by value from a
// `@target("avx2")` function in a baseline file, is lowered inside the
// caller with the caller's instructions; at -O0 it runs its own code and
// gives the same lanes.

import std::io

pub inline fn add8(a: __builtin_f32x8, b: __builtin_f32x8) -> __builtin_f32x8 {
    return a + b
}

fn <V> same(a: V) -> V requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_max(a, a)
}

// CHECK-LABEL: {{_ZN16adapt_inline_run4kern.*}}:
// CHECK: vaddps {{.*}}%ymm
// CHECK-NOT: call{{.*}}add8
// CHECK: .cfi_endproc
@no_inline
@target("avx2")
fn kern(p: *__builtin_f32x8) {
    *p = add8(*p, same(*p))
}

// OUT: 2 16
fn main() -> i32 {
    var v: __builtin_f32x8 = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
    unsafe kern(&v)
    io::println(f"{v[0]} {v[7]}")
    return 0
}
