// `offsetof S.f` agrees with the field's address, `&s.f - &s`, for
// zero-sized fields at the start, the middle and the end of a record, an
// over-aligned one, the fields after them, generic instances (one level,
// two parameters, nested, and a plain record holding an instance), and the
// object form `offsetof s.f`. A class with a base or a virtual method keeps
// the backend's layout: its sized fields' offsets are asked here, its
// zero-sized ones in sema/check/zst_offsetof_layout_unknown.k.

struct Marker { }
struct Mixed { var m1: Marker; var k: u64; var m2: Marker }
struct Al { var x: u8; var pad: [u64; 0] }
struct Aligned { var z: [u64; 0]; var x: u8 }
struct <T> Pair { var a: u8; var m: T; var b: u32 }
struct <K, V> Entry { var k: K; var v: V; var z: [u64; 0] }
struct <T> Outer { var x: u8; var p: Pair<T>; var e: Entry<u16, T> }
struct <T> G { var x: u8; var z: [T; 0] }
struct S { var a: u8; var p: Pair<Marker> }
struct S2 { var p: Pair<Marker>; var m: Marker; var k: u8 }
class Base { var b: u32 = 0 }
class D derives Base { var z: Marker; var k: u8 = 0 }
class V {
    var z: Marker
    var k: u8     = 0
    virtual fn f(self) -> i32 = 1
}

var bad: i32 = 0

fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn chk(id: i32, got: usize, want: usize) {
    if got != want && bad == 0 {
        bad = id
    }
}

fn main() -> i32 {
    var mx = Mixed { k: 7 }
    chk(1, off(mx, &mx.m1 as usize), offsetof Mixed.m1)
    chk(2, off(mx, &mx.m2 as usize), offsetof Mixed.m2)
    chk(3, off(mx, &mx.k as usize), offsetof Mixed.k)
    var al = Al { x: 1 }
    chk(4, off(al, &al.pad as usize), offsetof Al.pad)
    var ag = Aligned { x: 1 }
    chk(5, off(ag, &ag.z as usize), offsetof Aligned.z)
    chk(6, off(ag, &ag.x as usize), offsetof Aligned.x)
    var p = Pair<Marker> { a: 1, b: 2 }
    chk(7, off(p, &p.m as usize), offsetof Pair<Marker>.m)
    chk(8, off(p, &p.b as usize), offsetof Pair<Marker>.b)
    chk(9, (offsetof p.m) as usize - (&p as usize), offsetof Pair<Marker>.m)
    var e = Entry<u64, Marker> { k: 1 }
    chk(10, off(e, &e.v as usize), offsetof Entry<u64, Marker>.v)
    chk(11, off(e, &e.z as usize), offsetof Entry<u64, Marker>.z)
    chk(
        12,
        (offsetof e.z) as usize - (&e as usize),
        offsetof Entry<u64, Marker>.z,
    )

    var o = Outer<Marker> { x: 1 }
    chk(13, off(o, &o.p.m as usize), offsetof Outer<Marker>.p.m)
    chk(14, off(o, &o.e.v as usize), offsetof Outer<Marker>.e.v)
    chk(15, off(o, &o.e.z as usize), offsetof Outer<Marker>.e.z)
    chk(16, off(o, &o.p.b as usize), offsetof Outer<Marker>.p.b)
    var g = G<u64> { x: 1 }
    chk(17, off(g, &g.z as usize), offsetof G<u64>.z)
    var s = S { a: 1 }
    chk(18, off(s, &s.p.m as usize), offsetof S.p.m)
    chk(19, off(s, &s.p.b as usize), offsetof S.p.b)
    var s2 = S2 { k: 3 }
    chk(20, off(s2, &s2.m as usize), offsetof S2.m)
    chk(21, off(s2, &s2.k as usize), offsetof S2.k)
    var d = D()
    chk(22, off(d, &d.k as usize), offsetof D.k)
    var v = V()
    chk(23, off(v, &v.k as usize), offsetof V.k)
    if bad != 0 {
        return bad
    }

    // Kairo's layout, so the agreement above is not two backend answers
    if (offsetof Mixed.m2) != 8 || (offsetof Al.pad) != 8 || (offsetof Pair<Marker>.m) != 1 {
        return 40
    }

    if (offsetof Entry<u64, Marker>.z) != 8
        || (offsetof Outer<Marker>.e.v) != 18
        || (offsetof G<u64>.z) != 8 {
        return 41
    }

    if sizeof Pair<Marker> != 8 || sizeof Entry<u64, Marker> != 8 || sizeof Outer<Marker> != 24 {
        return 42
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
