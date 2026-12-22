// A brace list over a type imports the members it names, as the single path
// `import a::Col::Red` does: enum cases, renamed with `as`, and a class's
// static function.

import std::io::println
import a::Col::{Red, Green as G}
import a::Box::{make}
import a::inner::Deep::{High}

fn main() -> i32 {
    var r = Red
    var g = G
    var h = High
    println(f"{r as i32} {g as i32} {h as i32} {make()}")
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/inputs -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 0 1 1 3
