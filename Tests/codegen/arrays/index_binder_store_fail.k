// A store through an index is proven in range only where nothing in the loop
// body can write the loop variable: the check runs before the store, and the
// array after the indexed one keeps its values.

ffi "c++" import "index_binder_forms.h"

import std::ctypes::c_char
import std::io::println

struct Two {
    var a: [i32; 4]
    var b: [i32; 4]
}

struct S {
    var v: i32

    fn op + (self, @inout x: i32) -> i32 {
        x = 5
        return 0
    }
}

extend i32 {
    fn five(self) {
        self = 5
    }
}

interface Up {
    fn up(self)
}

extend i32 impl Up {
    fn up(self) {
        self = 5
    }
}

@no_inline
fn type_call(@inout t: Two) {
    for i in 0..4 {
        i32::five(i)
        t.a[i] = 7
    }
}

@no_inline
fn interface_call(@inout t: Two) {
    for i in 0..4 {
        Up::up(i)
        t.a[i] = 7
    }
}

@no_inline
fn forward(@inout t: Two) {
    for i in 0..4 {
        to5(i)
        t.a[i] = 7
    }
}

@no_inline
fn operand(@inout t: Two) {
    var s = 0
    var z = S { v: 0 }
    for i in 0..4 {
        s += z + i
        t.a[i] = 7
    }
}

fn main(argc: i32, argv: unsafe *unsafe *c_char) -> i32 {
    var t = Two { a: [0, 0, 0, 0], b: [1, 1, 1, 1] }
    var k = unsafe argv[1][0] as u8
    if k == 'a' as u8 {
        type_call(&t)
    }

    if k == 'b' as u8 {
        interface_call(&t)
    }

    if k == 'c' as u8 {
        forward(&t)
    }

    if k == 'd' as u8 {
        operand(&t)
    }

    println(f"after {t.b[0]} {t.b[1]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: not --crash %t.exe a 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe b 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe c 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe d 2>&1 | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: not --crash %t.exe a 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe b 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe c 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe d 2>&1 | %FileCheck %s
// CHECK: index 5 is out of bounds for length 4
// CHECK-NOT: after
