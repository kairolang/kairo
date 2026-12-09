// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/ir
// RUN: %FileCheck %s --check-prefix=IR < %t.d/ir/contraction_inline.ll
// RUN: %kairo %s --emit=asm -O2 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/asm
// RUN: %FileCheck %s --check-prefix=ASM < %t.d/asm/contraction_inline.s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 --target=x86_64-linux-musl --mcpu=baseline -o %t.exe
// RUN: if grep -qw avx2 /proc/cpuinfo && grep -qw fma /proc/cpuinfo; then %t.exe | %FileCheck %s --check-prefix=OUT; fi
// REQUIRES: host-x86_64, host-linux, default-sysroot, shell
//
// An inlined body is the code of the function it is inlined into:
// an `inline` helper's `a * b + c` fuses in a `@target("avx2,fma")`
// caller and rounds twice in a baseline one, one rounding apart. With the
// product in its own statement it rounds twice in both. The run lines
// need a CPU with AVX2 and FMA, as a program's own dispatch would check
// first.

import std::io

inline fn mad(a: f64, b: f64, c: f64) -> f64 { return a * b + c }

inline fn mad_two(a: f64, b: f64, c: f64) -> f64 {
    var p = a * b
    return p + c
}

// IR-LABEL: define {{.*}}@_ZN18contraction_inline5fused{{.*}}(
// IR: fmul contract double
// IR: fadd contract double
// ASM-LABEL: _ZN18contraction_inline5fused{{.*}}:
// ASM: vfmadd{{[0-9]+}}sd
@no_inline
@target("avx2,fma")
fn fused(a: f64, b: f64, c: f64) -> f64 { return mad(a, b, c) }

// ASM-LABEL: _ZN18contraction_inline5plain{{.*}}:
// ASM-NOT: vfmadd
// ASM: mulsd
// ASM: addsd
@no_inline
fn plain(a: f64, b: f64, c: f64) -> f64 { return mad(a, b, c) }

// IR-LABEL: define {{.*}}@_ZN18contraction_inline9fused_two{{.*}}(
// IR-NOT: contract
// IR: fmul double
// IR: fadd double
// ASM-LABEL: _ZN18contraction_inline9fused_two{{.*}}:
// ASM-NOT: vfmadd
// ASM: ret
@no_inline
@target("avx2,fma")
fn fused_two(a: f64, b: f64, c: f64) -> f64 { return mad_two(a, b, c) }

fn main(argc: i32) -> i32 {
    var n = argc as f64
    // OUT: fused 5.551115123125783e-17
    io::println(f"fused {unsafe fused(0.1 * n, 10.0 * n, -1.0 * n)}")
    // OUT: plain 0
    io::println(f"plain {plain(0.1 * n, 10.0 * n, -1.0 * n)}")
    // OUT: fused_two 0
    io::println(f"fused_two {unsafe fused_two(0.1 * n, 10.0 * n, -1.0 * n)}")
    return 0
}
