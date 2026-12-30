// A method or an operator that writes `self` works on a copy where the language
// copies the receiver: a temporary (a lane or a bit-field of one, an `if` with a
// temporary arm) and `+` answered by `op +=`. A lane or bit-field of a
// variable keeps its value.

ffi "c++" import "receiver_copy_run.hh"

import std::io::println

type I4 = __builtin_i32x4

struct Box {
    var n: i32
}

struct Narrow {
    @fieldwidth(8) var f: i32
}

extend i32 {
    fn op += (self, o: Box) {
        self += o.n
    }

    fn next(self) -> i32 {
        self += 1
        return self
    }
}

fn four() -> I4 {
    return [1, 2, 3, 4]
}

fn narrow() -> Narrow {
    return Narrow { f: 5 }
}

fn one() -> i32 {
    return 1
}

fn main() -> i32 {
    var v: I4 = [1, 2, 3, 4]
    var s     = Narrow { f: 1 }
    var h     = Bits()
    var b     = Box { n: 10 }

    // CHECK: derived 11 11 11 1 1 1
    println(f"derived {v[0] + b} {s.f + b} {h.a + b} {v[0]} {s.f} {h.a}")

    var c = v[0] == 1

    // CHECK-NEXT: mixed 2 1
    println(f"mixed {(if c => v[0] else => 5).next()} {v[0]}")

    // CHECK-NEXT: lanes 2 3 5
    println(f"lanes {four()[0].next()} {four()[1].next()} {(v + v)[1].next()}")

    // CHECK-NEXT: fields 6 2 2 2
    println(
        f"fields {narrow().f.next()} {Bits().a.next()} {Holder().inn.a.next()} {one().next()}",
    )

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -I %S -O0 -o %t.O0.exe
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -I %S -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
