// A void field takes no byte: it is legal in a struct, a class, a nested
// record and a generic one, and constructs, copies and reads like any other
// field. Its value is the unit `()`.

struct Tag { var v: void; var x: u8 }
struct Only { var v: void }
struct Nest { var t: Tag; var o: Only; var y: u16 }
class Held { pub var v: void; pub var n: i32 }
class <T> Box { pub var t: T; pub var k: u8 }
struct <T> Wrap { var x: T; var y: u8 }

fn unit() -> void { }

fn main() -> i32 {
    if sizeof Tag != 1 || sizeof Only != 0 || sizeof Nest != 3 { return 1 }
    if sizeof Held != 4 || alignof Only != 1 { return 2 }

    var a = Tag { v: (), x: 7 }
    var b = a
    b.x = 9
    if a.x != 7 || b.x != 9 { return 3 }

    var u = a.v
    a.v = u
    a.v = unit()

    var n = Nest { t: a, o: Only { v: () }, y: 300 }
    if n.t.x != 7 || n.y != 300 { return 4 }

    var h = Held { v: (), n: 5 }
    var c = h
    c.n = 6
    if h.n != 5 || c.n != 6 { return 5 }

    var w = Wrap<void> { x: (), y: 2 }
    var k = Box<void> { t: (), k: 3 }
    if sizeof Wrap<void> != 1 || w.y != 2 || k.k != 3 { return 6 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
