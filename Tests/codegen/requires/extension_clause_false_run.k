// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s

// An instance conforms through a generic extension only where the whole
// clause holds, its value predicates included. Each line asks for one that
// conforms and one that does not

import std::io::println

interface Added { fn sum(const self) -> i32 }
interface Never { fn never(const self) -> i32 }
interface Walk { fn kids(const self) -> i32 }

class Yes {
    pub var n: i64 = 0
    pub fn Yes(self) { }
    pub fn kids(const self) -> i32 { return 1 }
}

class No {
    pub var n: i32 = 0
    pub fn No(self) { }
}

class <T> Or { pub fn Or(self) { } }
class <T> Size { pub fn Size(self) { } }
class <T> Apart { pub fn Apart(self) { } }

extend <T> Or<T> impl Added requires T impl Walk || T impl Never {
    pub fn sum(const self) -> i32 { return 1 }
}

extend <T> Size<T> impl Added requires sizeof T == 8 {
    pub fn sum(const self) -> i32 { return 2 }
}

// one extension has the member, another names the interface
extend <T> Apart<T> requires T impl Walk || T impl Never {
    pub fn sum(const self) -> i32 { return 3 }
}

extend <T> Apart<T> impl Added { }

// an extension names an interface that derives a generic one
interface <E> From { fn from(const self, const e: E) -> i32 }
interface <E> Both derives From<E> { fn more(const self) -> i32 }
interface Whole derives From<i32> { fn more(const self) -> i32 }

class <T> Open { pub fn Open(self) { } }
class <T> Fixed { pub fn Fixed(self) { } }

extend <T> Open<T> impl Both<T> requires T impl Walk || T impl Never {
    pub fn from(const self, const e: T) -> i32 { return 4 }
    pub fn more(const self) -> i32 { return 5 }
}

extend <T> Fixed<T> impl Whole requires T impl Walk || T impl Never {
    pub fn from(const self, const e: i32) -> i32 { return 6 }
    pub fn more(const self) -> i32 { return 7 }
}

fn <T, E> takes(const s: T, const e: E) -> i32 { eval if T impl From<E> { return 1 } else { return 0 } }

fn <T> padd(const s: T) -> i32 requires T impl Added { return s.sum() }
fn <T> padd(const s: T) -> i32 requires !(T impl Added) { return 0 }
fn <T> asks(const s: T) -> i32 { eval if T impl Added { return s.sum() } else { return 0 } }

fn main() -> i32 {
    // CHECK: 1 0 1 0
    println(f"{padd(Or<Yes>())} {padd(Or<No>())} {asks(Or<Yes>())} {asks(Or<No>())}")
    // CHECK-NEXT: 2 0 2 0
    println(f"{padd(Size<Yes>())} {padd(Size<No>())} {asks(Size<Yes>())} {asks(Size<No>())}")
    // CHECK-NEXT: 3 0 3 0
    println(f"{padd(Apart<Yes>())} {padd(Apart<No>())} {asks(Apart<Yes>())} {asks(Apart<No>())}")
    // CHECK-NEXT: 1 0 1 0
    println(f"{takes(Open<Yes>(), Yes())} {takes(Open<No>(), No())} {takes(Fixed<Yes>(), 1)} {takes(Fixed<No>(), 1)}")
    return 0
}
