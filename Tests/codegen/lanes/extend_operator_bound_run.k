// RUN: rm -f %t.exe %t2.exe %t.arm %t2.arm
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t2.exe
// RUN: %t2.exe | %FileCheck %s
// RUN: %if run-armv7-linux-musl %{ %kairo %s -o %t.arm --target=armv7-linux-musleabihf && %t.arm | %FileCheck %s %}
// RUN: %if run-armv7-linux-musl %{ %kairo %s -O2 -o %t2.arm --target=armv7-linux-musleabihf && %t2.arm | %FileCheck %s %}
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=asm -O2 --target=armv7-linux-musleabihf --cache-dir %t.d
// RUN: %FileCheck %s --check-prefix=ASM --implicit-check-not='v{{(add|sub|mul|div|mla|mls|fma|fms)}}.f32 {{[qd]}}' < %t.d/extend_operator_bound_run.s
// REQUIRES: default-sysroot
//
// An extension operator on a lane vector conforms it to an interface with
// an operator requirement, as one on a primitive does: C++ has no operator
// overload on a vector type, so the extension compiles with no C++
// forwarder, and a bound generic reaches the lane operator through the
// witness. The instance's lanes compute subnormals exactly on 32-bit ARM
// with `neon` too, per lane on the scalar unit.

import std::io

type f32x4 = __builtin_f32x4

interface Arith {
    fn op + (const self, const o: Self) -> Self
    fn op * (const self, const o: Self) -> Self
}

extend f32x4 impl Arith {
    fn op + (const self, const o: f32x4) -> f32x4 {
        return self + o
    }

    fn op * (const self, const o: f32x4) -> f32x4 {
        return self * o
    }
}

fn <V impl Arith> axpy(a: V, x: V, y: V) -> V {
    return a * x + y
}

fn b32(x: f32) -> u32 {
    return __builtin_bitcast<u32, f32>(x)
}

fn f32of(b: u32) -> f32 {
    return __builtin_bitcast<f32, u32>(b)
}

// ASM-LABEL: {{^}}_ZN25extend_operator_bound_run3run
// ASM: vadd.f32 s
@no_inline
pub fn run(a: f32x4, one: f32x4) -> f32x4 {
    return axpy(a, one, a)
}

fn main() -> i32 {
    var a:   f32x4 = [f32of(1), f32of(2), f32of(0x7FFFFF), f32of(0x400000)]
    var one: f32x4 = [1.0, 1.0, 1.0, 1.0]
    var r          = run(a, one)
    // CHECK: lanes 0x2 0x4 0xfffffe 0x800000
    io::println(
        f"lanes {b32(r[0]):#x} {b32(r[1]):#x} {b32(r[2]):#x} {b32(r[3]):#x}",
    )

    // CHECK: i32 15
    io::println(f"i32 {axpy(3, 4, 3)}")
    return 0
}
