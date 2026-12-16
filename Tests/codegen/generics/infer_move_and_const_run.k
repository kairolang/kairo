// What a deduced T does to ownership and constness: a MOVE class, a string and a vector
// move into and out of a by-value T (the source is dead after), a const argument gives a
// T that is not const (the copy can be written), a const parameter passes without a copy
// of a class that counts its copies, and a by-value T copies exactly as the same
// non-generic parameter does.

class Counted {
    pub static copies: i32 = 0
    pub var v: i32
    pub fn Counted(self, v: i32) { self.v = v }
    @copy fn Counted(self, const o: Self) { self.v = o.v  Counted::copies += 1 }
}
class Mover {
    pub var items: [i32]
    pub fn Mover(self) { self.items = [] }
}

fn <T> pass(x: T) -> T = x
fn <T> peek(const x: T) -> i32 = 1
fn <T> sink(x: T) { }
fn <T> sz(x: T) -> usize = sizeof T
fn plain(x: Counted) -> Counted = x

fn main() -> i32 {
    var m = Mover()
    m.items.push(3)
    var m2 = pass(m)
    if m2.items.size() != 1 || peek(m2) != 1 { return 1 }
    sink(m2)

    var s = "abc"
    var t = pass(s)
    if t.size() != 3 { return 2 }
    var v: [i32] = [1, 2]
    var w = pass(v)
    if w.size() != 2 { return 3 }

    const c: i64 = 7
    var d = pass(c)
    d = 9
    if d != 9 || sz(c) != 8 { return 4 }

    var k = Counted(1)
    peek(k)
    if Counted::copies != 0 { return 5 }
    var e = plain(k)
    var base = Counted::copies
    var f = pass(k)
    if Counted::copies - base != base { return 6 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
