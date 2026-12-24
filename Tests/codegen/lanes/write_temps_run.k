// A temporary beside a write to a lane, a mask lane or a bit-field whose value
// is read lives to the end of the statement, after the call that takes the
// value. A panic on the right of a split write ends them then.

import std::io::println

type I4 = __builtin_i32x4
type M4 = __builtin_m32x4

struct Narrow {
    @fieldwidth(8) var f: i32
}

class Noisy {
    pub var n: i32

    pub fn Noisy(self, n: i32) {
        self.n = n
    }

    @copy
    fn Noisy(self, const o: Noisy) = delete

    pub fn op finally(self) {
        println(f"end {self.n}")
    }

    pub fn get(const self) -> i32 {
        println(f"get {self.n}")
        return self.n
    }

    pub fn ok(const self) -> bool {
        println(f"ok {self.n}")
        return true
    }

    pub fn bad(const self) panic -> i32 {
        println(f"bad {self.n}")
        panic Bad { n: self.n }
    }
}

struct Bad {
    var n: i32
}

fn split_panics() panic {
    var v: I4 = [1, 2, 3, 4]
    (v[1] = Noisy(9).get()) += Noisy(10).bad()
}

fn id(n: i32) -> i32 {
    println("id")
    return n
}

fn ib(n: bool) -> bool {
    println("ib")
    return n
}

fn main() -> i32 {
    var v: I4 = [1, 2, 3, 4]
    var m: M4 = [false, false, false, false]
    var s     = Narrow { f: 9 }

    // CHECK: get 4
    // CHECK-NEXT: id
    // CHECK-NEXT: end 4
    var a = id(v[1] += Noisy(4).get())

    // CHECK-NEXT: ok 1
    // CHECK-NEXT: ib
    // CHECK-NEXT: end 1
    var b = ib(m[1] = Noisy(1).ok())

    // CHECK-NEXT: get 3
    // CHECK-NEXT: id
    // CHECK-NEXT: end 3
    var c = id(s.f /= Noisy(3).get())

    // CHECK-NEXT: 6 true 3
    println(f"{a} {b} {c}")

    var rows: [I4; 2] = [[1, 2, 3, 4], [5, 6, 7, 8]]
    // CHECK-NEXT: get 5
    // CHECK-NEXT: id
    // CHECK-NEXT: end 5
    // CHECK-NEXT: 5 5
    var d = id((rows[0][2] = 9) = Noisy(5).get())
    println(f"{d} {rows[0][2]}")

    // CHECK-NEXT: get 9
    // CHECK-NEXT: bad 10
    // CHECK-NEXT: end 10
    // CHECK-NEXT: end 9
    // CHECK-NEXT: caught 10
    try {
        split_panics()
    } catch e: Bad {
        println(f"caught {e.n}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.O0.exe
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
