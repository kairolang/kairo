// The size of a plain struct, a plain enum or an array of them is its number
// in a generic argument and in an array length: one type with the number
// written, above the record and below it, in a generic body and in an eval
// constructor.
class <eval N: usize> Buf {
    fn Buf(self) { }
    fn size(const self) -> i32 {
        return N as i32
    }
}

// above the records it measures
fn eight(const b: Buf<8>) -> i32 {
    return b.size()
}

fn early() -> Buf<sizeof Pt> {
    return Buf<8>()
}

struct Holds { pub var raw: [u8; sizeof Pt] }

struct Pt {
    pub var a: i32
    pub var b: i32
}

// stored b, a, c: 16 bytes, not the 24 of the written order
struct Loose {
    pub var a: u8
    pub var b: i64
    pub var c: u8
}

@layout(declared)
struct Kept {
    pub var a: u8
    pub var b: i64
    pub var c: u8
}

@packed
struct Tight {
    pub var a: u8
    pub var b: i64
}

@align(32)
struct Far {
    pub var a: u8
}

struct Nest {
    pub var p: [Pt; 3]
    pub var l: Loose
}

struct Link { pub var next: *Link? }

struct Empty { }

enum Color { Red, Green, Blue }

enum Wide derives u32 { Low, High }

struct Two {
    pub var a: u8
    pub var b: u8
}

class S {
    pub var v: usize = sizeof Two
    eval fn S(self) { }
}

class <eval P: S> Held {
    fn Held(self) { }
    fn v(const self) -> usize {
        return P.v
    }
}

fn <T> made() -> Buf<sizeof T> {
    return Buf<sizeof T>()
}

fn <T> of(const v: T) -> Buf<sizeof T> {
    return Buf<sizeof T>()
}

fn <T> aligned(const v: T) -> Buf<alignof T> {
    return Buf<alignof T>()
}

class <T> Slot {
    pub var bytes: [u8; sizeof T]
    fn Slot(self) { }
    fn whole(const self) -> Buf<sizeof T> {
        return Buf<sizeof T>()
    }
}

fn written() -> i32 {
    if eight(Buf<sizeof Pt>()) != 8 || eight(early()) != 8 || eight(made<Pt>()) != 8 {
        return 1
    }

    var loose: Buf<16>             = Buf<sizeof Loose>()
    var kept:  Buf<24>             = Buf<sizeof Kept>()
    var tight: Buf<9>              = Buf<sizeof Tight>()
    var far:   Buf<32>             = Buf<alignof Far>()
    var nest:  Buf<40>             = Buf<sizeof Nest>()
    var row:   Buf<64>             = Buf<sizeof [Loose; 4]>()
    var none:  Buf<0>              = Buf<sizeof Empty>()
    var link:  Buf<(sizeof usize)> = Buf<sizeof Link>()
    if loose.size() + kept.size() + tight.size() + far.size() != 81 {
        return 2
    }

    if nest.size() + row.size() + none.size() != 104 || link.size() != (sizeof usize) as i32 {
        return 3
    }

    var color: Buf<1> = Buf<sizeof Color>()
    var wide:  Buf<4> = Buf<sizeof Wide>()
    return if color.size() + wide.size() == 5 => 0 else => 4
}

fn inferred() -> i32 {
    var p          = Pt { a: 1, b: 2 }
    var l          = Loose { a: 1, b: 2, c: 3 }
    var a: Buf<8>  = of(p)
    var b: Buf<16> = of(l)
    var c: Buf<8>  = aligned(l)
    var d: Buf<1>  = of(Color::Green)
    return if a.size() + b.size() + c.size() + d.size() == 33 => 0 else => 5
}

fn lengths() -> i32 {
    var a: [u8; 8]             = [0; 8]
    var b: [u8; sizeof Pt]     = [1; 8]
    var c: *[u8; 8]            = &b
    var s: Buf<(sizeof Holds)> = Buf<8>()
    var w: Buf<8>              = Slot<Pt>().whole()
    if a.size() != b.size() || (*c)[7] != 1 || s.size() != w.size() {
        return 6
    }

    var slot = Slot<Loose>()
    return if Held<S()>().v() == 2 && slot.bytes.size() == 16 => 0 else => 7
}

fn local() -> i32 {
    struct Own {
        pub var a: i32
        pub var b: i32
    }

    return if eight(Buf<sizeof Own>()) == 8 => 0 else => 8
}

fn main() -> i32 {
    return written() + inferred() + lengths() + local()
}

// --- lit wiring -----------------------------------------------------------
// 'Kept' is in the order it is written in on purpose
// RUN: { %kairo %s -A OPT003 --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -A OPT003 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
