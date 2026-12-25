// A call has the effects of the function it runs: the specialization its
// arguments choose, wherever it is written, not the generic function they
// name.

import self::inputs::specialized
import std::io::println

var ticks = 0

// A class nested in a specialized one is chosen with it.
class <T> Outer {
    pub fn Outer(self) { }
    pub class Inner {
        pub fn Inner(self) { }
        @pure pub static fn get(x: i32) -> i32 {
            return x
        }
    }
}

class <> Outer<bool> {
    pub fn Outer(self) { }
    pub class Inner {
        pub fn Inner(self) { }
        pub static fn get(x: i32) -> i32 {
            ticks += 1
            return x
        }
    }
}

@no_inline
@pure
fn <T> through(x: i32) -> i32 {
    return Outer<T>::Inner::get(x)
}

@no_inline
fn nested(x: i32) -> i32 {
    return through<bool>(x)
}

@pure
fn <T> same(x: i32) -> i32 {
    return x
}

fn <> same<i64>(x: i32) -> i32 {
    ticks += 1
    return x
}

@no_inline
fn here(x: i32) -> i32 {
    return same<i64>(x)
}

@no_inline
fn imported(x: i32) -> i32 {
    return specialized::same<i64>(x)
}

@no_inline
fn generic(x: i32) -> i32 {
    return same<i32>(x)
}

fn main() -> i32 {
    here(1)
    here(1)
    println(f"here {ticks}")
    imported(1)
    imported(1)
    println(f"imported {specialized::count()}")
    println(f"generic {generic(4)}")
    ticks = 0
    nested(1)
    nested(1)
    println(f"nested {ticks}")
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
// CHECK:      here 2
// CHECK-NEXT: imported 2
// CHECK-NEXT: generic 4
// CHECK-NEXT: nested 2
