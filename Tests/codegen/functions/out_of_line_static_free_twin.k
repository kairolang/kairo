// A static method defined out of line is its class's member only: a free
// function of the same name and signature in the same file is a separate
// function, not a redefinition.

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 34

class C {
    pub var x: i32
    pub static fn make(v: i32) -> i32
}

static fn C::make(v: i32) -> i32 {
    return v + 1
}

fn make(v: i32) -> i32 {
    return v * 10
}

fn main() -> i32 {
    return C::make(3) + make(3)
}
