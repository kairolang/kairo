// Braces of a struct that declares a constructor, with a value that points into a
// temporary beside one moved from a local: the temporary lives to the end of the
// statement the braces stand in, also where a value could leave the function.

import std::io::println

class Res {
    pub var n: i64
    fn Res(self, n: i64) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
        self.n = -1
    }

    @move fn Res(self, other: Self) = default
}

struct Hold {
    var m: Res        = Res(0)
    var p: *const i64
    var b: i64        = 0
    fn Hold(self, p: *const i64) {
        self.p = p
    }
}

fn view(const r: Res) -> *const i64 {
    return const &r.n
}

fn show(const s: Hold) {
    println(f"hold {s.m.n} {*s.p} {s.b}")
}

fn behind(q: i64) {
    var x = Res(q)
    show(Hold { m: x, p: view(Res(100 + q)), b: ({ if q > 7 { return } q }) })
}

fn inside(q: i64) {
    var x = Res(q)
    show(Hold { m: x, p: view(Res(({ if q > 7 { return } 200 + q }))), b: 3 })
}

fn alone(q: i64) {
    var x = Res(q)
    show(Hold { m: x, p: view(Res(100 + q)), b: 3 })
}

fn main() -> i32 {
    behind(5)
    inside(5)
    alone(5)
    return 0
}

// OUT:      hold 5 105 5
// OUT-NEXT: drop 5
// OUT-NEXT: drop 105
// OUT-NEXT: hold 5 205 3
// OUT-NEXT: drop 5
// OUT-NEXT: drop 205
// OUT-NEXT: hold 5 105 3
// OUT-NEXT: drop 5
// OUT-NEXT: drop 105

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
