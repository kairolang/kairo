// A pointer that a call makes from a `const` binder is to the payload
// the arm matched, which outlives the arm, though the arm calls something.
import std::io::println

enum Cell {
    Int { v: i64 },
    Plain { plain: i64 },
}

fn <T> at(const x: T) -> *const T { return const &x }

extend i64 {
    fn addr(const self) -> *const i64 { return const &self }
}

@no_inline
fn by_argument(const c: *const Cell) -> *const i64? {
    match *c {
        case .Int(const v) { return at(v) }
        default { return null }
    }
}

@no_inline
fn by_receiver(const c: *const Cell) -> *const i64? {
    match *c {
        case .Int(const v) { return v.addr() }
        default { return null }
    }
}

@no_inline
fn by_a_local(const c: *const Cell) -> *const i64? {
    match *c {
        case .Int(const v) {
            var *p = at(v)
            return p
        }
        default { return null }
    }
}

fn plus(const x: i64) -> i64 { return x + 1 }

@no_inline
fn only_a_value(const c: *const Cell) -> i64 {
    match *c {
        case .Plain(const plain) { return plus(plain) }
        default { return 0 }
    }
}

fn main() -> i32 {
    var c = Cell::Int { v: 4 }
    var *a? = by_argument(const &c)
    var *b? = by_receiver(const &c)
    var *d? = by_a_local(const &c)
    println("between")
    if a? && b? && d? { println(f"{*a} {*b} {*d}") }
    var e = Cell::Plain { plain: 5 }
    println(f"{only_a_value(const &e)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=RUN
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/o2
// RUN: %t.exe | %FileCheck %s --check-prefix=RUN
//      RUN: between
// RUN-NEXT: 4 4 4
// RUN-NEXT: 6
