// A fixed array as the argument of a user generic: the class is
// instantiated whole (a by-value getter and setter nobody calls included),
// built from a list literal or default-initialized, and its field is
// indexed, written, addressed, iterated and passed to a const array
// parameter. A nested array argument and a generic value parameter's
// extent take the same path.

import std::io

struct <T> Box { var x: T }

class <T> MyType {
    var x: T
    fn get(const self) -> T { return self.x }
    fn set(self, v: T) { self.x = v }
    fn peek(self) -> *T { return &self.x }
}

struct <T, eval N: usize> Row { var cells: [T; N] }

fn sum(const a: [i32; 2]) -> i32 { return a[0] + a[1] }

fn main() -> i32 {
    var b = Box<[i32; 2]> { x: [1, 2] }
    b.x[0] = 5
    var m: MyType<[i32; 2]>
    m.x[1] = 7
    var *p = m.peek()
    (*p)[0] = 3
    var q: *[i32; 2] = &b.x
    var s = 0
    for var e in b.x { s += e }
    io::println(f"box {b.x[0]} {b.x[1]} sum {sum(b.x)} for {s} ptr {(*q)[1]} size {b.x.size()}")
    io::println(f"my {m.x[0]} {m.x[1]}")
    var g = Box<[[i32; 2]; 3]> { x: [[1, 2], [3, 4], [5, 6]] }
    g.x[2][0] = 9
    io::println(f"nested {g.x[1][1]} {g.x[2][0]} {sum(g.x[0])}")
    var r = Row<[i32; 2], 2> { cells: [[1, 1], [2, 3]] }
    io::println(f"row {r.cells[1][1]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      box 5 2 sum 7 for 7 ptr 2 size 2
// CHECK-NEXT: my 3 7
// CHECK-NEXT: nested 4 9 3
// CHECK-NEXT: row 3
