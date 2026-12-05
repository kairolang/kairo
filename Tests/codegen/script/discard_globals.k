// A script's top-level `var _ = e` binds no name (variables.mdx, Discards),
// so any number of them are no redefinition. Each is still a top-level
// binding: its initializer runs at its line, in order with the statements
// around it, and its value is destroyed with the other deferred values at
// main's exit, last made first. `const _` and `static _` with a constant
// initializer are globals too, two of them in one file included.

import std::io::println

class Widget {
    pub var id: i32
    pub fn Widget(self, id: i32) { self.id = id; println(f"make {id}") }
    @move fn Widget(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) { if self.id != 0 { println(f"drop {self.id}") } }
}

fn num(i: i32) -> i32 {
    println(f"num {i}")
    return i
}

var _ = Widget(1)
println("one")
var _ = Widget(2)
var _ = num(3)
println("three")
var _ = Widget(4)
const _: i32 = 5
static _: i32 = 6
println("end")

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT:      make 1
// OUT-NEXT: one
// OUT-NEXT: make 2
// OUT-NEXT: num 3
// OUT-NEXT: three
// OUT-NEXT: make 4
// OUT-NEXT: end
// OUT-NEXT: drop 4
// OUT-NEXT: drop 2
// OUT-NEXT: drop 1
// OUT-NOT:  {{.}}
