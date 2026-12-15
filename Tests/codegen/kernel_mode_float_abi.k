// --kernel-mode on x86-64 passes and returns f32 and f64 in integer registers:
// a function returning one, and one returning a struct with a float part,
// compile, and arithmetic is a library call rounded once. No SSE or x87
// instruction comes out at any level.

pub struct Pair {
    pub var a: f64
    pub var b: f32
}

pub fn half(x: f64) -> f64 {
    return x / 2.0
}

pub fn pair(a: f64, b: f32) -> Pair {
    return Pair { a: a, b: b }
}

pub fn neg(x: f64) -> f64 {
    return -x
}

pub fn less(a: f64, b: f64) -> bool {
    return a < b
}

pub fn narrow(x: f64) -> f32 {
    return x as f32
}

pub fn from_int(n: i64) -> f64 {
    return n as f64
}

pub fn root(x: f64) -> f64 {
    return x.sqrt()
}

pub fn fused(a: f64, b: f64, c: f64) -> f64 {
    return a.fma(b, c)
}

eval SUM: f64 = 0.1 + 0.2

pub fn sum() -> f64 {
    return SUM
}

// CHECK-NOT: {{[[:space:]](fld|fst|fild|fadd|fmul|fdiv|fxch|fucom|fnst)|xmm|__kairo_lfop}}
// O2-LABEL: {{^}}_ZN{{.*}}4halfEd:
// O2: {{__(mul|div)df3}}
// O2-LABEL: {{^}}_ZN{{.*}}4pairEdf:
// O2-DAG: movq %rdi, %rax
// O2-DAG: movl %esi, %edx
// O2: retq
// O2-LABEL: {{^}}_ZN{{.*}}3negEd:
// O2: xorq
// O2-LABEL: {{^}}_ZN{{.*}}4lessEdd:
// O2: __ltdf2
// O2-LABEL: {{^}}_ZN{{.*}}6narrowEd:
// O2: __truncdfsf2
// O2-LABEL: {{^}}_ZN{{.*}}8from_intEl:
// O2: __floatdidf
// O2-LABEL: {{^}}_ZN{{.*}}3sumEv:
// 0.1 + 0.2 rounds to 0x3FD3333333333334
// O2: 4599075939470750516

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.dir && mkdir %t.dir
// RUN: cd %t.dir && %kairo %s --target=x86_64-unknown-none-elf --kernel-mode -O2 -S -o %t.dir/o2.s
// RUN: %FileCheck %s --input-file=%t.dir/o2.s
// RUN: %FileCheck %s --check-prefix=O2 --input-file=%t.dir/o2.s
// RUN: cd %t.dir && %kairo %s --target=x86_64-unknown-none-elf --kernel-mode -O0 -S -o %t.dir/o0.s
// RUN: %FileCheck %s --input-file=%t.dir/o0.s
