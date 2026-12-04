// A pack bounded by a builtin interface takes primitives whose conformance
// comes from a library extension (`i32`, `f64`, `char`, `bool` impl
// ToString), each element through its own witness, with no single-parameter
// call in the file to have made that witness live. A user class in the same
// pack goes through its own member.
import std::io

fn <...T impl ToString> many(...args: T) {
    for a in args {
        io::println(a as string)
    }
}

class Tag {
    pub fn Tag(self) { }
    pub fn op as(const self) -> string = "tag"
}

fn main() {
    many(1, 2.5, 'c')
    many(true, Tag(), -7 as i64)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      1
// CHECK-NEXT: 2.5
// CHECK-NEXT: c
// CHECK-NEXT: true
// CHECK-NEXT: tag
// CHECK-NEXT: -7
