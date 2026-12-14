// A record whose zero-sized fields carry `@overlap`, written by hand, has
// the layout and the lifecycle of the same record without it: one size,
// one offset per field, each field's address the record's plus its offset,
// and a zero-sized class field built and destroyed once, in field order.

var log: [u8; 8]
var n:   usize   = 0

fn note(c: u8) {
    log[n] = c
    n += 1
}

class Guard {
    fn Guard(self) {
        note('g' as u8)
    }

    @copy fn Guard(self, const other: Self) {
        note('c' as u8)
    }

    fn op finally(self) {
        note('d' as u8)
    }
}

class Pre {
    var v: u8 = 0

    fn Pre(self) {
        note('p' as u8)
    }

    fn op finally(self) {
        note('q' as u8)
    }
}

struct Marker { }

struct Plain { var x: u8; var m: Marker; var g: Guard; var y: u8; var pad: [u64; 0] }
struct Marked {
    var          x:   u8
    @overlap var m:   Marker
    var          g:   Guard
    var          y:   u8
    @overlap var pad: [u64; 0]
}

struct Ordered { var p: Pre; @overlap var g: Guard; var y: u8 }
struct <T> Gen { var x: u8; @overlap var t: T }

fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn main() -> i32 {
    if sizeof Plain != sizeof Marked || alignof Plain != alignof Marked {
        return 1
    }

    if (offsetof Plain.x) != (offsetof Marked.x) || (offsetof Plain.pad) != (offsetof Marked.pad) {
        return 2
    }

    if (offsetof Plain.m) != (offsetof Marked.m) || (offsetof Plain.y) != (offsetof Marked.y) {
        return 3
    }

    if (offsetof Plain.g) != (offsetof Marked.g) {
        return 4
    }

    {
        var a = Marked { x: 1, y: 2 }
        if off(a, &a.pad as usize) != (offsetof Marked.pad)
            || off(a, &a.m as usize) != (offsetof Marked.m) {
            return 5
        }

        if off(a, &a.g as usize) != (offsetof Marked.g) || a.x != 1 || a.y != 2 {
            return 6
        }

        var b = a
        if b.y != 2 {
            return 7
        }
    }

    // a built, b copied, b then a destroyed
    if n != 4
        || log[0] != ('g' as u8)
        || log[1] != ('c' as u8)
        || log[2] != ('d' as u8)
        || log[3] != ('d' as u8) {
        return 8
    }

    n = 0
    {
        var o = Ordered { y: 3 }
        if o.y != 3 {
            return 9
        }
    }

    // members in declared order, destroyed in reverse
    if n != 4
        || log[0] != ('p' as u8)
        || log[1] != ('g' as u8)
        || log[2] != ('d' as u8)
        || log[3] != ('q' as u8) {
        return 10
    }

    if sizeof Gen<u64> != 16 || sizeof Gen<Marker> != 1 {
        return 11
    }

    var gm = Gen<Marker> { x: 4, t: Marker {} }
    if gm.x != 4 {
        return 12
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=error
// RUN: %t.exe
