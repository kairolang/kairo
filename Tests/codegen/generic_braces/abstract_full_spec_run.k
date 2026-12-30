// A full specialization that cannot be built on its own, an abstract class,
// beside a primary that is an aggregate: the program compiles, and a class
// that derives the primary builds it. A control: no braces take part.

import std::io::println

class <T> P {
    pub var a: i32 = 0
    virtual fn f(self) -> i32
}

class <> P<bool> {
    pub var p: *i32
    pub var a: i32  = 0
    virtual fn f(self) -> i32
}

class Q derives P<i32> {
    override fn f(self) -> i32 {
        return self.a + 3
    }
}

fn call(p: *P<bool>) -> i32 {
    return p->f()
}

fn main() -> i32 {
    var q = Q()
    println(f"ok {q.f()}")
    return 0
}

// OUT: ok 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
