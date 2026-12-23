// A shift whose count is a range loop's variable keeps its mask unless every
// use of the variable in the body is known to be a read: each count here is
// 32, taken modulo 32.

ffi "c++" import "shift_binder_forms.h"

import std::io::println

struct S {
    var v: i32

    fn op + (self, @inout x: i32) -> u32 {
        x = 32
        return 0
    }
}

extend i32 {
    fn far(self) {
        self = 32
    }
}

interface Up {
    fn up(self)
}

extend i32 impl Up {
    fn up(self) {
        self = 32
    }
}

@no_inline
fn type_call(x: u32) -> u32 {
    var s: u32 = 0
    for i in 0..32 {
        i32::far(i)
        s += x << i
    }

    return s
}

@no_inline
fn interface_call(x: u32) -> u32 {
    var s: u32 = 0
    for i in 0..32 {
        Up::up(i)
        s += x << i
    }

    return s
}

@no_inline
fn forward(x: u32) -> u32 {
    var s: u32 = 0
    for i in 0..32 {
        to32(i)
        s += x << i
    }

    return s
}

@no_inline
fn operand(x: u32) -> u32 {
    var s: u32 = 0
    var z      = S { v: 0 }
    for i in 0..32 {
        s += z + i
        s += x << i
    }

    return s
}

fn main() -> i32 {
    println(f"type_call {type_call(1u32)}")
    println(f"interface_call {interface_call(1u32)}")
    println(f"forward {forward(1u32)}")
    println(f"operand {operand(1u32)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: type_call 32
// CHECK-NEXT: interface_call 32
// CHECK-NEXT: forward 32
// CHECK-NEXT: operand 32
//
// An x86 or AArch64 shift applies the mask itself, so the instruction is
// checked too.
// RUN: %kairo %s -O0 --emit=llvm-ir -o %t.ll
// RUN: %FileCheck %s --check-prefix=IR < %t.ll
// IR-LABEL: define {{.*}}type_call{{.*}}(
// IR: and i32 {{.*}}, 31
// IR-LABEL: define {{.*}}interface_call{{.*}}(
// IR: and i32 {{.*}}, 31
// IR-LABEL: define {{.*}}7forward{{.*}}(
// IR: and i32 {{.*}}, 31
// IR-LABEL: define {{.*}}7operand{{.*}}(
// IR: and i32 {{.*}}, 31
