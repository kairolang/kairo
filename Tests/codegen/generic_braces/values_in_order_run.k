// Values with an effect in braces of a generic body, written in another order than the
// fields: each runs once, in the order written, whichever type its field has in the
// instance. So does one that is a whole choice or an element of a list.

import std::io::println

struct Alone { var a: i64; var b: f64; var c: [i64; 2]; var d: i32 }
struct <T> Rec { var a: i32; var b: i32; var c: [i32; 2]; var d: i32; var v: T }
struct <T> Rec<*T> { var v: *T; var d: i32; var c: [i64; 2]; var b: f64; var a: i64 }

fn tell(const name: string, n: i32) -> i32 {
    println(name)
    return n
}

fn <T> same(t: T) -> T {
    return t
}

fn lone(n: i32) -> Alone {
    return Alone {
        d: tell("d", 4),
        b: tell("b", n) / (if n > 3 => 2 else => 4),
        c: [tell("c0", n) + (if n > 3 => 2147483647 else => 1), tell("c1", 2)],
        a: if tell("test", n) > 3 => tell("a", n) + (if n > 4 => 2147483647 else => 1)
           else => same(3),
    }
}

fn <T> braces(t: T, n: i32) -> Rec<T> {
    return Rec<T> {
        d: tell("d", 4),
        b: tell("b", n) / (if n > 3 => 2 else => 4),
        c: [tell("c0", n) + (if n > 3 => 2147483647 else => 1), tell("c1", 2)],
        v: t,
        a: if tell("test", n) > 3 => tell("a", n) + (if n > 4 => 2147483647 else => 1)
           else => same(3),
    }
}

fn main() -> i32 {
    var y: i32 = 3
    var l      = lone(5)
    println(f"alone {l.a} {l.b} {l.c[0]} {l.c[1]} {l.d}")
    var r = braces(&y, 5)
    println(f"generic {r.a} {r.b} {r.c[0]} {r.c[1]} {r.d}")
    var s = braces(y, 1)
    println(f"first {s.a} {s.b} {s.c[0]} {s.c[1]} {s.d}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      d
// OUT-NEXT: b
// OUT-NEXT: c0
// OUT-NEXT: c1
// OUT-NEXT: test
// OUT-NEXT: a
// OUT-NEXT: alone 2147483652 2.5 2147483652 2 4
// OUT-NEXT: d
// OUT-NEXT: b
// OUT-NEXT: c0
// OUT-NEXT: c1
// OUT-NEXT: test
// OUT-NEXT: a
// OUT-NEXT: generic 2147483652 2.5 2147483652 2 4
// OUT-NEXT: d
// OUT-NEXT: b
// OUT-NEXT: c0
// OUT-NEXT: c1
// OUT-NEXT: test
// OUT-NEXT: first 3 0 2 2 4
