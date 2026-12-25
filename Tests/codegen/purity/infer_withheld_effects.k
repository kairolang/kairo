// A call of a const or @pure function runs as often as it is written when its
// body runs code no expression of it shows: a field default, a base's
// constructor, the initializer of thread storage, a default argument, a copy,
// or an overload an instance chooses. The counts are the same by default
// and with -fno-infer-purity.
ffi "c++" import "inputs/withheld_effects/calls.hh"

import self::inputs::withheld_effects::operand::*
import std::io::println

var made: i32 = 0
fn hit() -> i32 {
    made += 1
    return made
}

class C {
    pub var x: i32
    pub fn C(self, x: i32) {
        self.x = x
    }

    @copy pub fn C(self, const o: Self) {
        self.x = o.x
        made += 1
    }
}

class B0 {
    pub var y: i32
    pub fn B0(self) {
        made += 1
        self.y = 1
    }
}

class Dv derives B0 { pub var z: i32 = 1 }
struct D { pub var x: i32 = hit() }
thread lazy: i32 = hit()

@pure @no_inline fn field_default(n: i32) -> i32 {
    var d = D()
    return d.x + n
}

@pure @no_inline fn base_ctor(n: i32) -> i32 {
    var d = Dv()
    return d.z + n
}

@pure @no_inline fn thread_read(n: i32) -> i32 {
    return lazy + n
}

@pure @no_inline fn cxx_default(n: i32) -> i32 {
    return dflt(n)
}

@pure @no_inline fn cxx_member_init(n: i32) -> i32 {
    var d: Fd
    return d.v + n
}

@pure @no_inline fn operand_copy(const a: Operand, const b: Operand) -> i32 {
    return a + b
}

@pure @no_inline fn param_assign(p: C, const b: C) -> i32 {
    p = b
    return p.x
}

@pure @no_inline fn <T> shape(const p: T, x: i32) -> i32 {
    return x
}

@no_inline fn shape(const p: u8, x: i32) -> i32 {
    made += 1
    return x
}

@pure @no_inline fn <T> via(const p: T, x: i32) -> i32 {
    return shape(p, x)
}

@pure @no_inline fn per_instance(const p: u8, x: i32) -> i32 {
    return via(p, x)
}

fn main() -> i32 {
    made = 0
    field_default(1)
    field_default(1)
    println(f"field default {made}")

    made = 0
    base_ctor(1)
    base_ctor(1)
    println(f"base constructor {made}")

    made = 0
    thread_read(1)
    thread_read(1)
    println(f"thread storage {made}")

    cxx_made = 0
    cxx_default(1)
    cxx_default(1)
    println(f"default argument {cxx_made}")

    cxx_made = 0
    cxx_member_init(1)
    cxx_member_init(1)
    println(f"member initializer {cxx_made}")

    var p = Operand(1)
    var q = Operand(2)
    operands = 0
    operand_copy(p, q)
    operand_copy(p, q)
    println(f"operand copy {operands}")

    var b = C(2)
    made = 0
    param_assign(C(3), b)
    param_assign(C(3), b)
    println(f"parameter assignment {made}")

    var u: u8 = 1
    made = 0
    per_instance(u, 1)
    per_instance(u, 1)
    println(f"overload {made}")
    return 0
}

// CHECK: field default 2
// CHECK: base constructor 2
// CHECK: thread storage 1
// CHECK: default argument 2
// CHECK: member initializer 2
// CHECK: operand copy 2
// CHECK: parameter assignment 2
// CHECK: overload 2

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/infer
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -fno-infer-purity -o %t.exe --cache-dir %t.d/off
// RUN: %t.exe | %FileCheck %s
