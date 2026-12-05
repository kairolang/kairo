// A partial specialization whose pattern holds a tuple: flat, behind a
// pointer, as a vector's element and nested in another tuple. Each pattern
// names a builtin record, declared in a file ranked after this one, so the
// partial's own declaration must still come after that record's. Every
// instance reports which declaration it took: the partial for an argument
// that fits its pattern, the primary for one that does not.
import std::io::println

class <T> Box {
    static fn tag() -> i32 {
        return 0
    }
}

class <T> Box<(T, i32)> {
    static fn tag() -> i32 {
        return 1
    }
}

class <T> Box<*(T, i32)> {
    static fn tag() -> i32 {
        return 2
    }
}

class <T, U> Box<[(T, U)]> {
    static fn tag() -> i32 {
        return 3
    }
}

class <T, U> Box<(T, (U, i32))> {
    static fn tag() -> i32 {
        return 4
    }
}

fn main() -> i32 {
    println(
        f"flat {Box<(i32, i32)>::tag()} {Box<(u8, i32)>::tag()} {Box<(i32, u8)>::tag()}",
    )

    println(f"pointer {Box<*(u8, i32)>::tag()} {Box<*(u8, u8)>::tag()}")
    println(f"vector {Box<[(u8, bool)]>::tag()} {Box<[i32]>::tag()}")
    println(
        f"nested {Box<(u8, (bool, i32))>::tag()} {Box<(u8, (bool, u8))>::tag()}",
    )

    return 0
}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: flat 1 1 0
// CHECK-NEXT: pointer 2 0
// CHECK-NEXT: vector 3 0
// CHECK-NEXT: nested 4 0
