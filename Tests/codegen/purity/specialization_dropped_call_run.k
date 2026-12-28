// A call whose result nothing reads runs as often as it is written when a
// specialization is its body, though the generic function that the call names
// is @pure: a member of one instance, a function at one type, or a generic
// method of a class that is not generic.

import self::inputs::member_specs::bodies
import self::inputs::member_specs::record::*
import self::inputs::specialized
import std::io::println

var ticks = 0

class Plain {
    pub var v: i32 = 0

    @pure
    pub fn <U> get(const self) -> i32 {
        return 1
    }
}

extend Plain {
    pub fn <> get<i32>(const self) -> i32 {
        ticks += 1
        return 2
    }
}

fn main() -> i32 {
    var b = Box<u8>()
    b.plain()
    b.plain()
    println(f"member {count()}")
    b.open<u16>()
    b.open<u16>()
    println(f"generic member {count()}")
    b.every<i32>()
    b.every<i32>()
    println(f"member at one type {count()}")
    specialized::same<i64>(1)
    specialized::same<i64>(1)
    println(f"function {specialized::count()}")
    var p = Plain()
    p.get<i32>()
    p.get<i32>()
    println(f"method of a plain class {ticks}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      member 2
// CHECK-NEXT: generic member 4
// CHECK-NEXT: member at one type 6
// CHECK-NEXT: function 2
// CHECK-NEXT: method of a plain class 2
