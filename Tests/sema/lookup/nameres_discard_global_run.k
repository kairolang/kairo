// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// In a program with `fn main`, a file-scope `var _ = e` binds no name
// either (variables.mdx, Discards): two of them are no redefinition. Each
// is a global, so its initializer runs before main, in source order.

import std::io::println

fn num(i: i32) -> i32 {
    println(f"num {i}")
    return i
}

var _ = num(1)
var _ = num(2)
const _ = num(3)

fn main() -> i32 {
    println("main")
    return 0
}

// CHECK:      num 1
// CHECK-NEXT: num 2
// CHECK-NEXT: num 3
// CHECK-NEXT: main
