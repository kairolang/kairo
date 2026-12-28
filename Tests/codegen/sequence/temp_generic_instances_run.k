// One generic body passes two temporaries by value, at a type that moves, a
// type that copies, a string and a number.
// Each value is destroyed once and no object is left alive: only the instance
// knows whether the move out of the local that holds the first temporary ends
// it.

import std::io::println

var live:   i32 = 0 // objects built and not destroyed
var ended:  i32 = 0 // destructors run on an object that holds a value
var shells: i32 = 0 // destructors run on a moved-from object

/// Its moved-from object needs no destructor.
class Moves {
    var n: i32
    fn Moves(self, n: i32) {
        self.n = n
        live += 1
    }

    @move fn Moves(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n == 0 {
            shells += 1
        } else {
            ended += 1
            live -= 1
        }
    }
}

/// Every object of it is destroyed, one it was copied from included.
class Copies {
    var n: i32
    fn Copies(self, n: i32) {
        self.n = n
        live += 1
    }

    @copy fn Copies(self, const other: Self) {
        self.n = other.n
        live += 1
    }

    fn op finally(self) {
        live -= 1
    }
}

/// Reads both.
fn <T> reads(a: T, b: T, f: fn(*const T) -> i32) -> i32 {
    return f(&a) * 10 + f(&b)
}

/// Moves the first one on.
fn <T> takes(a: T, b: T, f: fn(*const T) -> i32) -> i32 {
    var k = a
    return f(&k) * 10 + f(&b)
}

fn <T> read_two(make: fn(i32) -> T, f: fn(*const T) -> i32) -> i32 {
    return reads(make(1), make(2), f)
}

fn <T> take_two(make: fn(i32) -> T, f: fn(*const T) -> i32) -> i32 {
    return takes(make(1), make(2), f)
}

struct <T> Two {
    var a: T
    var b: T
}

/// The field written first is declared last, so both are bound ahead.
fn <T> swap_two(make: fn(i32) -> T, f: fn(*const T) -> i32) -> i32 {
    var t = Two<T> { b: make(1), a: make(2) }
    return f(&t.b) * 10 + f(&t.a)
}

fn moves(n: i32) -> Moves {
    return Moves(n)
}

fn moves_n(m: *const Moves) -> i32 {
    return m->n
}

fn copies(n: i32) -> Copies {
    return Copies(n)
}

fn copies_n(c: *const Copies) -> i32 {
    return c->n
}

/// Long enough for a buffer of its own.
fn text(n: i32) -> string {
    return f"{n} is the number this heap string starts with"
}

fn text_n(s: *const string) -> i32 {
    return if (*s == text(1)) => 1 else => if (*s == text(2)) => 2 else => 0
}

fn number(n: i32) -> i32 {
    return n
}

fn number_n(n: *const i32) -> i32 {
    return *n
}

fn ck(got: i32, want_ended: i32, code: i32) -> i32 {
    var ok = got == 12 && ended == want_ended && shells == 0 && live == 0
    if !ok {
        println(
            f"case {code}: got {got}, ended {ended}, shells {shells}, live {live}",
        )
    }

    live   = 0
    ended  = 0
    shells = 0
    return if (ok) => 0 else => 1
}

fn main() -> i32 {
    var r = 0
    var c = read_two(copies, copies_n)
    r += ck(c, 0, 3)
    var d = read_two(text, text_n)
    r += ck(d, 0, 4)
    var e = read_two(number, number_n)
    r += ck(e, 0, 5)

    var g = take_two(copies, copies_n)
    r += ck(g, 0, 7)
    var h = take_two(text, text_n)
    r += ck(h, 0, 8)


    var l = swap_two(copies, copies_n)
    r += ck(l, 0, 12)
    var m = swap_two(text, text_n)
    r += ck(m, 0, 13)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
