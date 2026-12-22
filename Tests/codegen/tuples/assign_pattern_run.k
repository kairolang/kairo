// `(a, b) = e` puts every part of `e` in place before the first place is
// written, then assigns the places in order: swaps, a call's parts, nested
// tuples, `_`, literals that take the place's type, subscripts, fields,
// pointers, bit-fields, a constructor's fields, and an owned value's moves and
// destructors.

var trace: i64 = 0

fn note(d: i64) { trace = trace * 10 + d }
fn val(d: i32) -> i32 { note(d); return d }
fn at(i: usize) -> usize { note(i as i64); return i }

class Owned {
    pub var id: i64
    pub fn Owned(self, id: i64) { self.id = id }
    @move fn Owned(self, other: Self) { self.id = other.id; other.id = 0 }
    fn op finally(self) {
        if self.id != 0 { note(self.id) }
    }
}

class Holder {
    pub var first:  Owned
    pub var second: i32

    pub fn Holder(self, id: i64) {
        (self.first, self.second) = (Owned(id), 4)
    }

    fn flip(self, const other: i32) -> i32 {
        var x = other
        (self.second, x) = (x, self.second)
        return x
    }
}

struct Bits {
    @fieldwidth(3) var a: u8
    @fieldwidth(4) var b: u8
}

fn <T> swap_through(a: *T, b: *T) {
    (*a, *b) = (*b, *a)
}

fn pair() -> (i32, i32) { return (1, 2) }
fn nest() -> ((i32, i32), i32) { return ((3, 4), 5) }

fn places() -> i32 {
    var a: i32 = 10
    var b: i32 = 20
    (a, b) = (b, a)
    if a != 20 || b != 10 { return 1 }

    (a, b) = pair()
    if a != 1 || b != 2 { return 2 }

    var c: i32 = 0
    ((a, b), c) = nest()
    if a != 3 || b != 4 || c != 5 { return 3 }

    ((a, b), c) = ((b, c), a)
    if a != 4 || b != 5 || c != 3 { return 4 }

    var t = (7, 8)
    (t.1, t.0) = t
    if t.0 != 8 || t.1 != 7 { return 5 }

    (a, _) = pair()
    (_, b) = pair()
    if a != 1 || b != 2 { return 6 }

    var small: u8 = 0
    var size:  usize = 0
    (small, size) = (200, 1 << 4)
    if small != 200 || size != 16 { return 7 }

    var x: i32 = 1
    var y: i32 = 2
    swap_through(&x, &y)
    if x != 2 || y != 1 { return 8 }

    var bits = Bits()
    (bits.a, bits.b) = (5, 9)
    (bits.b, bits.a) = (bits.a, bits.b)
    if bits.a != 1 || bits.b != 5 { return 9 }

    var m: {string: i32} = {}
    (m["a"], m["b"]) = (1, 2)
    if m["a"] != 1 || m["b"] != 2 { return 10 }

    var p: *i32? = null
    (p, c) = (&x, 6)
    if *p != 2 { return 11 }

    // the assignment narrows a nullable place as `=` does
    var from: i32? = 7
    var first: i32? = null
    var second: i32? = null
    (first, second) = (from, 8)
    var sum: i32 = first + second
    if sum != 15 { return 12 }

    var list: [u8] = [1]
    (list, c) = ([2, 3], 4)
    if list[1] != 3 || c != 4 { return 13 }

    for var k = 0; k < 2; ++k {
        match k {
            case 0 {
                (x, y) = (y, x)
            }
            default {
                (x, y) = (y, x)
            }
        }
    }

    if x != 2 || y != 1 { return 14 }

    return 0
}

fn order() -> i32 {
    var v: [i32] = [0, 0, 0]

    // the value's parts first, then each place once, left to right
    trace = 0
    (v[at(1)], v[at(2)]) = (val(3), val(4))
    if trace != 3412 || v[1] != 3 || v[2] != 4 { return 20 }

    trace = 0
    (_, v[0]) = (val(5), 6)
    if trace != 5 || v[0] != 6 { return 21 }

    // a later place reads what an earlier one was given
    var i: usize = 0
    (i, v[i]) = (2, 9)
    if i != 2 || v[2] != 9 || v[0] != 6 { return 22 }

    return 0
}

fn owned() -> i32 {
    // each old value is destroyed as `x = y` destroys it
    trace = 0
    {
        var a = Owned(1)
        var b = Owned(2)
        (a, b) = (b, a)
        if a.id != 2 || b.id != 1 { return 30 }
    }

    var swapped = trace
    trace = 0
    {
        var a = Owned(1)
        var b = Owned(2)
        {
            var h0 = b
            var h1 = a
            a = h0
            b = h1
        }

        if a.id != 2 || b.id != 1 { return 31 }
    }

    if swapped != trace { return 32 }

    // a moved-from variable is live again once a part is assigned to it
    var c = Owned(3)
    var d = c
    var n = 0
    (c, n) = (Owned(4), 1)
    if c.id != 4 || d.id != 3 || n != 1 { return 33 }

    var h = Holder(5)
    if h.first.id != 5 || h.second != 4 { return 34 }

    if h.flip(8) != 4 || h.second != 8 { return 35 }

    return 0
}

eval fn folded() -> i32 {
    var a = 1
    var b = 2
    (a, b) = (b, a)
    return a * 10 + b
}

fn main() -> i32 {
    var r = places()
    if r != 0 { return r }

    r = order()
    if r != 0 { return r }

    r = owned()
    if r != 0 { return r }

    eval F = folded()
    if F != 21 { return 40 }

    return 0
}

// --- lit wiring -----------------------------------------------------------

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
