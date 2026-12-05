// A cast to the operand's own type (`v as [i32]` on a `[i32]`, SC031W) converts
// nothing: it is the operand, so `var w = v as [i32]` is `var w = v`. A
// move-only value moves (moves.mdx), into a local, into a by-value parameter
// and out of a function, with the moves its twin without the cast makes (none
// on the return, which is the returned local itself). A copyable value is
// copied and the source keeps its own.

import std::io

class M {
    pub var v: i32 = 0
    fn M(self, v: i32) { self.v = v }
    @move fn M(self, other: Self) {
        self.v  = other.v
        other.v = -1
        io::println(f"move {self.v}")
    }
}

class C {
    pub var v: i32 = 0
    fn C(self, v: i32) { self.v = v }
}

fn take(m: M) -> i32 { return m.v }

fn give(v: i32) -> M {
    var m = M(v)
    return m as M
}

fn main() -> i32 {
    var v: [i32] = [1, 2, 3]
    var w = v as [i32]
    io::println(f"vector {w.size()} {w[2]}")

    var s: string = "text"
    var t = s as string
    io::println(f"string {t}")

    var m = M(1)
    var n = m as M
    io::println(f"local {n.v}")

    var p = M(2)
    io::println(f"arg {take(p as M)}")

    io::println(f"return {give(3).v}")

    var c = C(5)
    var d = c as C
    d.v = 6
    io::println(f"copy {d.v} {c.v}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: vector 3 3
// CHECK-NEXT: string text
// CHECK-NEXT: move 1
// CHECK-NEXT: local 1
// CHECK-NEXT: move 2
// CHECK-NEXT: arg 2
// CHECK-NEXT: return 3
// CHECK-NEXT: copy 6 5
