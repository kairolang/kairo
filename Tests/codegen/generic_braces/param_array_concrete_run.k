// Braces at a concrete type give an array field sized by a value parameter
// its elements, where another declaration of the record has a constructor:
// each element in order and built in place, the zero for those left out. A
// control: the elements reach the array the same way with no other declaration.

import std::io::println

class Pin {
    pub var n: i32 = 0
    fn Pin(self) { }
    fn Pin(self, n: i32) {
        self.n = n
        println(f"pin {n}")
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

struct <T, eval N: usize> A { var g: T; var a: [i32; N]; var z: i32 = 9 }
struct <T, eval N: usize> A<*T, N> {
    var g: i32      = 0
    var a: [i32; N]
    var z: i32      = 9
    fn A(self, k: i32) { }
}

struct <T, eval N: usize> H { var a: [Pin; N]; var z: i32 = 1 }
struct <T, eval N: usize> H<*T, N> { var q: *i32; var z: i32 = 1 }

fn main() -> i32 {
    var a = A<i32, 3> { g: 1, a: [2, 3, 4], z: 5 }
    println(f"{a.g} {a.a[0]} {a.a[1]} {a.a[2]} {a.z}")
    var b = A<i32, 2> { g: 6 }
    println(f"{b.g} {b.a[0]} {b.a[1]} {b.z}")
    var h = H<i32, 2> { a: [Pin(7), Pin(8)], z: 9 }
    println(f"{h.a[0].n} {h.a[1].n} {h.z}")
    return 0
}

// OUT: 1 2 3 4 5
// OUT-NEXT: 6 0 0 9
// OUT-NEXT: pin 7
// OUT-NEXT: pin 8
// OUT-NEXT: 7 8 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
