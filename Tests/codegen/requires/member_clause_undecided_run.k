// A member whose clause cannot be decided during type checking stays a
// candidate, beside one whose clause is false and so is not.

import std::io::println

eval fn allowed() -> bool {
    return true
}

class <T> Pick {
    fn Pick(self) { }
    fn g(self, a: T, b: i32) -> i32 requires typeof T != string {
        return 1
    }

    fn g(self, a: T, b: i64) -> i32 requires allowed() {
        return 2
    }
}

fn main() -> i32 {
    var p = Pick<string>()
    println(f"{p.g("x", 0)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: 2
