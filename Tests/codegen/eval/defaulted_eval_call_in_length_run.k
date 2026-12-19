// An eval fn called without its defaulted parameter inside an array length, a
// repeat count, a generic value argument or a sizeof extent gets its default,
// as a written call does; an explicit argument still wins.
import std::io

eval fn two(n: usize = 2) -> usize { return n }
eval fn add(a: usize, b: usize = 1) -> usize { return a + b }

class <eval N: usize> B {
    fn B(self) { }
    fn n(const self) -> usize { return N }
}

fn main() -> i32 {
    var a: [u8; two()]
    var b = [7u8; two()]
    var c = B<two()>()
    var d: [u8; two(5)]
    var e: [u8; add(3)]
    var f: [u8; add(3, 4)]
    io::println(f"{a.size()} {b.size()} {c.n()} {d.size()} {e.size()} {f.size()} {sizeof [u8; two()]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --error-format=basic
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 2 2 2 5 4 7 2
