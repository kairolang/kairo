// A `void` argument of a base initializer whose call reads a temporary: the
// temporary lives until the base is built, and the argument is the unit, so the
// constructor goes on to the base and to its own statements.

import std::io::println

class D {
    var n: i32
    var b: [i32; 4]
    fn D(self, n: i32) {
        self.n = n
        self.b = [n, n, n, n]
    }

    fn op finally(self) {
        println(f"~{self.n}")
        self.b[0] = -100
    }

    fn all(const self) -> [const i32;] {
        return self.b
    }
}

fn n(x: i32) -> i32 {
    println(f"n{x}")
    return x
}

fn view(s: [const i32;], k: i32) -> [const i32;] {
    return s
}

fn logs(s: [const i32;], k: i32) {
    println(f"logs {s[0]} {k}")
}

class Base {
    var k: i32
    fn Base(self, x: void, k: i32) {
        self.k = k
        println(f"base {k}")
    }
}

class <T> Any {
    var k: i32
    fn Any(self, k: i32, const x: T) {
        self.k = k
        println(f"any {k}")
    }
}

class Plain derives Base {
    fn Plain(self) {
        Base::Base(self, logs(view(D(1).all(), n(2)), n(3)), n(4))
        println("body")
    }
}

class Arms derives Base {
    fn Arms(self, c: bool) {
        Base::Base(
            self,
            if c => logs(view(D(5).all(), n(6)), n(7)) else => println("none"),
            n(8),
        )

        println("body")
    }
}

class AtVoid derives Any<void> {
    fn AtVoid(self) {
        Any<void>::Any(self, n(4), logs(view(D(9).all(), n(2)), n(3)))
        println("body")
    }
}

fn main() -> i32 {
    // CHECK: n2
    // CHECK-NEXT: n3
    // CHECK-NEXT: logs 1 3
    // CHECK-NEXT: n4
    // CHECK-NEXT: base 4
    // CHECK-NEXT: ~1
    // CHECK-NEXT: body
    // CHECK-NEXT: k 4
    println(f"k {Plain().k}")
    // CHECK-NEXT: n6
    // CHECK-NEXT: n7
    // CHECK-NEXT: logs 5 7
    // CHECK-NEXT: n8
    // CHECK-NEXT: base 8
    // CHECK-NEXT: ~5
    // CHECK-NEXT: body
    // CHECK-NEXT: k 8
    println(f"k {Arms(true).k}")
    // CHECK-NEXT: none
    // CHECK-NEXT: n8
    // CHECK-NEXT: base 8
    // CHECK-NEXT: body
    // CHECK-NEXT: k 8
    println(f"k {Arms(false).k}")
    // CHECK-NEXT: n4
    // CHECK-NEXT: n2
    // CHECK-NEXT: n3
    // CHECK-NEXT: logs 9 3
    // CHECK-NEXT: any 4
    // CHECK-NEXT: ~9
    // CHECK-NEXT: body
    // CHECK-NEXT: k 4
    println(f"k {AtVoid().k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
