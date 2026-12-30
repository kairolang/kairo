// '&' of a class value is C++'s own operator only while no header of the
// program declares a free 'operator&'. One that another file imports is chosen
// here too, also where a call of an extension member passes its receiver's
// address, so the function around it has its effects.

import self::inputs::class_operator::rival
import std::io::println

class Triple {
    pub var a: i64 = 0
    pub var b: i64 = 0
    pub var c: i64 = 0
}

extend Triple {
    fn one(const self) -> i32 {
        return 1
    }
}

fn address(x: i32) -> i64 {
    var t  = Triple()
    var *p = &t
    return p->a
}

fn extension(x: i32) -> i32 {
    var t = Triple()
    return t.one()
}

fn main() -> i32 {
    address(1)
    address(1)
    println(f"address {rival::taken()}")
    extension(1)
    extension(1)
    println(f"extension {rival::taken()}")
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
// CHECK:      address 2
// CHECK-NEXT: extension 2
