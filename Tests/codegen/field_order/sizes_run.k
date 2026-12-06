// A record's fields are stored in the order that leaves the least padding,
// whatever order they are declared in: a struct, a class and an enum
// variant's payload are each smaller than their declared order makes them.
// `sizeof` and `alignof` report the stored layout, in a declaration-scope
// `eval if` and at run time alike, and a field's address is where the
// stored order puts it. Field access is by name and is unchanged.

struct S { var a: u8; var b: u64; var c: u8 }

class Node {
    pub var tag:  u8
    pub var id:   u64
    pub var flag: bool = false
    pub var hash: u32
}

// Inner is 16 bytes at alignment 8 and plain bytes: it moves like a number.
struct Inner { var x: u64; var y: u8 }
struct Outer { var a: u8; var i: Inner; var b: u8 }

// A nullable pointer is the pointer alone.
struct Ptrs { var a: u8; var p: *i32?; var c: u8 }

// An array keeps its elements' alignment.
struct Arr { var a: u8; var w: [u32; 3]; var b: u8; var q: u64 }

// Equal alignments keep their declared order: p before q, a before b.
struct Ties { var a: u8; var p: u32; var b: u8; var q: u32 }

// Already as small as any order makes it: stored as declared.
struct Tight { var a: u64; var b: u32; var c: u8; var d: u8 }
struct Pair { var a: u8; var b: u64 }

// The tag sits in the payloads' common prefix: x and z fill the gap behind
// it, then y.
enum Shape {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

enum Msg {
    Big { a: u16, b: u64, c: u16, d: u64, e: u32 },
    None,
}

eval if (sizeof S == 16) && (alignof S == 8) { fn s_ok() -> bool { return true } } else { fn s_ok() -> bool { return false } }
eval if (sizeof Node == 16) && (alignof Node == 8) { fn node_ok() -> bool { return true } } else { fn node_ok() -> bool { return false } }
eval if (sizeof Outer == 24) && (alignof Outer == 8) { fn outer_ok() -> bool { return true } } else { fn outer_ok() -> bool { return false } }
eval if (sizeof Arr == 24) && (alignof Arr == 8) { fn arr_ok() -> bool { return true } } else { fn arr_ok() -> bool { return false } }
eval if sizeof Ties == 12 { fn ties_ok() -> bool { return true } } else { fn ties_ok() -> bool { return false } }
eval if (sizeof Tight == 16) && (sizeof Pair == 16) { fn tight_ok() -> bool { return true } } else { fn tight_ok() -> bool { return false } }

fn area(s: Shape) -> u64 {
    match s {
        case .Tri(var x, var y, var z) { return (x as u64) * 100 + y * 10 + (z as u64) }
        case .Dot(var r) { return r }
        case .Empty { return 0 }
    }
}

fn main() -> i32 {
    // The folded sizes are the run-time ones.
    if !s_ok() { return 1 }
    if (sizeof S != 16) || (alignof S != 8) { return 2 }
    if !node_ok() { return 3 }
    if (sizeof Node != 16) || (alignof Node != 8) { return 4 }
    if !outer_ok() { return 5 }
    if sizeof Outer != 24 { return 6 }
    if sizeof Ptrs != 16 { return 7 }
    if !arr_ok() { return 8 }
    if sizeof Arr != 24 { return 9 }
    if (!ties_ok()) || (sizeof Ties != 12) { return 10 }
    if (!tight_ok()) || (sizeof Tight != 16) || (sizeof Pair != 16) { return 11 }
    if sizeof Shape != 16 { return 12 }
    if sizeof Msg != 32 { return 13 }

    // Where the fields are: b first, then a, then c.
    var s  = S { a: 1, b: 2, c: 3 }
    var *ps = &s
    if ((&s.b as usize) - (ps as usize)) != 0 { return 20 }
    if ((&s.a as usize) - (ps as usize)) != 8 { return 21 }
    if ((&s.c as usize) - (ps as usize)) != 9 { return 22 }
    if (s.a != 1) || (s.b != 2) || (s.c != 3) { return 23 }

    // Ties: p, q, a, b.
    var t  = Ties { a: 1, p: 2, b: 3, q: 4 }
    var *pt = &t
    if ((&t.p as usize) - (pt as usize)) != 0 { return 24 }
    if ((&t.q as usize) - (pt as usize)) != 4 { return 25 }
    if ((&t.a as usize) - (pt as usize)) != 8 { return 26 }
    if ((&t.b as usize) - (pt as usize)) != 9 { return 27 }

    // Tight and Pair are stored as declared.
    var g  = Tight { a: 1, b: 2, c: 3, d: 4 }
    var *pg = &g
    if ((&g.a as usize) - (pg as usize)) != 0 { return 28 }
    if ((&g.b as usize) - (pg as usize)) != 8 { return 29 }
    if ((&g.d as usize) - (pg as usize)) != 13 { return 30 }
    var pr  = Pair { a: 1, b: 2 }
    var *pp = &pr
    if ((&pr.b as usize) - (pp as usize)) != 8 { return 31 }

    // Values go in and come out by name.
    var n = Node { tag: 7, id: 99, hash: 5 }
    if (n.tag != 7) || (n.id != 99) || n.flag || (n.hash != 5) { return 40 }
    var o = Outer { a: 1, i: Inner { x: 10, y: 20 }, b: 2 }
    if (o.a != 1) || (o.i.x != 10) || (o.i.y != 20) || (o.b != 2) { return 41 }
    var x: i32 = 6
    var p = Ptrs { a: 1, p: &x, c: 2 }
    if (p.a != 1) || (p.c != 2) || (p.p == &null) { return 42 }
    var r = Arr { a: 1, w: [7, 8, 9], b: 2, q: 3 }
    if (r.a != 1) || (r.w[0] != 7) || (r.w[2] != 9) || (r.b != 2) || (r.q != 3) { return 43 }

    // A payload is built and read by name, and compares as before.
    if area(Shape::Tri { x: 1, y: 2, z: 3 }) != 123 { return 50 }
    if area(Shape::Tri { z: 3, y: 2, x: 1 }) != 123 { return 51 }
    if area(Shape::Dot { r: 9 }) != 9 { return 52 }
    if area(Shape::Empty) != 0 { return 53 }
    var m = Msg::Big { a: 1, b: 2, c: 3, d: 4, e: 5 }
    match m {
        case .Big(var a, var b, var c, var d, var e) {
            if (a != 1) || (b != 2) || (c != 3) || (d != 4) || (e != 5) { return 54 }
        }
        case .None { return 55 }
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// The compiler picked the order itself: nothing to warn about.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
