// A `T` given to a generator's `T?` parameter in a generic function's `for`
// header: the local that keeps the argument for the loop is the nullable, not
// the `T` it is made of, for a type that only moves and for one that copies.

import std::io::println

class D {
    var n: i32

    fn D(self, n: i32) {
        self.n = n
    }

    @move fn D(self, other: Self) {
        self.n  = other.n
        other.n = -other.n
    }

    fn op finally(self) {
        if self.n > 0 {
            println(f"~{self.n}")
        }

        self.n = -100
    }
}

fn <T> any(const t: T?) -> yield i32 {
    if t != null {
        yield 1
        yield 2
    }
}

fn <T> walk(const tag: string, x: T) {
    for v in any<T>(x) {
        println(f"{tag} {v}")
    }

    println(f"{tag} walked")
}

fn main() -> i32 {
    walk("class", D(7))
    walk("string", f"{1} a text that is long enough for the heap")
    walk("i32", 5)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      class 1
// CHECK-NEXT: class 2
// CHECK-NEXT: ~7
// CHECK-NEXT: class walked
// CHECK-NEXT: string 1
// CHECK-NEXT: string 2
// CHECK-NEXT: string walked
// CHECK-NEXT: i32 1
// CHECK-NEXT: i32 2
// CHECK-NEXT: i32 walked
