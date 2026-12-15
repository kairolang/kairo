// A nullable payload copies, moves and is destroyed as the value it holds: an
// enum over a move-only `Tr?` has no copy, moves by Tr's constructor and frees
// the payload exactly once. The same for a `Tr?` inside a tuple, an array, a
// nested enum, a generic enum's instance and a struct.

import std::io

var made:  i32 = 0
var moved: i32 = 0
var freed: i32 = 0

class Tr {
    pub var id: i32
    pub fn Tr(self, id: i32) {
        self.id = id
        made += 1
    }

    @move pub fn Tr(self, other: Self) {
        self.id  = other.id
        other.id = -1
        moved += 1
    }

    pub fn op finally(self) {
        if self.id >= 0 {
            freed += 1
        }
    }
}

fn make(n: i32) -> Tr? {
    if n == 0 {
        return null
    }

    return Tr(n)
}

enum One { A { a: Tr? }, None }
enum Pair { A { a: (Tr?, i32) }, None }
enum Arr { A { a: [Tr?; 2] }, None }
enum Nest { A { a: One }, None }
enum <T> Gen { A { a: T? }, None }
struct Held { var a: Tr?; var n: i32 }

fn id_of(const o: Tr?) -> i32 {
    if o == null {
        return 0
    }

    return o.id
}

// The payload read in place: by `const`, and by a plain binder, which borrows.
fn peek(const e: One) -> i32 = match e {
    case .A(const a) => id_of(a)
    case .None       => -1
}

fn peek_var(const e: One) -> i32 {
    match e {
        case .A(var a) {
            return id_of(a)
        }
        case .None {
            return -1
        }
    }
}

// The payload taken out by value.
fn take(e: One) -> Tr? {
    match e {
        case .A(var a) {
            return a
        }
        case .None {
            return null
        }
    }
}

fn start() {
    made  = 0
    moved = 0
    freed = 0
}

fn report(const name: string) {
    io::println(f"{name}: made {made} freed {freed}")
}

fn one() {
    start()
    {
        var a = One::A { a: make(1) }
        io::println(f"build {peek(a)} {peek_var(a)} freed {freed}")
        var at = moved
        var b  = a
        io::println(f"move {peek(b)} moves {moved - at} freed {freed}")
        b = One::A { a: make(2) }
        io::println(f"assign {peek(b)} freed {freed}")
        b = One::None
        io::println(f"none {peek(b)} freed {freed}")
        b = One::A { a: make(3) }
        var t? = take(b)
        io::println(f"take {id_of(t)} freed {freed}")
    }

    report("one")
}

fn empty() {
    start()
    {
        var a = One::A { a: null }
        var b = a
        io::println(f"null {peek(b)} {peek_var(b)}")
        b = One::A { a: make(4) }
        b = One::A { a: make(0) }
        io::println(f"null over {peek(b)} freed {freed}")
        var t? = take(b)
        io::println(f"null take {id_of(t)}")
    }

    report("empty")
}

fn parts() {
    start()
    {
        var p  = Pair::A { a: (make(5), 1) }
        var p2 = p
        p2 = Pair::None
        io::println(f"pair freed {freed}")
        var r  = Arr::A { a: [make(6), make(0)] }
        var r2 = r
        r2 = Arr::None
        io::println(f"array freed {freed}")
        var n  = Nest::A { a: One::A { a: make(7) } }
        var n2 = n
        n2 = Nest::None
        io::println(f"nested freed {freed}")
        var g  = Gen<Tr>::A { a: make(8) }
        var g2 = g
        g2 = Gen<Tr>::None
        io::println(f"generic freed {freed}")
        var t  = (make(9), 2)
        var t2 = t
        io::println(f"tuple {id_of(t2.0)} freed {freed}")
        var h  = Held { a: make(10), n: 3 }
        var h2 = h
        io::println(f"struct {id_of(h2.a)} freed {freed}")
    }

    report("parts")
}

fn main() -> i32 {
    one()
    empty()
    parts()
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      build 1 1 freed 0
// CHECK-NEXT: move 1 moves 1 freed 0
// CHECK-NEXT: assign 2 freed 1
// CHECK-NEXT: none -1 freed 2
// CHECK-NEXT: take 3 freed 2
// CHECK-NEXT: one: made 3 freed 3
// CHECK-NEXT: null 0 0
// CHECK-NEXT: null over 0 freed 1
// CHECK-NEXT: null take 0
// CHECK-NEXT: empty: made 1 freed 1
// CHECK-NEXT: pair freed 1
// CHECK-NEXT: array freed 2
// CHECK-NEXT: nested freed 3
// CHECK-NEXT: generic freed 4
// CHECK-NEXT: tuple 9 freed 4
// CHECK-NEXT: struct 10 freed 4
// CHECK-NEXT: parts: made 6 freed 6

// No special member is left for the compiler to delete.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}
