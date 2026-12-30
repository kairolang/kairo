// A tuple constant with no written type is a constant wherever its parts are
// read: a value argument, an array length in a local, a field or a global, a
// nested tuple, an array of tuples and a tuple an `eval fn` computes a part of.

import std::io

eval PAIR = (3, 4)
eval NEST = ((1, 2), 5)
eval LIST = [(1, 2), (6, 7)]
eval fn three() -> i32 { return 3 }
eval MADE = (three(), 8)
eval SMALL: u8 = 2
eval MIXED = (SMALL, true)

class <eval N: i32> Buf {
    var a: i32 = 0
    fn n(self) -> i32 { return N }
}

class <eval N: u8> Byte {
    var a: i32 = 0
    fn n(self) -> i32 { return N }
}

struct S { var d: [i32; PAIR.0] }

var g: [i32; PAIR.1]

fn main() -> i32 {
    var b: Buf<PAIR.0> = Buf<3>()
    var c = Buf<NEST.0.1>()
    var d = Buf<NEST.1>()
    var e = Buf<LIST[1].1>()
    var f = Buf<MADE.0>()
    var h = Byte<MIXED.0>()
    var a: [i32; PAIR.0] = [1, 2, 3]
    var x: [i32; NEST.0.1] = [4, 5]
    eval assert sizeof a == 12
    io::println(f"{b.n()} {c.n()} {d.n()} {e.n()} {f.n()} {h.n()}")
    io::println(f"{sizeof S} {sizeof g} {a[2]} {x[1]} {g[0]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 3 2 5 7 3 2
// CHECK-NEXT: 12 16 3 5 0
