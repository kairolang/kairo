// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %if sysroot-x86_64-linux-musl %{ cd %t.d && %kairo %s -c -o %t.d/x64.o --target=x86_64-linux-musl --mcpu baseline && %nm -u %t.d/x64.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-i686-linux-musl %{ cd %t.d && %kairo %s -c -o %t.d/i686.o --target=i686-linux-musl && %nm -u %t.d/i686.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-armv7-linux-musl %{ cd %t.d && %kairo %s -c -o %t.d/armv7.o --target=armv7-linux-musleabihf && %nm -u %t.d/armv7.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-aarch64-linux-musl %{ cd %t.d && %kairo %s -c -o %t.d/a64.o --target=aarch64-linux-musl && %nm -u %t.d/a64.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-riscv64-linux-musl %{ cd %t.d && %kairo %s -c -o %t.d/rv64.o --target=riscv64-linux-musl && %nm -u %t.d/rv64.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-wasm32-wasi %{ cd %t.d && %kairo %s -c -o %t.d/wasm.o --target=wasm32-wasi && %nm -u %t.d/wasm.o | %FileCheck %s --allow-empty %}
// RUN: %if sysroot-wasm32-wasi %{ cd %t.d && %kairo %s -c -o %t.d/wasms.o --target=wasm32-wasi --mfeatures=+simd128 && %nm -u %t.d/wasms.o | %FileCheck %s --allow-empty %}
// RUN: cd %t.d && %kairo %s -c -o %t.d/free.o --freestanding
// RUN: %nm -u %t.d/free.o | %FileCheck %s --allow-empty
// RUN: cd %t.d && %kairo %s -c -o %t.d/none.o --target=x86_64-unknown-none-elf
// RUN: %nm -u %t.d/none.o | %FileCheck %s --allow-empty
// RUN: cd %t.d && %kairo %s -c -o %t.d/none32.o --target=i686-unknown-none-elf
// RUN: %nm -u %t.d/none32.o | %FileCheck %s --allow-empty
// RUN: cd %t.d && %kairo %s -c -o %t.d/uefi.o --target=x86_64-unknown-uefi
// RUN: %nm -u %t.d/uefi.o | %FileCheck %s --allow-empty
// RUN: cd %t.d && %kairo %s -c -o %t.d/uefia.o --target=aarch64-unknown-uefi
// RUN: %nm -u %t.d/uefia.o | %FileCheck %s --allow-empty
// RUN: cd %t.d && %kairo %s -c -o %t.d/uefir.o --target=riscv64-unknown-uefi
// RUN: %nm -u %t.d/uefir.o | %FileCheck %s --allow-empty
// RUN: cd %t.d && %kairo %s -c -o %t.d/uefil.o --target=loongarch64-unknown-uefi
// RUN: %nm -u %t.d/uefil.o | %FileCheck %s --allow-empty
// REQUIRES: llvm-nm
//
// Every lane value form exists on every target and tier: where a
// function lacks the instruction the form takes the software path,
// which needs no library, so the object asks for no `fma`, `sqrt`,
// `fminimum` or `fmaximum` of any C library (or of none).

// CHECK-NOT: {{fma|sqrt|fminimum|fmaximum}}

pub fn every(a: *__builtin_f64x2, b: *__builtin_f32x4, t: *__builtin_u8x16, ix: *__builtin_u8x16, w: *__builtin_f32x16) -> f64 {
    var f = __builtin_simd_fma(*a, *a, *a)
    var s = __builtin_simd_sqrt(f)
    var m = __builtin_simd_max(s, *a)
    var n = __builtin_simd_min(m, *a)
    var g = __builtin_simd_fma(*b, *b, *b)
    var r = __builtin_simd_reduce_min(__builtin_simd_sqrt(g)) + __builtin_simd_reduce_add(g) + __builtin_simd_reduce_max(g)
    var l = __builtin_simd_lookup(*t, *ix)
    var k = __builtin_simd_lookup(g, __builtin_simd_splat<__builtin_u32x4>(2))
    var h = __builtin_simd_shuffle<__builtin_f32x4>(g, k, [0, 5, 2, 7])
    var z = __builtin_simd_fma(*w, *w, *w)
    var q = __builtin_simd_abs(*w) + z
    return __builtin_simd_reduce_mul(n) + (r as f64) + (l[3] as f64) + (h[1] as f64) + (__builtin_simd_reduce_mul(q) as f64)
}
