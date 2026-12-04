// A partial specialization whose pattern passes one of its own value
// parameters in the primary's value slot: `<eval M: usize, P> E<M, *P>`.
// The value parameter stands in that slot as a type parameter stands in a
// type slot, binds to the instance's value, and is readable in the body.
// An instance whose type slot is not a pointer takes the primary.
class <eval N: usize, T> E {
    pub fn E(self) { }
    pub fn v(self) -> usize {
        return 1000 + N
    }
}

class <eval M: usize, P> E<M, *P> {
    pub fn E(self) { }
    pub fn v(self) -> usize {
        return M
    }
}

// The value parameter in the last slot, after a fixed type.
class <eval K: usize> E<K, bool> {
    pub fn E(self) { }
    pub fn v(self) -> usize {
        return 500 + K
    }
}

// A value slot of a pattern also takes an `eval` constant and a plain
// enum's variant, read as their values the way an argument at a use is.
eval CAP: usize = 4

enum Mode derives u8 { A, B }

class <eval N: usize, T> F {
    pub fn F(self) { }
    pub fn v(self) -> usize {
        return 1000 + N
    }
}

class <P> F<CAP, *P> {
    pub fn F(self) { }
    pub fn v(self) -> usize {
        return 40
    }
}

class <eval K: Mode, T> G {
    pub fn G(self) { }
    pub fn v(self) -> i32 {
        return 9
    }
}

class <P> G<Mode::B, *P> {
    pub fn G(self) { }
    pub fn v(self) -> i32 {
        return 2
    }
}

fn main() -> i32 {
    var a = E<3, *i32>()
    var b = E<7, *u8>()
    var c = E<4, i32>()
    var d = E<2, bool>()
    var f = F<4, *i32>()
    var f5 = F<5, *i32>()
    var g = G<Mode::B, *u8>()
    var h = G<Mode::A, *u8>()
    if a.v() != 3 {
        return 1
    }

    if b.v() != 7 {
        return 2
    }

    if c.v() != 1004 {
        return 3
    }

    if d.v() != 502 {
        return 4
    }

    if f.v() != 40 {
        return 5
    }

    if f5.v() != 1005 {
        return 6
    }

    if g.v() != 2 {
        return 7
    }

    if h.v() != 9 {
        return 8
    }

    return 0
}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
