// A generic class whose body measures its type parameter, instantiated with a
// struct of another module that this file never builds by value: the struct
// is complete where the body is compiled. The argument comes from the
// parameter's default, is written, or is named by a second parameter.

import self::inputs::generic_default_struct::lib
import std::io

fn main() -> i32 {
    var d = lib::Meter<>()
    var e = lib::Meter<lib::Wide>()
    var b = lib::Boxed<lib::Two>(7)
    io::println(f"{d.size()}")
    io::println(f"{d.align()}")
    io::println(f"{e.size()}")
    io::println(f"{e.align()}")
    io::println(f"{b.size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 2
// CHECK-NEXT: 1
// CHECK-NEXT: 16
// CHECK-NEXT: 8
// CHECK-NEXT: 2
