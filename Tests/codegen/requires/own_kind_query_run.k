// A program's own function that has the name of a type query of the library is
// not that query: a clause that calls it holds as the function answers.

import std::io::println

eval fn <T> __builtin_is_integral() -> bool {
    return sizeof T == 8
}

class <T> Meter {
    pub fn Meter(self) { }

    pub fn wide(const self) -> i32
        requires __builtin_is_integral<T>() {
        return 1
    }
}

fn main() -> i32 {
    println(f"{Meter<f64>().wide()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 1
