// What a program observes of a record whose fields are stored in another
// order stays in declared order. A record compares through its own
// operators, which name the fields: `op <=>` below orders by major, then
// build, then minor, as written, though `build` is stored first, and the
// `<`, `>`, `==` and `!=` derived from it follow it. A pattern binds
// payload fields by name, and a format string prints what it names in
// the order it names them.

import std::io::println

struct Ver {
    var major: u8
    var build: u64
    var minor: u8

    fn op <=> (const self, const o: Self) -> Ordering {
        if self.major < o.major { return Ordering::Less }
        if self.major > o.major { return Ordering::Greater }
        if self.build < o.build { return Ordering::Less }
        if self.build > o.build { return Ordering::Greater }
        if self.minor < o.minor { return Ordering::Less }
        if self.minor > o.minor { return Ordering::Greater }
        return Ordering::Equal
    }
}

enum Shape {
    Tri { x: u8, y: u64, z: u8 },
    Dot { r: u64 },
    Empty,
}

fn show(s: Shape) -> string {
    match s {
        case .Tri(var x, var y, var z) { return f"tri {x} {y} {z}" }
        case .Dot(var r) { return f"dot {r}" }
        case .Empty { return "empty" }
    }
}

fn main() -> i32 {
    if sizeof Ver != 16 { return 1 }
    if sizeof Shape != 16 { return 2 }

    // major decides before build: stored order would say a > b.
    var a = Ver { major: 1, build: 5, minor: 0 }
    var b = Ver { major: 2, build: 1, minor: 0 }
    if !(a < b) { return 10 }
    if a > b { return 11 }
    if a == b { return 12 }
    if !(a != b) { return 13 }

    // build decides before minor.
    var c = Ver { major: 1, build: 5, minor: 9 }
    var d = Ver { major: 1, build: 6, minor: 0 }
    if !(c < d) { return 14 }
    if !(a < c) { return 15 }
    var e = Ver { minor: 9, build: 5, major: 1 }
    if !(c == e) { return 16 }

    println(f"{a.major}.{a.build}.{a.minor}")
    println(show(Shape::Tri { x: 1, y: 2, z: 3 }))
    println(show(Shape::Tri { z: 6, x: 4, y: 5 }))
    println(show(Shape::Dot { r: 7 }))
    println(show(Shape::Empty))

    // Two values of one variant, and of two.
    var t = Shape::Tri { x: 1, y: 2, z: 3 }
    var u = Shape::Tri { x: 1, y: 2, z: 3 }
    var v = Shape::Dot { r: 1 }
    if !(t == u) { return 20 }
    if t == v { return 21 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT:      1.5.0
// OUT-NEXT: tri 1 2 3
// OUT-NEXT: tri 4 5 6
// OUT-NEXT: dot 7
// OUT-NEXT: empty
