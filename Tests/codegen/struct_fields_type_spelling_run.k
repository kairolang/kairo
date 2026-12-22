// A field that `f"{v}"` prints by its address shows its type as written. The
// spelling goes out as an escaped C++ literal: one that holds a backslash
// prints in full, and one that spans lines leaves the header compilable.

import std::io::*

class <T> Box {
    pub var v: T
}

class <eval C: char> Tag {
    pub var v: i32 = 0
}

pub struct Wrap {
    var p: *Box<
        i32>
    var q: Tag<'\n'>
}

fn main() -> i32 {
    var b = Box<i32> { v: 1 }
    var w = Wrap { p: &b, q: Tag<'\n'>() }
    println(f"{w}")
    return 0
}

// CHECK: {{^}}Wrap { p: Box<{{$}}
// CHECK-NEXT: {{^}}        i32> @ 0x{{[0-9a-f]+}}, q: Tag<'\n'> @ 0x{{[0-9a-f]+}} }{{$}}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -o %t.d/a.exe
// RUN: %t.d/a.exe | %FileCheck %s
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: printf '#include "h/struct_fields_type_spelling_run.hh"\n' > %t.d/use.cc
// RUN: %clangxx -std=c++23 -fsyntax-only %t.d/use.cc
