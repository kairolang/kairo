// A base constructor and a base method called by name take the defaults of
// the generic class that declares them.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

import std::io::println

class <T> Base {
    pub var a: T
    pub var b: i32

    fn Base(self, a: T, b: i32 = 7) {
        self.a = a
        self.b = b
    }

    fn sum(self, x: i32, y: i32 = 5) -> i32 {
        return self.b + x + y
    }
}

class Fixed derives Base<i32> {
    fn Fixed(self) {
        Base<i32>::Base(self, 1)
    }

    fn sum(self, x: i32, y: i32 = 100) -> i32 {
        return Base<i32>::sum(self, x) + y
    }
}

class <U> Open derives Base<U> {
    fn Open(self, u: U) {
        Base<U>::Base(self, u)
    }

    fn up(self) -> i32 {
        return Base<U>::sum(self, 2)
    }
}

fn main() -> i32 {
    var f = Fixed()
    // CHECK: fixed 1 7 113
    println(f"fixed {f.a} {f.b} {f.sum(1)}")

    var o = Open<string>("s")
    // CHECK: open s 7 14
    println(f"open {o.a} {o.b} {o.up()}")
    return 0
}
