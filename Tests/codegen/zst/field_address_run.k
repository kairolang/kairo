// A zero-sized field's address is its record's address plus its offsetof,
// over-aligned or not, at the record's end, and in a generic instance;
// its constructor and destructor run at that address.

struct Marker { }
struct Al { var x: u8; var pad: [u64; 0] }
struct Mixed { var m1: Marker; var k: u64; var m2: Marker }
struct Tail { var a: u32; var b: u8; var e: Marker }
struct <T> Pair { var a: u32; var b: u8; var t: T }

var at_make: usize = 0
var at_drop: usize = 0

class Probe {
    fn Probe(self) {
        at_make = &self as usize
    }

    fn op finally(self) {
        at_drop = &self as usize
    }
}

struct Holder { var n: u32; var b: u8; var p: Probe }

fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn main() -> i32 {
    var a = Al { x: 1 }
    if off(a, &a.pad as usize) != (offsetof Al.pad) || (offsetof Al.pad) != 8 {
        return 1
    }

    var m = Mixed { k: 7 }
    if off(m, &m.m1 as usize) != (offsetof Mixed.m1) {
        return 2
    }

    if off(m, &m.m2 as usize) != (offsetof Mixed.m2) || (offsetof Mixed.m2) != 8 {
        return 3
    }

    var t = Tail { a: 1, b: 2 }
    if off(t, &t.e as usize) != (offsetof Tail.e) || (offsetof Tail.e) != 5 {
        return 4
    }

    var p = Pair<Marker> { a: 1, b: 2 }
    if ((&p.t as usize) - (&p as usize)) != 5 || sizeof Pair<Marker> != 8 {
        return 5
    }

    {
        var h = Holder { n: 1, b: 2 }
        if at_make - (&h as usize) != (offsetof Holder.p) || (offsetof Holder.p) != 5 {
            return 6
        }

        if (&h.p as usize) != at_make {
            return 7
        }
    }

    if at_drop != at_make {
        return 8
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
