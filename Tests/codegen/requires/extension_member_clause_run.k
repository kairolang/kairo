// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

// The clause of a member decides where the type has it, so an instance for
// which it is false does not conform through an extension that names the
// interface

import std::io::println

interface Added { fn sum(const self) -> i32 }
interface Never { fn never(const self) -> i32 }
interface Walk { fn kids(const self) -> i32 }

class Yes {
    pub fn Yes(self) { }
    pub fn kids(const self) -> i32 { return 1 }
}

class No {
    pub fn No(self) { }
}

class <T> One { pub fn One(self) { } }
class <T> Or { pub fn Or(self) { } }

extend <T> One<T> impl Added {
    pub fn sum(const self) -> i32 requires T impl Walk { return 1 }
}

extend <T> Or<T> impl Added {
    pub fn sum(const self) -> i32 requires T impl Walk || T impl Never { return 2 }
}

fn <T> padd(const s: T) -> i32 requires T impl Added { return s.sum() }
fn <T> padd(const s: T) -> i32 requires !(T impl Added) { return 0 }
fn <T> asks(const s: T) -> i32 { eval if T impl Added { return s.sum() } else { return 0 } }

fn main() -> i32 {
    // CHECK: 1 0 1 0
    println(f"{padd(One<Yes>())} {padd(One<No>())} {asks(One<Yes>())} {asks(One<No>())}")
    // CHECK-NEXT: 2 0 2 0
    println(f"{padd(Or<Yes>())} {padd(Or<No>())} {asks(Or<Yes>())} {asks(Or<No>())}")
    return 0
}
