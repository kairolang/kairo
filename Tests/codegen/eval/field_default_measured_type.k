// A struct's default measures the type its own scope names, also where the
// value is built in a class with another type of that name.
class <eval P: S> Held {
    pub fn Held(self) { }
    pub fn v(const self) -> usize {
        return P.v
    }
}

class H {
    type Two = i64
    fn H(self) { }
    fn m(const self) -> usize {
        return Held<S { }>().v()
    }
}

fn main() -> i32 {
    var s = S { }
    return (H().m() * 10 + s.v) as i32
}

struct S {
    pub var v: usize = sizeof Two
}

struct Two {
    pub var a: u8
    pub var b: u8
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 22
