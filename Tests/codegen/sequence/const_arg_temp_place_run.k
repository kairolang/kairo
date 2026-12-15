// A record temporary passed to a `const` parameter, bound ahead of a later
// argument that has an effect, outlives every read through the pointer the
// callee returns, whatever the read is: a record copied whole into a local,
// a field, an element, a `return` or an assignment, a field below a record
// field, an element of an array or a list, a method called on the place, and
// a call that takes the pointer or the place and returns a record.
//
// The destructor poisons every value, so a read after it prints -1 (or
// "<dead>"). It also counts itself: each temporary ends once, after the
// read and within its own statement.

import std::io::println

var counter: i32 = 0
var drops:   i32 = 0
var copies:  i32 = 0

enum Color { Red, Blue }

class Rec {
    pub var id: i32 = 0
    fn Rec(self) { }
    fn Rec(self, id: i32) {
        self.id = id
    }

    @copy fn Rec(self, const other: Self) {
        self.id = other.id
        copies += 1
    }

    fn op finally(self) {
        self.id = -1
    }

    fn get(const self) -> i32 {
        return self.id
    }

    fn plus(const self, k: i32) -> i32 {
        return self.id + k
    }

    fn twice(const self) -> Rec {
        return Rec(self.id * 2)
    }
}

struct Inner {
    var v: i32 = 0
}

struct Mid {
    var i:  Inner
    var xs: [i32; 3] = [0, 0, 0]
}

class R {
    pub var m:     Mid
    pub var rec:   Rec
    pub var recs:  [Rec; 2] = [Rec(), Rec()]
    pub var list:  [i32]
    pub var text:  string
    pub var color: Color    = Color::Red

    fn R(self, id: i32) {
        self.m.i.v      = id
        self.m.xs[1]    = id
        self.rec.id     = id
        self.recs[1].id = id
        self.list       = [0, id]
        self.text       = "live"
    }

    fn op finally(self) {
        drops += 1
        self.m.i.v      = -1
        self.m.xs[1]    = -1
        self.rec.id     = -1
        self.recs[1].id = -1
        self.list[1]    = -1
        self.text       = "<dead>"
        self.color      = Color::Blue
    }
}

struct Holder {
    var rec: Rec
    var k:   i32
}

fn make(id: i32) -> R {
    return R(id)
}

fn side() -> i32 {
    counter += 1
    return 1
}

fn mid(const r: R, k: i32) -> *const Mid {
    return &r.m
}

fn rec(const r: R, k: i32) -> *const Rec {
    return &r.rec
}

fn whole(const r: R, k: i32) -> *const R {
    return &r
}

fn list(const r: R, k: i32) -> *const [i32] {
    return &r.list
}

fn text(const r: R, k: i32) -> *const string {
    return &r.text
}

fn color(const r: R, k: i32) -> *const Color {
    return &r.color
}

fn xs(const r: R, k: i32) -> unsafe *const i32 {
    return unsafe &r.m.xs[0]
}

fn recs(const r: R, k: i32) -> unsafe *const Rec {
    return unsafe &r.recs[0]
}

fn by_value(r: Rec) -> i32 {
    return r.id
}

fn by_const(const r: Rec, k: i32) -> i32 {
    return r.id
}

fn through(p: *const Rec) -> Rec {
    return Rec(p->id)
}

fn bracket(const s: string) -> string {
    return f"[{s}]"
}

fn returned() -> Rec {
    return *rec(make(13), side())
}

fn ck(got: i32, want: i32, code: i32) -> i32 {
    var r = 0
    if got != want || drops != 1 {
        println(f"case {code}: got {got}, want {want}, drops {drops}")
        r = 1
    }

    drops = 0
    return r
}

fn main() -> i32 {
    var r = 0

    // A record read whole: one copy, made while the temporary is alive.
    copies = 0
    var a = *rec(make(1), side())
    r += ck(a.id, 1, 1)
    if copies != 1 {
        println(f"copies {copies}")
        r += 1
    }

    var b = mid(make(2), side())->i
    r += ck(b.v, 2, 2)
    var c = Rec(0)
    c = *rec(make(3), side())
    r += ck(c.id, 3, 3)
    var d = Holder { rec: *rec(make(4), side()), k: 2 }
    r += ck(d.rec.id, 4, 4)
    var e = [*rec(make(5), side()), Rec(0)]
    r += ck(e[0].id, 5, 5)
    var f = if r == 0 => *rec(make(6), side()) else => Rec(0)
    r += ck(f.id, 6, 6)
    var g = returned()
    r += ck(g.id, 13, 7)

    // A field below a record field, and an element.
    var h = (*mid(make(8), side())).i.v
    r += ck(h, 8, 8)
    var i = whole(make(9), side())->m.i.v
    r += ck(i, 9, 9)
    var j = xs(make(10), side())[1]
    r += ck(j, 10, 10)
    var k = xs(make(11), side())[side()]
    r += ck(k, 11, 11)
    var l = mid(make(12), side())->xs[1]
    r += ck(l, 12, 12)
    var m = (*list(make(13), side()))[1]
    r += ck(m, 13, 13)
    var n = recs(make(14), side())[1]
    r += ck(n.id, 14, 14)
    var o = recs(make(15), side())[side()].get()
    r += ck(o, 15, 15)

    // A method on the place, and a call that takes it or the pointer.
    var p = (*rec(make(16), side())).get()
    r += ck(p, 16, 16)
    var q = (*rec(make(17), side())).plus(side())
    r += ck(q, 18, 17)
    var s = (*rec(make(18), side())).twice()
    r += ck(s.id, 36, 18)
    var t = through(rec(make(19), side()))
    r += ck(t.id, 19, 19)
    var u = by_value(*rec(make(20), side()))
    r += ck(u, 20, 20)
    var v = by_const(*rec(make(21), side()), side())
    r += ck(v, 21, 21)
    var w = by_const(*rec(make(22), side()), 0)
    r += ck(w, 22, 22)

    // A move-only record is borrowed, never copied out.
    var x = bracket(*text(make(23), side()))
    r += ck(if x == "[live]" => 0 else => 1, 0, 23)
    var y = text(make(24), side())->copy()
    r += ck(if y == "live" => 0 else => 1, 0, 24)
    var z = *text(make(25), side()) == "live"
    r += ck(if z => 0 else => 1, 0, 25)

    // An enum with no payload, as an operand and as a value.
    var aa = *color(make(26), side()) == Color::Red
    r += ck(if aa => 0 else => 1, 0, 26)
    var ab = *color(make(27), side())
    r += ck(if ab == Color::Red => 0 else => 1, 0, 27)

    if counter != 31 {
        println(f"sides {counter}")
        r += 1
    }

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
