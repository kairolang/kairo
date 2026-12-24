// A member whose `requires` clause is false for the instance it is called on is
// not a candidate, constructor or method, whether the instance is written or
// inferred. Where the clause is true the member is chosen as before.

import std::io::println

class <T> Sw {
    var n: i32 = 0

    fn Sw(self, a: T) requires typeof T != string {
        self.n = 1
    }

    fn Sw(self, a: string) {
        self.n = 2
    }

    fn f(self, a: T) -> i32 requires typeof T != string {
        return 1
    }

    fn f(self, a: string) -> i32 {
        return 2
    }
}

class <T> Pick {
    var n: i32 = 0

    fn Pick(self, a: T, b: i32) requires typeof T != string {
        self.n = 1
    }

    fn Pick(self, a: T, b: i64) requires typeof T == string {
        self.n = 2
    }

    fn g(self, a: T, b: i32) -> i32 requires typeof T != string {
        return 1
    }

    fn g(self, a: T, b: i64) -> i32 requires typeof T == string {
        return 2
    }
}

fn main() -> i32 {
    var off     = Sw<string>("x")
    var on      = Sw<i32>("x")
    var deduced = Sw(3)
    println(
        f"{off.n} {off.f("x")} {on.n} {on.f("x")} {deduced.n} {deduced.f(4)}",
    )

    var a = Pick<string>("x", 0)
    var b = Pick("x", 0)
    var c = Pick<i32>(7, 0)
    var d = Pick(7, 0)
    println(f"{a.n} {a.g("x", 0)} {b.n} {b.g("x", 0)}")
    println(f"{c.n} {c.g(7, 0)} {d.n} {d.g(7, 0)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: 2 2 2 2 1 1
// CHECK-NEXT: 2 2 2 2
// CHECK-NEXT: 1 1 1 1
