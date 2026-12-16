// A length or a generic value argument that calls an eval fn is the value the
// fn gives: `[i32; three()]` is `[i32; 3]` and `count<three()>` is `count<3>`,
// one type and one instance. One the walk cannot compute (a size the backend
// decides) keeps its form and still compiles.
import std::io

eval fn three() -> usize = 3
eval fn twice(x: usize) -> usize { return x * 2 }
eval fn sz() -> usize { return sizeof i64 }
eval K = twice(2)

class <eval N: usize> B {
    fn B(self) { }
    fn n(const self) -> usize { return N }
}

fn take3(const b: B<3>) -> usize { return b.n() }
fn first(const a: [i32; 3]) -> i32 { return a[0] }
fn last4(const a: [i32; 4]) -> i32 { return a[3] }
fn <eval N: usize> rows(const a: [i32; twice(N)]) -> i32 { return a[0] }

fn <eval N: usize> count() -> i32 {
    static n: i32 = 0
    n += 1
    return n
}

fn main() -> i32 {
    var a: [i32; three()] = [7, 8, 9]
    var c: [i32; K]       = [1, 2, 3, 4]
    var s: [u8; sz()]
    var b = B<three()>()
    var k = B<K>()
    var x = count<three()>()
    var y = count<3>()
    var z = count<twice(1) + 1>()
    io::println(f"{first(a)} {last4(c)} {take3(b)} {k.n()} {x} {y} {z} {rows<2>(c)} {s.size()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 7 4 3 4 1 2 3 1 8
