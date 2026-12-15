// A scalar f32 loop is not auto-vectorised on 32-bit ARM without --fp-model=fast:
// NEON flushes subnormals, so a vector body would change the results the
// language promises per IEEE. The same loop with --fp-model=fast on the same
// target, and at the x86-64 baseline of this test, is vectorised, which
// shows the checks below can fail. The check reads the one function.

@no_inline pub fn f32_axpy_loop(a: *f32, b: *f32, c: *f32, n: usize) {
    unsafe {
        for i in (0 as usize)..n {
            c[i] = a[i] * b[i] + c[i]
        }
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: %kairo %s -O2 --emit=llvm-ir --target=armv7-unknown-linux-musleabihf --mcpu=cortex-a15 --cache-dir %t.d/arm -o %t.arm.ll
// RUN: awk '/define.*f32_axpy_loop/{p=1} p{print} p&&/^}/{exit}' %t.arm.ll | %FileCheck %s --check-prefix=ARM --implicit-check-not="x float"
// ARM: load float

// RUN: %kairo %s -O2 --emit=llvm-ir --target=armv7-unknown-linux-musleabihf --mcpu=cortex-a15 --fp-model=fast --cache-dir %t.d/fast -o %t.fast.ll
// RUN: awk '/define.*f32_axpy_loop/{p=1} p{print} p&&/^}/{exit}' %t.fast.ll | %FileCheck %s --check-prefix=VEC
// RUN: %kairo %s -O2 --emit=llvm-ir --target=x86_64-unknown-linux-musl --mcpu=x86-64-v3 --cache-dir %t.d/x86 -o %t.x86.ll
// RUN: awk '/define.*f32_axpy_loop/{p=1} p{print} p&&/^}/{exit}' %t.x86.ll | %FileCheck %s --check-prefix=VEC
// VEC: load <{{[0-9]+}} x float>
