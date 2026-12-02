// RUN: rm -f %t.exe
// RUN: %kairo %s -A SC060W -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// `var _ = e` / `const _ = e` binds no name (variables.mdx, Discards), so
// two or three of them in one scope are no redefinition, and one beside a
// `_` in a destructuring or a `for` is fine too. The value is still kept
// until its scope ends, like any local: each Guard below drops at the end
// of its block, last made first.

import std::io::println

class Guard {
    var id: i32
    fn Guard(self, i: i32) { self.id = i }
    fn op finally(self) { println(f"drop {self.id}") }
}

fn make(i: i32) -> Guard { return Guard(i) }
fn num(i: i32) -> i32 { return i }

fn two() {
    var _ = make(1)
    var _ = make(2)
    println("two")
}

fn three() -> i32 {
    var _ = num(1)
    var _ = num(2)
    const _ = num(3)
    var (x, _) = (4, 5)
    var _ = num(6)
    for _ in 0..2 {
        var _ = num(7)
        var _ = num(8)
    }
    {
        var _ = make(9)
    }
    return x
}

fn main() -> i32 {
    two()
    println(f"three {three()}")
    return 0
}

// CHECK:      two
// CHECK-NEXT: drop 2
// CHECK-NEXT: drop 1
// CHECK-NEXT: drop 9
// CHECK-NEXT: three 4
