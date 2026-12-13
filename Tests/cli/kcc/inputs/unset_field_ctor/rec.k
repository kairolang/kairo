// Records that declare no constructor and leave a field unset: a safe
// pointer and a `bool` (Rec), one held by value (Holder), one through a
// base (Kid). Kairo code builds each with the field unset and sets it
// before the first read.

pub struct Rec { pub var p: *i32  pub var ok: bool  pub var n: i32 = 7 }
pub struct Holder { pub var r: Rec  pub var flags: [bool; 2] }
pub class Box { pub var on: bool }
pub class Kid derives Box { pub var w: i32 = 3 }

pub fn read_rec(r: Rec) -> i32 {
    return if (r.ok) => (*r.p + r.n) else => -1
}

pub fn kairo_built(x: *i32) -> i32 {
    var a: Rec
    a.p = x
    a.ok = true
    var b = Rec()
    b.p = x
    b.ok = false
    var c = Rec{n: 1}
    c.p = x
    c.ok = true
    var h = Holder{}
    h.r.p = x
    h.r.ok = true
    var k = Kid()
    k.on = true
    return read_rec(a) + read_rec(b) + read_rec(c) + read_rec(h.r) + k.w
}
