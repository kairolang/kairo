// A module function that returns a struct by value and reads a private
// member of a class in the same file is befriended by its qualified name;
// the friend declaration must stay one declarator-id, not merge with the
// struct return type's name.

struct Pair {
    var a: i32
    var b: i32
}

class Conn {
    priv var fd: i32 = 3
    fn Conn(self) { }
}

module Escape {
    fn decode(c: Conn, x: i32) -> Pair {
        return Pair{ a: x + c.fd, b: 1 }
    }
}

fn main() -> i32 {
    var c = Conn()
    var p = Escape::decode(c, 2)
    if p.a != 5 { return 1 }
    if p.b != 1 { return 2 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
