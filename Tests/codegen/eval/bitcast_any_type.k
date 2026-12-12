// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// `__builtin_bitcast` is an eval operation for every pair of trivially
// copyable types of one size, scalars as well as lane vectors: an eval
// binding, an `eval fn` body and `eval e` all evaluate it, and give the bits
// a run-time bit cast gives.

import std::io

eval F:   f32 = 1.0
eval U:   u32 = __builtin_bitcast<u32, f32>(F)
eval D:   f64 = __builtin_bitcast<f64, u64>(0x4000000000000000 as u64)
eval I:   i16 = __builtin_bitcast<i16, u16>(0xffff as u16)
eval NAN: f32 = __builtin_bitcast<f32, u32>(0x7fc00001 as u32)

eval fn bits(x: f64) -> u64 {
    return __builtin_bitcast<u64, f64>(x)
}

eval B: u64 = bits(-0.0)

fn main() -> i32 {
    var f: f32 = 1.0
    // CHECK: U 0x3f800000 same true
    io::println(f"U {U:#x} same {U == __builtin_bitcast<u32, f32>(f)}")
    // CHECK: D 2
    io::println(f"D {D}")
    // CHECK: I -1
    io::println(f"I {I}")
    // CHECK: NAN 0x7fc00001
    io::println(f"NAN {__builtin_bitcast<u32, f32>(NAN):#x}")
    // CHECK: B 0x8000000000000000
    io::println(f"B {B:#x}")
    // CHECK: E 0x3ff0000000000000
    io::println(f"E {eval (__builtin_bitcast<u64, f64>(1.0)):#x}")
    return 0
}
