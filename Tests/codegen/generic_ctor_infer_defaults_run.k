// What no argument of a construction gives takes the default a written list
// that stops before it has: a value, a type, a default over an earlier
// parameter that a generic body leaves open.
class <T, eval N: usize = 4> Buf {
    pub var v: T
    pub fn Buf(self, v: T) {
        self.v = v
    }

    pub fn len(const self) -> i32 {
        return N as i32
    }
}

class <eval N: usize = 3> Only {
    pub fn Only(self) { }
    pub fn len(const self) -> i32 {
        return N as i32
    }
}

class <T, eval N: usize = sizeof T> Sized {
    pub fn Sized(self, v: T) { }
    pub fn len(const self) -> i32 {
        return N as i32
    }
}

class <T, U = T> Two {
    pub var t: T
    pub fn Two(self, t: T) {
        self.t = t
    }

    pub fn width(const self) -> i32 {
        return sizeof U as i32
    }
}

fn <X> twice(x: X) -> Two<X> {
    return Two(x)
}

fn main() -> i32 {
    var a: Buf<bool, 4>  = Buf(true)
    var b: Only<3>       = Only()
    var c: Sized<i64, 8> = Sized(1 as i64)
    var d: Two<i32, i32> = twice(5)
    return a.len() * 40 + b.len() * 10 + c.len() + d.width() + d.t // 160 + 30 + 8 + 4 + 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 207
