// An argument of a plain Kairo integer type, among imported overloads on two
// C types of its width, takes the C type the target uses for that width, as
// int32_t / int64_t spell it: `i32` takes `f1(int)` on Windows, where `long`
// is 32 bits too, and `i64` takes `f3(long)` on 64-bit Linux and
// `f3(long long)` on Darwin and Windows. One call is chosen, never an
// ambiguity, on every data model.

ffi "c++" import "plain_int_overload_twins.h"

pub fn call_all(a: i32, b: u32, c: i64, d: u64) -> i32 {
    return f1(a) + f2(b) + f3(c) + f4(d)
}

// --- lit wiring ---
// REQUIRES: sysroot-arm64-macosx, sysroot-aarch64-windows-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O0 --target=x86_64-linux-gnu --cache-dir %t.d/lin
// RUN: %FileCheck %s --check-prefixes=ALL,LP64 < %t.d/lin/plain_int_overload_twins.ll
// RUN: %kairo %s --emit=llvm-ir -O0 --target=arm64-apple-macosx11.0 --cache-dir %t.d/mac
// RUN: %FileCheck %s --check-prefixes=ALL,LL64 < %t.d/mac/plain_int_overload_twins.ll
// RUN: %kairo %s --emit=llvm-ir -O0 --target=aarch64-windows-gnu --cache-dir %t.d/win
// RUN: %FileCheck %s --check-prefixes=ALL,LL64 < %t.d/win/plain_int_overload_twins.ll
// ALL: {{call|invoke}} {{.*}}@_Z2f1i(
// ALL: {{call|invoke}} {{.*}}@_Z2f2j(
// LP64: {{call|invoke}} {{.*}}@_Z2f3l(
// LL64: {{call|invoke}} {{.*}}@_Z2f3x(
// LP64: {{call|invoke}} {{.*}}@_Z2f4m(
// LL64: {{call|invoke}} {{.*}}@_Z2f4y(
