// f32 and f64 sqrt and fma round once where x87 is the only float unit (an i686
// CPU older than the pentium 4, and --kernel-mode), and a program that prints
// floats builds there: the builtin library names no f16 or bf16 on those
// targets. x87's fsqrt rounds to 64 bits and then to 53, so sqrt of the f64
// below 1.0 came out as 1.0.

import std::io

fn check_f64(a: u64, b: u64, c: u64) {
    var x = __builtin_bitcast<f64, u64>(a)
    var y = __builtin_bitcast<f64, u64>(b)
    var z = __builtin_bitcast<f64, u64>(c)
    io::println(f"D {a:x} {x.sqrt().to_bits():x} {x.fma(y, z).to_bits():x}")
}

fn check_f32(a: u32, b: u32, c: u32) {
    var x = __builtin_bitcast<f32, u32>(a)
    var y = __builtin_bitcast<f32, u32>(b)
    var z = __builtin_bitcast<f32, u32>(c)
    io::println(f"F {a:x} {x.sqrt().to_bits():x} {x.fma(y, z).to_bits():x}")
}

fn main() -> i32 {
    check_f64(0x3fefffffffffffff, 0x0, 0x0)
    check_f64(0x7fefffffffffffff, 0x4000000000000000, 0xffefffffffffffff)
    check_f64(0x4000000000000000, 0x0, 0x0)
    check_f64(0x8000000000000000, 0x0, 0x0)
    check_f64(0x1, 0x0, 0x0)
    check_f64(0x3fb999999999999a, 0x4024000000000000, 0xbff0000000000000)
    check_f64(0x3ff0000000000001, 0x3ff0000000000001, 0xbff0000000000002)
    check_f32(0x3f7fffff, 0x0, 0x0)
    check_f32(0x7f7fffff, 0x40000000, 0xff7fffff)
    check_f32(0x40000000, 0x0, 0x0)
    check_f32(0x3dcccccd, 0x41200000, 0xbf800000)
    check_f32(0x3f800001, 0x3f800001, 0xbf800002)
    var third      = 1.0 / 3.0
    var tenth: f32 = 0.1
    io::println(f"text {third} {tenth} {-2.5e-300}")
    return 0
}

// CHECK: D 3fefffffffffffff 3fefffffffffffff 0
// CHECK-NEXT: D 7fefffffffffffff 5fefffffffffffff 7fefffffffffffff
// CHECK-NEXT: D 4000000000000000 3ff6a09e667f3bcd 0
// CHECK-NEXT: D 8000000000000000 8000000000000000 0
// CHECK-NEXT: D 1 1e60000000000000 0
// CHECK-NEXT: D 3fb999999999999a 3fd43d136248490f 3c90000000000000
// CHECK-NEXT: D 3ff0000000000001 3ff0000000000000 3970000000000000
// CHECK-NEXT: F 3f7fffff 3f7fffff 0
// CHECK-NEXT: F 7f7fffff 5f7fffff 7f7fffff
// CHECK-NEXT: F 40000000 3fb504f3 0
// CHECK-NEXT: F 3dcccccd 3ea1e89b 32800000
// CHECK-NEXT: F 3f800001 3f800000 28800000
// CHECK-NEXT: text 0.3333333333333333 0.1 -2.5e-300

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, qemu-i386, sysroot-i686-linux-musl
// RUN: rm -rf %t.d %t.host %t.p5 %t.k32
// RUN: %kairo %s -o %t.host --cache-dir %t.d
// RUN: %t.host | %FileCheck %s
// RUN: %kairo %s --target=i686-linux-musl --mcpu=pentium -o %t.p5 --cache-dir %t.d
// RUN: %qemu_i386 %t.p5 | %FileCheck %s
// RUN: %kairo %s --target=i686-linux-musl --kernel-mode -o %t.k32 --cache-dir %t.d
// RUN: %qemu_i386 %t.k32 | %FileCheck %s
