// An extension of an imported C++ class formats a hole in a generic body as
// the concrete hole does: `repr()` on an instance of a C++ class template,
// `op as` to string on a C++ typedef of one, and `repr()` on an instance of a
// Kairo generic record. Each line prints the concrete hole, then the generic
// one.

ffi "c++" import "string"
ffi "c++" import "vector"

import std::io::*

extend cxx::std::string {
    pub fn op as(const self) -> string {
        var out = string()
        for var i: usize = 0; i < self.size(); ++i {
            out.push((self.at(i) as u8) as char)
        }

        return out
    }
}

extend cxx::std::vector<i32> {
    pub fn repr(const self) -> string {
        return f"vec{self.size()}"
    }
}

struct <T> Box {
    var v: T
}

extend Box<i32> {
    pub fn repr(const self) -> string {
        return f"box{self.v}"
    }
}

fn <T> show(x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var s = cxx::std::string("abc")
    var v = cxx::std::vector<i32>()
    v.push_back(1)
    v.push_back(2)
    var b = Box<i32> { v: 7 }
    println(f"cxx typedef op as: {s} {show(s)}")
    println(f"cxx template repr: {v} {show(v)}")
    println(f"kairo instance repr: {b} {show(b)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      cxx typedef op as: abc abc
// CHECK-NEXT: cxx template repr: vec2 vec2
// CHECK-NEXT: kairo instance repr: box7 box7
