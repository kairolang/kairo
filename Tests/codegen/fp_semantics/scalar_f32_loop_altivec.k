// Scalar f32 arithmetic is not auto-vectorised onto PowerPC Altivec without
// --fp-model=fast: the unit flushes subnormals, so a vector body would change
// the results the language promises per IEEE. An integer loop in the same file
// vectorises, the f32 loop does with --fp-model=fast, and with VSX, which is
// IEEE, it does either way.

@no_inline pub fn f32_axpy_loop(a: *f32, b: *f32, c: *f32, n: usize) {
    unsafe {
        var i: usize = 0
        while i < n {
            c[i] = a[i] * b[i] + c[i]
            i += 1
        }
    }
}

// Four adds side by side, what the SLP vectorizer looks for.
@no_inline pub fn f32_add_four(a: *f32, b: *f32, c: *f32) {
    unsafe {
        var x = a[0] + b[0]
        var y = a[1] + b[1]
        var z = a[2] + b[2]
        var w = a[3] + b[3]
        c[0] = x
        c[1] = y
        c[2] = z
        c[3] = w
    }
}

@no_inline pub fn i32_sum_loop(a: *i32, b: *i32, c: *i32, n: usize) {
    unsafe {
        var i: usize = 0
        while i < n {
            c[i] = a[i] + b[i]
            i += 1
        }
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: %kairo %s -O2 --emit=llvm-ir --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --freestanding --target=powerpc-unknown-linux-musl --mcpu=7400 --cache-dir %t.d/g4 -o %t.g4.ll
// RUN: awk '/define.*f32_/{p=1} p{print} p&&/^}/{p=0}' %t.g4.ll | %FileCheck %s --check-prefix=SCALAR --implicit-check-not="x float"
// RUN: awk '/define.*i32_sum_loop/{p=1} p{print} p&&/^}/{exit}' %t.g4.ll | %FileCheck %s --check-prefix=INT
// SCALAR: f32_axpy_loop
// SCALAR: load float
// SCALAR: f32_add_four
// SCALAR: load float
// INT: load <{{[0-9]+}} x i32>

// RUN: %kairo %s -O2 --emit=llvm-ir --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --freestanding --target=powerpc-unknown-linux-musl --mcpu=7400 --fp-model=fast --cache-dir %t.d/fast -o %t.fast.ll
// RUN: awk '/define.*f32_axpy_loop/{p=1} p{print} p&&/^}/{exit}' %t.fast.ll | %FileCheck %s --check-prefix=VEC
// RUN: %kairo %s -O2 --emit=llvm-ir --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs --freestanding --target=powerpc64le-unknown-linux-musl --mcpu=pwr8 --cache-dir %t.d/vsx -o %t.vsx.ll
// RUN: awk '/define.*f32_axpy_loop/{p=1} p{print} p&&/^}/{exit}' %t.vsx.ll | %FileCheck %s --check-prefix=VEC
// VEC: load <{{[0-9]+}} x float>
