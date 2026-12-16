// A field after over-aligned zero-sized fields sits at its offsetof in the
// records kept in declared order: two such runs in one record, a field with
// its own `@align`, a packed record whose zero-sized field has `@align`, a
// generic run of two zero-sized fields (either one the wider), a run with
// a zero-sized field aligned to 1, and a record declared in a function.

class Keep {
    var v: u8 = 0
    fn op finally(self) { }
}

struct Marker {}

@layout(declared) struct Two { var x: u8; var a: [u64; 0]; var y: u8; var b: [u32; 0]; var w: u8 }
@layout(declared) struct Own { var x: u8; var a: [u32; 0]; @align(2) var y: u8 }
@packed struct Pk { var x: u8; @align(4) var a: [u8; 0]; var y: u8 }
struct <T, U> G2 { var x: u8; var a: [T; 0]; var b: [U; 0]; var y: u8 }
struct <T> GM { var x: u8; var z: [T; 0]; var m: Marker; var y: u8 }

fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn main() -> i32 {
    var t = Two { x: 1, y: 2, w: 3 }
    if off(t, &t.y as usize) != (offsetof Two.y) || (offsetof Two.y) != 8 {
        return 1
    }

    if off(t, &t.w as usize) != (offsetof Two.w) || (offsetof Two.w) != 12 || (sizeof Two) != 16 {
        return 2
    }

    var o = Own { x: 1, y: 2 }
    if off(o, &o.y as usize) != (offsetof Own.y) || (offsetof Own.y) != 4 {
        return 3
    }

    var p = Pk { x: 1, y: 2 }
    if off(p, &p.y as usize) != (offsetof Pk.y) || (offsetof Pk.y) != 4 {
        return 4
    }

    var g1 = G2<u16, u64> { x: 1, y: 2 }
    if off(g1, &g1.y as usize) != (offsetof G2<u16, u64>.y) || (offsetof G2<u16, u64>.y) != 8 {
        return 5
    }

    var g2 = G2<u64, u16> { x: 1, y: 2 }
    if off(g2, &g2.y as usize) != (offsetof G2<u64, u16>.y) || (offsetof G2<u64, u16>.y) != 8 {
        return 6
    }

    var g3 = G2<u8, u8> { x: 1, y: 2 }
    if off(g3, &g3.y as usize) != (offsetof G2<u8, u8>.y) || (offsetof G2<u8, u8>.y) != 1 {
        return 7
    }

    var gm = GM<u32> { x: 1, y: 2 }
    if off(gm, &gm.y as usize) != (offsetof GM<u32>.y) || (offsetof GM<u32>.y) != 4 {
        return 8
    }

    @layout(declared) struct Loc { var x: u8; var a: [u64; 0]; var y: Keep }
    var l = Loc { x: 1 }
    if off(l, &l.y as usize) != (offsetof Loc.y) || (offsetof Loc.y) != 8 {
        return 9
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=error
// RUN: %t.exe
