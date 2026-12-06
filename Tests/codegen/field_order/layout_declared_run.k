// `@layout(declared)` keeps a record's fields in the order they are
// declared in: a struct, a class and the payloads of an enum are laid out
// as written, where the same declarations without the attribute are
// stored in the order that leaves the least padding. A record's `sizeof`
// agrees in a declaration-scope `eval if` and at run time; an enum with
// payloads is measured at run time only, since a declaration-scope
// condition does not read its layout. The attribute fixes the record's
// own layout only: a record that holds it by value still moves it among
// its other fields.

@layout(declared) struct Wire { var kind: u8; var len: u64; var crc: u8 }
struct Free { var kind: u8; var len: u64; var crc: u8 }

@layout(declared)
class Hdr {
    pub var tag:  u8
    pub var id:   u64
    pub var flag: bool = false
    pub var hash: u32
}

class HdrFree {
    pub var tag:  u8
    pub var id:   u64
    pub var flag: bool = false
    pub var hash: u32
}

@layout(declared)
enum Shape {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

enum ShapeFree {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

// Wire is 24 bytes at alignment 8 and moves like any other field.
struct Holds { var a: u8; var w: Wire; var b: u8 }

eval if (sizeof Wire == 24) && (sizeof Free == 16) { fn wire_ok() -> bool { return true } } else { fn wire_ok() -> bool { return false } }
eval if (sizeof Hdr == 24) && (sizeof HdrFree == 16) { fn hdr_ok() -> bool { return true } } else { fn hdr_ok() -> bool { return false } }

fn area(s: Shape) -> u64 {
    match s {
        case .Tri(var x, var y, var z) { return (x as u64) * 100 + y * 10 + (z as u64) }
        case .Dot(var r) { return r }
        case .Empty { return 0 }
    }
}

fn main() -> i32 {
    if !wire_ok() { return 1 }
    if (sizeof Wire != 24) || (sizeof Free != 16) { return 2 }
    if !hdr_ok() { return 3 }
    if (sizeof Hdr != 24) || (sizeof HdrFree != 16) { return 4 }
    if (sizeof Shape != 24) || (sizeof ShapeFree != 16) { return 6 }
    if sizeof Holds != 32 { return 7 }

    // As declared: kind, len, crc.
    var w  = Wire { kind: 1, len: 2, crc: 3 }
    var *pw = &w
    if ((&w.kind as usize) - (pw as usize)) != 0 { return 10 }
    if ((&w.len as usize) - (pw as usize)) != 8 { return 11 }
    if ((&w.crc as usize) - (pw as usize)) != 16 { return 12 }
    if (w.kind != 1) || (w.len != 2) || (w.crc != 3) { return 13 }

    // The same fields without the attribute: len first.
    var f  = Free { kind: 1, len: 2, crc: 3 }
    var *pf = &f
    if ((&f.len as usize) - (pf as usize)) != 0 { return 14 }
    if ((&f.kind as usize) - (pf as usize)) != 8 { return 15 }

    var h  = Hdr { tag: 7, id: 99, hash: 5 }
    var *ph = &h
    if ((&h.tag as usize) - (ph as usize)) != 0 { return 20 }
    if ((&h.id as usize) - (ph as usize)) != 8 { return 21 }
    if ((&h.flag as usize) - (ph as usize)) != 16 { return 22 }
    if ((&h.hash as usize) - (ph as usize)) != 20 { return 23 }
    if (h.tag != 7) || (h.id != 99) || h.flag || (h.hash != 5) { return 24 }

    // Holds stores w first; w itself stays as declared.
    var o  = Holds { a: 1, w: Wire { kind: 4, len: 5, crc: 6 }, b: 2 }
    var *po = &o
    if ((&o.w as usize) - (po as usize)) != 0 { return 30 }
    if ((&o.a as usize) - (po as usize)) != 24 { return 31 }
    if ((&o.w.crc as usize) - (&o.w.kind as usize)) != 16 { return 32 }
    if (o.a != 1) || (o.w.kind != 4) || (o.w.len != 5) || (o.w.crc != 6) || (o.b != 2) { return 33 }

    if area(Shape::Tri { x: 1, y: 2, z: 3 }) != 123 { return 40 }
    if area(Shape::Tri { z: 3, y: 2, x: 1 }) != 123 { return 41 }
    if area(Shape::Dot { r: 9 }) != 9 { return 42 }
    if area(Shape::Empty) != 0 { return 43 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The records that keep a wasteful order are the ones reported, and only
// they: the attribute is known, and the others are stored in a better order.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: layout_declared_run.k:11:26: warning [OPT003W]: 'Wire' is 24 bytes; ordered by alignment it would be 16
// DIAG: layout_declared_run.k:15:7: warning [OPT003W]: 'Hdr' is 24 bytes; ordered by alignment it would be 16
// DIAG: layout_declared_run.k:31:5: warning [OPT003W]: the payload of 'Shape::Tri' is 24 bytes; ordered by alignment it would be 16

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
