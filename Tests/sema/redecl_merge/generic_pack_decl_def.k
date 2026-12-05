// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// A generic function with a type pack, declared with an unnamed pack
// parameter and defined below with a named one, is one function
// (functions-declarations.mdx, Signature matching: the names of parameters
// and of generic parameters may differ). Each call reaches the definition,
// at every arity, the empty pack included. The same holds for a pack beside
// an ordinary parameter, a const pack, and a pack method of a generic class
// defined out of line.

import std::io::println

fn <...T> many(...T) -> i32
fn <T, ...U> head(T, ...U) -> i32
fn <...T> seen(const ...T) -> i32

class <T> Box {
    var v: T
    fn Box(self, v: T) {
        self.v = v
    }

    fn <...U> count(self, ...U) -> i32
}

fn <...A> many(...xs: A) -> i32 {
    var n = 0
    for x in xs {
        n += 1
    }

    return n
}

fn <A, ...B> head(x: A, ...rest: B) -> i32 {
    var n = 1
    for r in rest {
        n += 1
    }

    return n
}

fn <...A> seen(const ...xs: A) -> i32 {
    var n = 0
    for x in xs {
        n += 1
    }

    return n * 10
}

fn <T, ...U> Box<T>::count(self, ...xs: U) -> i32 {
    var n = 0
    for x in xs {
        n += 1
    }

    return n + 100
}

fn main() {
    // CHECK: many 0 1 2 3
    println(f"many {many()} {many(1)} {many(1, 2.5)} {many(1, true, 'c')}")
    // CHECK-NEXT: head 1 3
    println(f"head {head(1)} {head(1, 2.5, false)}")
    // CHECK-NEXT: seen 20
    println(f"seen {seen(1, 2)}")
    var b = Box<i32>(1)
    // CHECK-NEXT: count 100 102
    println(f"count {b.count()} {b.count(1, 2.5)}")
}
