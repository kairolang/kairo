// A record without code tied to its address crosses an 'ffi "c"' call as its
// bytes, as a parameter, as the result, and through a function pointer that C
// calls (record_by_value.c): a plain class, one whose constructor and
// destructor are '= default', a struct too large for registers, and a
// '@relocatable' class, which the side that receives it ends.

import std::io::println

static ended: i32 = 0

class Plain { pub var a: i32 = 0 }

class Defaulted {
    pub var a: i32 = 0
    fn Defaulted(self) { }
    @move fn Defaulted(self, other: Self) = default
    fn op finally(self) = default
}

struct Large { var a: i64; var b: i64; var c: i64; var d: i64 }

@relocatable
class Rel {
    pub var a: i32 = 0
    @move fn Rel(self, other: Self) { self.a = other.a; other.a = 0 }
    fn Rel(self, a: i32) { self.a = a }
    fn op finally(self) {
        if self.a != 0 {
            ended += 1
        }
    }
}

ffi "c" fn plain_twice(v: Plain) -> Plain
ffi "c" fn defaulted_value(v: Defaulted) -> i32
ffi "c" fn large_turned(v: Large) -> Large
ffi "c" fn rel_value(v: Rel) -> i32
ffi "c" fn rel_made(a: i32) -> Rel
ffi "c" fn rel_through(f: unsafe fn(Rel) -> i32, a: i32) -> i32

fn seen(v: Rel) -> i32 { return v.a + 1 }

fn main() -> i32 {
    var p = Plain {}
    p.a   = 21
    println(f"plain {plain_twice(p).a} {p.a}")

    var d = Defaulted()
    d.a   = 7
    println(f"defaulted {defaulted_value(d)}")

    var l = large_turned(Large { a: 1, b: 2, c: 3, d: 4 })
    println(f"large {l.a} {l.b} {l.c} {l.d}")

    // the C function has the value, and ends nothing
    println(f"rel {rel_value(Rel(5))} ended {ended}")
    {
        var r = rel_made(9)
        println(f"made {r.a} ended {ended}")
    }

    println(f"left {ended}")
    println(f"through {rel_through(seen, 30)} ended {ended}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s %S/record_by_value.c -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      plain 42 21
// CHECK-NEXT: defaulted 7
// CHECK-NEXT: large 4 3 2 1
// CHECK-NEXT: rel 5 ended 0
// CHECK-NEXT: made 9 ended 0
// CHECK-NEXT: left 1
// CHECK-NEXT: through 31 ended 2
