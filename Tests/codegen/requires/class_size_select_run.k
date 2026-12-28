// A `sizeof` predicate on a class picks between two opposite clauses, of
// free overloads and of extension blocks, and a `copy` in a block whose
// clause is false leaves the implicit one.

import std::io::println

class Big {
    pub var a: i64 = 1
    pub var b: i64 = 2

    pub fn Big(self) {}
}

struct Small {
    var a: i32
}

fn <T> w(const x: T) -> i32 requires sizeof T <= 4 {
    return 10
}

fn <T> w(const x: T) -> i32 requires sizeof T > 4 {
    return 20
}

struct <T> Box {
    var v: T
}

extend <T> Box<T> requires sizeof T <= 4 {
    pub fn name(const self) -> string {
        return "small"
    }
}

extend <T> Box<T> requires sizeof T > 4 {
    pub fn name(const self) -> string {
        return "big"
    }
}

struct <T> Cp {
    var v: T
}

extend <T> Cp<T> requires sizeof T > 100 {
    pub fn copy(const self) -> Cp<T> {
        println("wide copy")
        return Cp<T> { v: self.v }
    }
}

fn <T impl Copyable> dup(const x: T) -> T {
    return x.copy()
}

fn main() -> i32 {
    var b = Big()
    var s = Small { a: 1 }
    println(w(b) as string)
    println(w(s) as string)
    println(Box<Big> { v: Big() }.name())
    println(Box<Small> { v: s }.name())
    println(dup(Cp<Small> { v: Small { a: 6 } }).v.a as string)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
// CHECK: 20
// CHECK-NEXT: 10
// CHECK-NEXT: big
// CHECK-NEXT: small
// CHECK-NEXT: 6
